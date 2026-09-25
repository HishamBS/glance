import AppKit
import Foundation
import SwiftUI

protocol AgentUsageScheduling: AnyObject {
    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void)
    func stop()
}

@MainActor
protocol AgentUsageTransitionLogging: AnyObject {
    func logTransition(
        providerKey: String,
        from: AgentUsageDisplayState,
        to: AgentUsageDisplayState
    )
}

@MainActor
final class AgentUsageViewModel: ObservableObject {
    private enum RefreshTrigger: Equatable {
        case configuration, manual, timer, wake
    }

    private static let defaultRefreshInterval: TimeInterval = 60
    private static let minimumRefreshInterval: TimeInterval = 10

    @Published private(set) var states: [String: AgentUsageRuntimeState] = [:]
    @Published private(set) var isRefreshing = false

    private var providers: [AgentUsageProvider] = []
    private var interval = AgentUsageViewModel.defaultRefreshInterval
    private var generation = 0
    private var inFlightProviderKeys: Set<String> = []
    private var currentGenerationStartedProviderKeys: Set<String> = []
    private var activeCycleTrigger: RefreshTrigger?
    private var pendingRequestedCycleTrigger: RefreshTrigger?
    private var wakeObserver: NSObjectProtocol?

    private let runner: AgentUsageCommandRunning
    private let scheduler: AgentUsageScheduling
    private let notificationCenter: NotificationCenter
    private let transitionLogger: AgentUsageTransitionLogging

    init(
        runner: AgentUsageCommandRunning,
        scheduler: AgentUsageScheduling,
        notificationCenter: NotificationCenter,
        transitionLogger: AgentUsageTransitionLogging? = nil
    ) {
        self.runner = runner
        self.scheduler = scheduler
        self.notificationCenter = notificationCenter
        self.transitionLogger = transitionLogger ?? AgentUsageAppTransitionLogger()
        wakeObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWake()
            }
        }
    }

    convenience init() {
        self.init(
            runner: AgentUsageCommandRunner(),
            scheduler: AgentUsageTimerScheduler(),
            notificationCenter: NSWorkspace.shared.notificationCenter
        )
    }

    func configure(providers: [AgentUsageProvider], interval: TimeInterval) {
        let boundedInterval = max(Self.minimumRefreshInterval, interval)
        guard providers != self.providers || boundedInterval != self.interval else { return }

        generation += 1
        self.providers = providers
        self.interval = boundedInterval
        currentGenerationStartedProviderKeys.removeAll()
        activeCycleTrigger = nil
        pendingRequestedCycleTrigger = nil

        var currentStates: [String: AgentUsageRuntimeState] = [:]
        for provider in providers {
            currentStates[provider.key] = states[provider.key] ?? AgentUsageRuntimeState()
        }
        states = currentStates

        restartScheduler()
        guard !providers.isEmpty else {
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        startCycle(trigger: .configuration)
    }

    func refreshNow() {
        requestCycle(trigger: .manual)
    }

    private func requestCycle(trigger: RefreshTrigger) {
        guard !providers.isEmpty else {
            pendingRequestedCycleTrigger = nil
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        if hasActiveCurrentCycle {
            queueRequestedCycle(trigger: trigger)
            startAvailableCurrentProviders()
            isRefreshing = !inFlightProviderKeys.isEmpty
            return
        }

        startCycle(trigger: trigger)
    }

    private func startCycle(trigger: RefreshTrigger) {
        currentGenerationStartedProviderKeys.removeAll()
        activeCycleTrigger = trigger
        startAvailableCurrentProviders()
        isRefreshing = !inFlightProviderKeys.isEmpty
    }

    private func queueRequestedCycle(trigger: RefreshTrigger) {
        if pendingRequestedCycleTrigger != .timer {
            pendingRequestedCycleTrigger = trigger
        }
    }

    private func handleWake() {
        restartScheduler()
        guard !hasActiveCurrentCycle || activeCycleTrigger == .configuration else {
            return
        }
        requestCycle(trigger: .wake)
    }

    private func restartScheduler() {
        scheduler.stop()
        guard !providers.isEmpty else { return }
        scheduler.start(interval: interval) { [weak self] in
            self?.requestCycle(trigger: .timer)
        }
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

    private var hasActiveCurrentCycle: Bool {
        hasUnstartedCurrentProviders || hasCurrentGenerationFetchesInFlight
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
            let previousDisplayState = state.displayState
            state.apply(attempt)
            states[providerKey] = state
            if state.displayState != previousDisplayState {
                transitionLogger.logTransition(
                    providerKey: providerKey,
                    from: previousDisplayState,
                    to: state.displayState
                )
            }
        }

        startAvailableCurrentProviders()

        if !hasActiveCurrentCycle {
            activeCycleTrigger = nil
            if let pendingTrigger = pendingRequestedCycleTrigger,
               !providers.isEmpty {
                pendingRequestedCycleTrigger = nil
                startCycle(trigger: pendingTrigger)
            }
        }

        isRefreshing = !inFlightProviderKeys.isEmpty
    }

    deinit {
        scheduler.stop()
        if let wakeObserver {
            notificationCenter.removeObserver(wakeObserver)
        }
    }
}

@MainActor
private final class AgentUsageAppTransitionLogger: AgentUsageTransitionLogging {
    private let logger: AppLogger

    init(logger: AppLogger = .shared) {
        self.logger = logger
    }

    @MainActor
    func logTransition(
        providerKey: String,
        from: AgentUsageDisplayState,
        to: AgentUsageDisplayState
    ) {
        logger.info(
            "provider=\(providerKey) state=\(String(describing: from))->\(String(describing: to))",
            category: .agentUsage
        )
    }
}

@MainActor
final class AgentUsageTimerScheduler: @MainActor AgentUsageScheduling {
    typealias Enqueue = (@escaping @MainActor () -> Void) -> Void

    private static let toleranceFraction = 0.1

    private let enqueue: Enqueue
    private var timer: Timer?
    private var epoch: UInt = 0

    init(
        enqueue: @escaping Enqueue = { action in
            Task { @MainActor in
                action()
            }
        }
    ) {
        self.enqueue = enqueue
    }

    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        stop()
        let scheduledEpoch = epoch
        let enqueueAction = enqueue
        timer = Timer.scheduledTimer(
            withTimeInterval: interval,
            repeats: true
        ) { [weak self, enqueueAction] _ in
            enqueueAction { [weak self] in
                guard let self, self.epoch == scheduledEpoch else { return }
                action()
            }
        }
        timer?.tolerance = interval * Self.toleranceFraction
    }

    func stop() {
        epoch &+= 1
        timer?.invalidate()
        timer = nil
    }

    func fire() {
        timer?.fire()
    }

    deinit {
        timer?.invalidate()
    }
}
