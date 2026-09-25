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
        guard inFlightProviderKeys.isEmpty else {
            pendingRefresh = true
            return
        }

        startRefreshCycle()
    }

    private func startRefreshCycle() {
        let cycleGeneration = generation
        let cycleProviders = providers
        let runner = runner

        pendingRefresh = false
        isRefreshing = true

        for provider in cycleProviders {
            guard inFlightProviderKeys.insert(provider.key).inserted else { continue }
            Task { [weak self, runner] in
                let attempt = await runner.fetch(provider)
                self?.receive(
                    attempt,
                    providerKey: provider.key,
                    generation: cycleGeneration
                )
            }
        }

        if inFlightProviderKeys.isEmpty {
            finishRefreshCycle()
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

        if inFlightProviderKeys.isEmpty {
            finishRefreshCycle()
        }
    }

    private func finishRefreshCycle() {
        if pendingRefresh, !providers.isEmpty {
            startRefreshCycle()
        } else {
            pendingRefresh = false
            isRefreshing = false
        }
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
