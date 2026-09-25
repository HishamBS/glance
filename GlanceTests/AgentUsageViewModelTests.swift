import AppKit
import Foundation
import XCTest
@testable import Glance

final class AgentUsageViewModelTests: XCTestCase {
    @MainActor
    func testManualRefreshWhileRunningCoalescesIntoOnePendingCycle() async {
        let runner = ControllableRunner()
        let scheduler = ManualScheduler()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: scheduler,
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        XCTAssertEqual(scheduler.interval, 60)

        model.refreshNow()
        model.refreshNow()

        let firstFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(firstFetchStarted)
        let firstStartedCount = await runner.startedCount
        XCTAssertEqual(firstStartedCount, 1)

        await runner.finishNext(.success(AgentUsageFixtures.snapshot()))

        let secondFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(secondFetchStarted)
        let secondStartedCount = await runner.startedCount
        XCTAssertEqual(secondStartedCount, 2)

        await runner.finishNext(.success(AgentUsageFixtures.snapshot()))

        let refreshStopped = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(refreshStopped)
        let finalStartedCount = await runner.startedCount
        XCTAssertEqual(finalStartedCount, 2)
    }

    @MainActor
    func testOlderGenerationFinishingLastIsIgnored() async {
        let runner = ControllableRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [testProvider(key: "old")], interval: 60)
        let oldFetchStarted = await waitUntil {
            await runner.startedProviderKeys.contains("old")
        }
        XCTAssertTrue(oldFetchStarted)
        guard oldFetchStarted else {
            return
        }

        model.configure(providers: [testProvider(key: "new")], interval: 60)
        let newFetchStartedBeforeOldFinished = await waitUntil {
            await runner.startedProviderKeys.contains("new")
        }
        XCTAssertTrue(newFetchStartedBeforeOldFinished)

        guard newFetchStartedBeforeOldFinished else {
            await runner.finish(.success(AgentUsageFixtures.snapshot()), providerKey: "old")
            let delayedNewFetchStarted = await waitUntil {
                await runner.startedProviderKeys.contains("new")
            }
            if delayedNewFetchStarted {
                await runner.finish(
                    .success(AgentUsageFixtures.snapshot()),
                    providerKey: "new"
                )
            }
            _ = await waitUntil {
                !model.isRefreshing
            }
            return
        }

        let stateBeforeNewResult = String(describing: model.states["new"])
        await runner.finish(.success(AgentUsageFixtures.snapshot()), providerKey: "new")
        let newStateBecameFresh = await waitUntil {
            model.states["new"] != nil
                && String(describing: model.states["new"]) != stateBeforeNewResult
        }
        XCTAssertTrue(newStateBecameFresh)
        let freshNewState = String(describing: model.states["new"])

        await runner.finish(.success(AgentUsageFixtures.snapshot()), providerKey: "old")
        let refreshStopped = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(refreshStopped)

