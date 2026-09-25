import Foundation
import SwiftUI

protocol AgentUsageScheduling: AnyObject {
    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void)
    func stop()
}

@MainActor
final class AgentUsageViewModel: ObservableObject {
    private static let defaultRefreshInterval: TimeInterval = 60
    private static let minimumRefreshInterval: TimeInterval = 10

    @Published private(set) var states: [String: AgentUsageRuntimeState] = [:]
    @Published private(set) var isRefreshing = false

    private var providers: [AgentUsageProvider] = []
    private var interval = AgentUsageViewModel.defaultRefreshInterval
    private var generation = 0
    private var inFlightProviderKeys: Set<String> = []
    private var currentGenerationStartedProviderKeys: Set<String> = []
    private var pendingRefresh = false

    private let runner: AgentUsageCommandRunning
    private let scheduler: AgentUsageScheduling
    private let notificationCenter: NotificationCenter

    init(
        runner: AgentUsageCommandRunning,
        scheduler: AgentUsageScheduling,
        notificationCenter: NotificationCenter
    ) {
        self.runner = runner
        self.scheduler = scheduler
        self.notificationCenter = notificationCenter
    }

    convenience init() {
        self.init(
            runner: AgentUsageCommandRunner(),
            scheduler: AgentUsageTimerScheduler(),
            notificationCenter: .default
        )
    }

    // SHORTCUT: Legacy bridge omits reset copy; remove when the widget consumes states.
    var readings: [String: AgentUsageReading] {
        states.mapValues { state in
            guard let snapshot = state.lastConfirmed else { return .unavailable }
            return AgentUsageReading(
                session: snapshot.windows.fiveHour?.usedPercent,
                week: snapshot.windows.sevenDay?.usedPercent,
                failed: state.displayState == .offline
            )
        }
    }

    func configure(providers: [AgentUsageProvider], interval: TimeInterval) {
        let boundedInterval = max(Self.minimumRefreshInterval, interval)
        guard providers != self.providers || boundedInterval != self.interval else { return }

        generation += 1
        self.providers = providers
        self.interval = boundedInterval
        currentGenerationStartedProviderKeys.removeAll()
        pendingRefresh = false

        var currentStates: [String: AgentUsageRuntimeState] = [:]
        for provider in providers {
            currentStates[provider.key] = states[provider.key] ?? AgentUsageRuntimeState()
        }
        states = currentStates

        scheduler.stop()
        guard !providers.isEmpty else {
            pendingRefresh = false
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        scheduler.start(interval: boundedInterval) { [weak self] in
            self?.refreshNow()
        }
        refreshNow()
    }

    func refreshNow() {
        guard !providers.isEmpty else {
            pendingRefresh = false
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        if hasUnstartedCurrentProviders {
            startAvailableCurrentProviders()
            pendingRefresh = hasUnstartedCurrentProviders
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        guard !hasCurrentGenerationFetchesInFlight else {
            pendingRefresh = true
            return
        }

        currentGenerationStartedProviderKeys.removeAll()
        pendingRefresh = false
        startAvailableCurrentProviders()
        pendingRefresh = hasUnstartedCurrentProviders
        isRefreshing = !inFlightProviderKeys.isEmpty
    }

    private var currentProviderKeys: Set<String> {
        Set(providers.map(\.key))
    }

    private var hasUnstartedCurrentProviders: Bool {
        !currentProviderKeys.isSubset(of: currentGenerationStartedProviderKeys)
    }

    private var hasCurrentGenerationFetchesInFlight: Bool {
        !inFlightProviderKeys.isDisjoint(with: currentGenerationStartedProviderKeys)
    }

    private func startAvailableCurrentProviders() {
        let cycleGeneration = generation
        let runner = runner

        for provider in providers {
            guard !currentGenerationStartedProviderKeys.contains(provider.key),
                  !inFlightProviderKeys.contains(provider.key)
            else { continue }

            currentGenerationStartedProviderKeys.insert(provider.key)
            inFlightProviderKeys.insert(provider.key)
            Task { [weak self, runner] in
                let attempt = await runner.fetch(provider)
                self?.receive(
                    attempt,
                    providerKey: provider.key,
                    generation: cycleGeneration
                )
            }
        }
    }

    private func receive(
        _ attempt: AgentUsageAttempt,
        providerKey: String,
        generation resultGeneration: Int
    ) {
        inFlightProviderKeys.remove(providerKey)

        if resultGeneration == generation,
           providers.contains(where: { $0.key == providerKey }) {
            var state = states[providerKey] ?? AgentUsageRuntimeState()
            state.apply(attempt)
            states[providerKey] = state
        }

        let hadUnstartedCurrentProviders = hasUnstartedCurrentProviders
        startAvailableCurrentProviders()
        if hadUnstartedCurrentProviders, !hasUnstartedCurrentProviders {
            pendingRefresh = false
        }

        if !hasUnstartedCurrentProviders,
           !hasCurrentGenerationFetchesInFlight,
           pendingRefresh,
           !providers.isEmpty {
            pendingRefresh = false
            currentGenerationStartedProviderKeys.removeAll()
            startAvailableCurrentProviders()
            pendingRefresh = hasUnstartedCurrentProviders
        }

        isRefreshing = !inFlightProviderKeys.isEmpty
    }

    deinit {
        scheduler.stop()
    }
}

private final class AgentUsageTimerScheduler: AgentUsageScheduling {
    private static let toleranceFraction = 0.1

    private var timer: Timer?

    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in
                action()
            }
        }
        timer?.tolerance = interval * Self.toleranceFraction
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        timer?.invalidate()
    }
}