        XCTAssertEqual(model.states.keys.sorted(), ["new"])
        XCTAssertNotNil(model.states["new"])
        XCTAssertNil(model.states["old"])
        XCTAssertEqual(String(describing: model.states["new"]), freshNewState)
    }

    @MainActor
    func testProviderRemovedDuringCommandCannotPublishResult() async {
        let runner = ControllableRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let fetchStarted = await waitUntil {
            await runner.startedProviderKeys.contains("fixture")
        }
        XCTAssertTrue(fetchStarted)
        guard fetchStarted else {
            return
        }

        model.configure(providers: [], interval: 60)
        XCTAssertTrue(model.states.isEmpty)

        await runner.finish(
            .success(AgentUsageFixtures.snapshot()),
            providerKey: "fixture"
        )
        let refreshStopped = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(refreshStopped)
        XCTAssertTrue(model.states.isEmpty)
    }

    @MainActor
    func testFirstFailureWithoutSnapshotPublishesOffline() async {
        let runner = ControllableRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let fetchStarted = await waitUntil {
            await runner.startedProviderKeys.contains("fixture")
        }
        XCTAssertTrue(fetchStarted)
        guard fetchStarted else {
            return
        }

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let refreshStopped = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(refreshStopped)

        guard let state = model.states["fixture"] else {
            XCTFail("Expected an offline runtime state")
            return
        }
        XCTAssertEqual(state.displayState, .offline)
        XCTAssertEqual(state.consecutiveFailures, 1)
        XCTAssertNil(state.lastConfirmed)
    }

    @MainActor
    func testFirstFailureAfterSuccessPublishesStaleHistory() async {
        let runner = ControllableRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let initialFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(initialFetchStarted)
        guard initialFetchStarted else {
            return
        }

        await runner.finish(.success(snapshot), providerKey: "fixture")
        let freshStatePublished = await waitUntil {
            model.states["fixture"]?.displayState == .fresh
                && model.states["fixture"]?.lastConfirmed == snapshot
        }
        XCTAssertTrue(freshStatePublished)
        guard freshStatePublished else {
            return
        }

        model.refreshNow()
        let nextFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(nextFetchStarted)
        guard nextFetchStarted else {
            return
        }

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let refreshStopped = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(refreshStopped)

        guard let state = model.states["fixture"] else {
            XCTFail("Expected a stale runtime state")
            return
        }
        XCTAssertEqual(state.displayState, .stale)
        XCTAssertEqual(state.consecutiveFailures, 1)
        XCTAssertEqual(state.lastConfirmed, snapshot)
    }

    @MainActor
    func testSecondFailureAfterSuccessPublishesOfflineWithHistory() async {
        let runner = ControllableRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let initialFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(initialFetchStarted)
        guard initialFetchStarted else {
            return
        }

        await runner.finish(.success(snapshot), providerKey: "fixture")
        let freshCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
                && model.states["fixture"]?.lastConfirmed == snapshot
        }
        XCTAssertTrue(freshCycleSettled)
        guard freshCycleSettled else {
            return
        }

        model.refreshNow()
        let firstFailureFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(firstFailureFetchStarted)
        guard firstFailureFetchStarted else {
            return
        }

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let firstFailureCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .stale
                && model.states["fixture"]?.consecutiveFailures == 1
        }
        XCTAssertTrue(firstFailureCycleSettled)
        guard firstFailureCycleSettled else {
            return
        }

        model.refreshNow()
        let secondFailureFetchStarted = await waitUntil {
            await runner.startedCount >= 3
        }
        XCTAssertTrue(secondFailureFetchStarted)
        guard secondFailureFetchStarted else {
            return
        }

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let secondFailureCycleSettled = await waitUntil {
            !model.isRefreshing
        }
        XCTAssertTrue(secondFailureCycleSettled)

        guard let state = model.states["fixture"] else {
            XCTFail("Expected an offline runtime state")
            return
        }
        XCTAssertEqual(state.displayState, .offline)
        XCTAssertEqual(state.consecutiveFailures, 2)
        XCTAssertEqual(state.lastConfirmed, snapshot)
    }

    @MainActor
    func testSteadySuccessDoesNotLogRepeatedly() async {
        let runner = ControllableRunner()
        let transitionLogger = RecordingTransitionLogger()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter(),
            transitionLogger: transitionLogger
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let initialFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(initialFetchStarted)
        guard initialFetchStarted else {
            return
        }

        await runner.finish(.success(snapshot), providerKey: "fixture")
        let initialCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
        }
        XCTAssertTrue(initialCycleSettled)
        guard initialCycleSettled else {
            return
        }

        let eventCountAfterInitialSuccess = transitionLogger.events.count
        XCTAssertEqual(eventCountAfterInitialSuccess, 1)

        model.refreshNow()
        let secondFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(secondFetchStarted)
        guard secondFetchStarted else {
            return
        }

        await runner.finish(.success(snapshot), providerKey: "fixture")
        let secondCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
        }
        XCTAssertTrue(secondCycleSettled)
        XCTAssertEqual(transitionLogger.events.count, eventCountAfterInitialSuccess)
    }

    @MainActor
    func testMaxStaleOfflineAndRecoveryTransitionsLogOnceEach() async {
        let runner = ControllableRunner()
        let transitionLogger = RecordingTransitionLogger()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter(),
            transitionLogger: transitionLogger
        )
        let ordinarySnapshot = AgentUsageFixtures.snapshot()
        let limitedSnapshot = AgentUsageFixtures.snapshot(status: .limited)

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let initialFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(initialFetchStarted)
        guard initialFetchStarted else {
            return
        }

        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        let initialCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
        }
        XCTAssertTrue(initialCycleSettled)
        guard initialCycleSettled else {
            return
        }
        let eventBaseline = transitionLogger.events.count

        model.refreshNow()
        let limitedFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(limitedFetchStarted)
        guard limitedFetchStarted else {
            return
        }
        await runner.finish(.success(limitedSnapshot), providerKey: "fixture")
        let limitedCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .max
        }
        XCTAssertTrue(limitedCycleSettled)
        guard limitedCycleSettled else {
            return
        }

        model.refreshNow()
        let recoveryFetchStarted = await waitUntil {
            await runner.startedCount >= 3
        }
        XCTAssertTrue(recoveryFetchStarted)
        guard recoveryFetchStarted else {
            return
        }
        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        let recoveryCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
        }
        XCTAssertTrue(recoveryCycleSettled)
        guard recoveryCycleSettled else {
            return
        }

        model.refreshNow()
        let staleFetchStarted = await waitUntil {
            await runner.startedCount >= 4
        }
        XCTAssertTrue(staleFetchStarted)
        guard staleFetchStarted else {
            return
        }
        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let staleCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .stale
        }
        XCTAssertTrue(staleCycleSettled)
        guard staleCycleSettled else {
            return
        }

        model.refreshNow()
        let offlineFetchStarted = await waitUntil {
            await runner.startedCount >= 5
        }
        XCTAssertTrue(offlineFetchStarted)
        guard offlineFetchStarted else {
            return
        }
        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        let offlineCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .offline
        }
        XCTAssertTrue(offlineCycleSettled)
        guard offlineCycleSettled else {
            return
        }

        model.refreshNow()
        let finalRecoveryFetchStarted = await waitUntil {
            await runner.startedCount >= 6
        }
        XCTAssertTrue(finalRecoveryFetchStarted)
        guard finalRecoveryFetchStarted else {
            return
        }
        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        let finalRecoveryCycleSettled = await waitUntil {
            !model.isRefreshing
                && model.states["fixture"]?.displayState == .fresh
        }
        XCTAssertTrue(finalRecoveryCycleSettled)

        let transitionEvents = Array(transitionLogger.events.dropFirst(eventBaseline))
        XCTAssertEqual(transitionEvents, [
            RecordingTransitionLogger.Event(
                providerKey: "fixture", from: .fresh, to: .max
            ),
            RecordingTransitionLogger.Event(
                providerKey: "fixture", from: .max, to: .fresh
            ),
            RecordingTransitionLogger.Event(
                providerKey: "fixture", from: .fresh, to: .stale
            ),
            RecordingTransitionLogger.Event(
                providerKey: "fixture", from: .stale, to: .offline
            ),
            RecordingTransitionLogger.Event(
                providerKey: "fixture", from: .offline, to: .fresh
            )
        ])
    }

    @MainActor
    func testWakeNotificationsWhileRunningCoalesceIntoOnePendingCycle() async {
        let runner = ControllableRunner()
        let notificationCenter = NotificationCenter()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: notificationCenter
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        let initialFetchStarted = await waitUntil {
            await runner.startedCount >= 1
        }
        XCTAssertTrue(initialFetchStarted)
        guard initialFetchStarted else {
            return
        }

        notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        let countWhileInitialFetchRuns = await runner.startedCount
        XCTAssertEqual(countWhileInitialFetchRuns, 1)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        let secondFetchStarted = await waitUntil {
            await runner.startedCount >= 2
        }
        XCTAssertTrue(secondFetchStarted)
        guard secondFetchStarted else {
            _ = await waitUntil {
                !model.isRefreshing
            }
            return
        }

        let countAfterCoalescedWakeRefresh = await runner.startedCount
        XCTAssertEqual(countAfterCoalescedWakeRefresh, 2)
        await runner.finish(.success(snapshot), providerKey: "fixture")

        let refreshStoppedOrExtraFetchStarted = await waitUntil {
            if !model.isRefreshing {
                return true
            }
            return await runner.startedCount >= 3
        }
        XCTAssertTrue(refreshStoppedOrExtraFetchStarted)
        let finalStartedCount = await runner.startedCount
        XCTAssertEqual(finalStartedCount, 2)

        if finalStartedCount > 2 {
            await runner.finishNext(.success(snapshot))
            _ = await waitUntil {
                !model.isRefreshing
            }
        }
    }
}

private func testProvider(key: String) -> AgentUsageProvider {
    guard let provider = AgentUsageProvider([
        "key": .string(key),
        "command": .string("printf '{}'")
    ]) else {
        preconditionFailure("Invalid provider fixture")
    }
    return provider
}

private actor ControllableRunner: AgentUsageCommandRunning {
    private struct PendingFetch {
        let providerKey: String
        let continuation: CheckedContinuation<AgentUsageAttempt, Never>
    }

    private(set) var startedCount = 0
    private(set) var startedProviderKeys: [String] = []
    private var pendingFetches: [PendingFetch] = []

    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt {
        startedCount += 1
        startedProviderKeys.append(provider.key)
        return await withCheckedContinuation { continuation in
            pendingFetches.append(PendingFetch(
                providerKey: provider.key,
                continuation: continuation
            ))
        }
    }

    func finishNext(_ attempt: AgentUsageAttempt) {
        guard !pendingFetches.isEmpty else {
            preconditionFailure("No suspended fetch to finish")
        }
        resumePendingFetch(at: pendingFetches.startIndex, with: attempt)
    }

    func finish(_ attempt: AgentUsageAttempt, providerKey: String) {
        guard let index = pendingFetches.firstIndex(where: {
            $0.providerKey == providerKey
        }) else {
            preconditionFailure("No suspended fetch for provider key")
        }
        resumePendingFetch(at: index, with: attempt)
    }

    private func resumePendingFetch(at index: Int, with attempt: AgentUsageAttempt) {
        let pendingFetch = pendingFetches.remove(at: index)
        pendingFetch.continuation.resume(returning: attempt)
    }
}

private final class ManualScheduler: AgentUsageScheduling {
    private(set) var interval: TimeInterval?
    private var action: (@MainActor () -> Void)?

    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.interval = interval
        self.action = action
    }

    func stop() {
        interval = nil
        action = nil
    }

    @MainActor
    func fire() {
        action?()
    }
}

@MainActor
private final class RecordingTransitionLogger: AgentUsageTransitionLogging {
    struct Event: Equatable {
        let providerKey: String
        let from: AgentUsageDisplayState
        let to: AgentUsageDisplayState
    }

    private(set) var events: [Event] = []

    func logTransition(
        providerKey: String,
        from: AgentUsageDisplayState,
        to: AgentUsageDisplayState
    ) {
        events.append(Event(providerKey: providerKey, from: from, to: to))
    }
}

private let asyncObservationYieldLimit = 1_000

@MainActor
private func waitUntil(
    _ condition: @escaping @MainActor () async -> Bool
) async -> Bool {
    for _ in 0..<asyncObservationYieldLimit {
        if await condition() {
            return true
        }
        await Task.yield()
    }
    return await condition()
}
