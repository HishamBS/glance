import AppKit
import Combine
import Foundation
import XCTest
@testable import Glance

final class AgentUsageViewModelTests: XCTestCase {
    @MainActor
    func testManualRefreshWhileRunningCoalescesIntoOnePendingCycle() async {
        let runner = makeRunner()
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

        await expectRunnerStarted(runner, count: 1)
        let firstStartedCount = await runner.startedCount
        XCTAssertEqual(firstStartedCount, 1)

        await runner.finishNext(.success(AgentUsageFixtures.snapshot()))

        await expectRunnerStarted(runner, count: 2)
        let secondStartedCount = await runner.startedCount
        XCTAssertEqual(secondStartedCount, 2)

        await runner.finishNext(.success(AgentUsageFixtures.snapshot()))

        await expectModel(model, description: "manual refresh settles") { _, isRefreshing in
            !isRefreshing
        }
        let finalStartedCount = await runner.startedCount
        XCTAssertEqual(finalStartedCount, 2)
    }

    @MainActor
    func testOlderGenerationFinishingLastIsIgnored() async {
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [testProvider(key: "old")], interval: 60)
        await expectRunnerStarted(runner, count: 1)
        let initialProviderKeys = await runner.startedProviderKeys
        XCTAssertTrue(initialProviderKeys.contains("old"))

        model.configure(providers: [testProvider(key: "new")], interval: 60)
        await expectRunnerStarted(runner, count: 2)
        let reconfiguredProviderKeys = await runner.startedProviderKeys
        XCTAssertTrue(reconfiguredProviderKeys.contains("new"))

        let stateBeforeNewResult = String(describing: model.states["new"])
        await runner.finish(.success(AgentUsageFixtures.snapshot()), providerKey: "new")
        await expectModel(model, description: "new generation publishes") { states, _ in
            states["new"] != nil
                && String(describing: states["new"]) != stateBeforeNewResult
        }
        let freshNewState = String(describing: model.states["new"])

        await runner.finish(.success(AgentUsageFixtures.snapshot()), providerKey: "old")
        await expectModel(model, description: "old generation settles") { _, isRefreshing in
            !isRefreshing
        }

        XCTAssertEqual(model.states.keys.sorted(), ["new"])
        XCTAssertNotNil(model.states["new"])
        XCTAssertNil(model.states["old"])
        XCTAssertEqual(String(describing: model.states["new"]), freshNewState)
    }

    @MainActor
    func testObsoleteResultForRetainedKeyIsRejectedByGeneration() async {
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let ordinarySnapshot = AgentUsageFixtures.snapshot()
        let obsoleteLimitedSnapshot = AgentUsageFixtures.snapshot(
            status: .limited,
            fiveHour: 100,
            sevenDay: 100
        )

        model.configure(providers: [testProvider(key: "retained")], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        model.configure(
            providers: [testProvider(key: "retained"), testProvider(key: "new")],
            interval: 60
        )
        await expectRunnerStarted(runner, count: 2)
        let generationTwoStartedKeys = await runner.startedProviderKeys
        XCTAssertTrue(generationTwoStartedKeys.contains("new"))

        await runner.finish(.success(ordinarySnapshot), providerKey: "new")
        await expectModel(model, description: "new provider publishes fresh") { states, _ in
            states["new"]?.displayState == .fresh
        }

        await runner.finish(
            .success(obsoleteLimitedSnapshot),
            providerKey: "retained"
        )
        await expectRunnerStarted(runner, count: 3)
        let allStartedKeys = await runner.startedProviderKeys
        XCTAssertEqual(allStartedKeys.filter { $0 == "retained" }.count, 2)

        guard let retainedState = model.states["retained"] else {
            XCTFail("Expected retained provider membership")
            return
        }
        XCTAssertEqual(retainedState.displayState, .offline)
        XCTAssertNil(retainedState.lastConfirmed)
        XCTAssertEqual(model.states.keys.sorted(), ["new", "retained"])

        await runner.finish(.success(ordinarySnapshot), providerKey: "retained")
        await expectModel(model, description: "generation two retained fetch settles") {
            states, isRefreshing in
            !isRefreshing
                && states["new"]?.displayState == .fresh
                && states["retained"]?.displayState == .fresh
        }

        XCTAssertEqual(model.states["new"]?.lastConfirmed, ordinarySnapshot)
        XCTAssertEqual(model.states["retained"]?.lastConfirmed, ordinarySnapshot)
    }

    @MainActor
    func testManualRefreshDuringRetainedKeyHandoffRunsAfterCurrentGeneration() async {
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let ordinarySnapshot = AgentUsageFixtures.snapshot()
        let obsoleteSnapshot = AgentUsageFixtures.snapshot(
            status: .limited,
            fiveHour: 100,
            sevenDay: 100
        )

        model.configure(providers: [testProvider(key: "retained")], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        model.configure(
            providers: [testProvider(key: "retained"), testProvider(key: "new")],
            interval: 60
        )
        await expectRunnerStarted(runner, count: 2)
        let handoffStartedKeys = await runner.startedProviderKeys
        XCTAssertEqual(handoffStartedKeys.filter { $0 == "retained" }.count, 1)
        XCTAssertEqual(handoffStartedKeys.filter { $0 == "new" }.count, 1)

        model.refreshNow()

        await runner.finish(.success(ordinarySnapshot), providerKey: "new")
        await expectModel(model, description: "handoff new provider publishes") { states, _ in
            states["new"]?.displayState == .fresh
        }

        await runner.finish(.success(obsoleteSnapshot), providerKey: "retained")
        await expectRunnerStarted(runner, count: 3)
        let currentGenerationStartedKeys = await runner.startedProviderKeys
        XCTAssertEqual(
            currentGenerationStartedKeys.filter { $0 == "retained" }.count,
            2
        )
        XCTAssertEqual(currentGenerationStartedKeys.filter { $0 == "new" }.count, 1)

        await runner.finish(.success(ordinarySnapshot), providerKey: "retained")
        await expectModel(model, description: "current retained generation publishes") {
            states, _ in
            states["retained"]?.displayState == .fresh
        }

        let requestedCycleRemainsActive = model.isRefreshing
        XCTAssertTrue(requestedCycleRemainsActive)
        guard requestedCycleRemainsActive else {
            return
        }

        await expectRunnerStarted(runner, count: 5)
        let requestedCycleStartedKeys = await runner.startedProviderKeys
        XCTAssertEqual(requestedCycleStartedKeys.filter { $0 == "retained" }.count, 3)
        XCTAssertEqual(requestedCycleStartedKeys.filter { $0 == "new" }.count, 2)

        await runner.finish(.success(ordinarySnapshot), providerKey: "retained")
        await runner.finish(.success(ordinarySnapshot), providerKey: "new")
        await expectModel(model, description: "requested full cycle settles") {
            states, isRefreshing in
            !isRefreshing
                && states["retained"]?.displayState == .fresh
                && states["new"]?.displayState == .fresh
        }

        let finalStartedKeys = await runner.startedProviderKeys
        XCTAssertEqual(finalStartedKeys.filter { $0 == "retained" }.count, 3)
        XCTAssertEqual(finalStartedKeys.filter { $0 == "new" }.count, 2)
    }

    @MainActor
    func testProviderRemovedDuringCommandCannotPublishResult() async {
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)
        let startedProviderKeys = await runner.startedProviderKeys
        XCTAssertTrue(startedProviderKeys.contains("fixture"))

        model.configure(providers: [], interval: 60)
        XCTAssertTrue(model.states.isEmpty)

        await runner.finish(
            .success(AgentUsageFixtures.snapshot()),
            providerKey: "fixture"
        )
        await expectModel(model, description: "removed provider settles") { _, isRefreshing in
            !isRefreshing
        }
        XCTAssertTrue(model.states.isEmpty)
    }

    @MainActor
    func testFirstFailureWithoutSnapshotPublishesOffline() async {
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)
        let startedProviderKeys = await runner.startedProviderKeys
        XCTAssertTrue(startedProviderKeys.contains("fixture"))

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "first failure settles offline") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .offline
        }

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
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "initial success settles fresh") { states, isRefreshing in
            !isRefreshing
                && states["fixture"]?.displayState == .fresh
                && states["fixture"]?.lastConfirmed == snapshot
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 2)

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "first transient failure settles stale") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .stale
        }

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
        let runner = makeRunner()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter()
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "success cycle settles fresh") { states, isRefreshing in
            !isRefreshing
                && states["fixture"]?.displayState == .fresh
                && states["fixture"]?.lastConfirmed == snapshot
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 2)

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "first failure cycle settles stale") { states, isRefreshing in
            !isRefreshing
                && states["fixture"]?.displayState == .stale
                && states["fixture"]?.consecutiveFailures == 1
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 3)

        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "second failure cycle settles offline") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .offline
        }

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
        let runner = makeRunner()
        let transitionLogger = RecordingTransitionLogger()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: NotificationCenter(),
            transitionLogger: transitionLogger
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "initial logged success settles") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }

        let eventCountAfterInitialSuccess = transitionLogger.events.count
        XCTAssertEqual(eventCountAfterInitialSuccess, 1)

        model.refreshNow()
        await expectRunnerStarted(runner, count: 2)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "steady success settles") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }
        XCTAssertEqual(transitionLogger.events.count, eventCountAfterInitialSuccess)
    }

    @MainActor
    func testMaxStaleOfflineAndRecoveryTransitionsLogOnceEach() async {
        let runner = makeRunner()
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
        await expectRunnerStarted(runner, count: 1)

        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        await expectModel(model, description: "initial transition settles fresh") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }
        let eventBaseline = transitionLogger.events.count

        model.refreshNow()
        await expectRunnerStarted(runner, count: 2)
        await runner.finish(.success(limitedSnapshot), providerKey: "fixture")
        await expectModel(model, description: "limited transition settles max") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .max
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 3)
        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        await expectModel(model, description: "max recovery settles fresh") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 4)
        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "first transition failure settles stale") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .stale
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 5)
        await runner.finish(.failure(.processFailed), providerKey: "fixture")
        await expectModel(model, description: "second transition failure settles offline") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .offline
        }

        model.refreshNow()
        await expectRunnerStarted(runner, count: 6)
        await runner.finish(.success(ordinarySnapshot), providerKey: "fixture")
        await expectModel(model, description: "offline recovery settles fresh") { states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }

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
        let runner = makeRunner()
        let notificationCenter = NotificationCenter()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: ManualScheduler(),
            notificationCenter: notificationCenter
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)

        notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        let countWhileInitialFetchRuns = await runner.startedCount
        XCTAssertEqual(countWhileInitialFetchRuns, 1)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectRunnerStarted(runner, count: 2)

        let countAfterCoalescedWakeRefresh = await runner.startedCount
        XCTAssertEqual(countAfterCoalescedWakeRefresh, 2)
        await runner.finish(.success(snapshot), providerKey: "fixture")

        await expectModel(model, description: "coalesced wake refresh settles") { _, isRefreshing in
            !isRefreshing
        }
        let finalStartedCount = await runner.startedCount
        XCTAssertEqual(finalStartedCount, 2)
    }

    @MainActor
    func testOverdueTimerAndWakeCoalesceIntoOneRefresh() async {
        let runner = makeRunner()
        let scheduler = ManualScheduler()
        let notificationCenter = NotificationCenter()
        let model = AgentUsageViewModel(
            runner: runner,
            scheduler: scheduler,
            notificationCenter: notificationCenter
        )
        let snapshot = AgentUsageFixtures.snapshot()

        model.configure(providers: [AgentUsageFixtures.provider()], interval: 60)
        await expectRunnerStarted(runner, count: 1)
        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "initial timer cycle settles") {
            states, isRefreshing in
            !isRefreshing && states["fixture"]?.displayState == .fresh
        }
        XCTAssertEqual(scheduler.startCount, 1)

        scheduler.fire()
        await expectRunnerStarted(runner, count: 2)

        notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(scheduler.startCount, 2)

        await runner.finish(.success(snapshot), providerKey: "fixture")
        await expectModel(model, description: "overdue timer and wake settle once") {
            _, isRefreshing in
            !isRefreshing
        }

        let finalStartedCount = await runner.startedCount
        XCTAssertEqual(finalStartedCount, 2)
    }

    @MainActor
    func testRestartedSchedulerRejectsAlreadyQueuedOldTimerAction() async {
        typealias MainActorAction = @MainActor () -> Void
        let longInterval: TimeInterval = 3_600
        var enqueuedActions: [MainActorAction] = []
        var actionCount = 0
        let scheduler = AgentUsageTimerScheduler { action in
            enqueuedActions.append(action)
        }
        defer {
            scheduler.stop()
        }

        scheduler.start(interval: longInterval) {
            actionCount += 1
        }
        scheduler.fire()
        XCTAssertEqual(enqueuedActions.count, 1)

        scheduler.start(interval: longInterval) {
            actionCount += 1
        }
        guard let oldQueuedAction = enqueuedActions.first else {
            XCTFail("Expected the old timer action to be queued")
            return
        }
        enqueuedActions.removeFirst()
        oldQueuedAction()
        XCTAssertEqual(actionCount, 0)

        scheduler.fire()
        XCTAssertEqual(enqueuedActions.count, 1)
        guard let currentQueuedAction = enqueuedActions.first else {
            XCTFail("Expected the current timer action to be queued")
            return
        }
        enqueuedActions.removeFirst()
        currentQueuedAction()
        XCTAssertEqual(actionCount, 1)
    }

    @MainActor
    private func makeRunner() -> ControllableRunner {
        let runner = ControllableRunner()
        addTeardownBlock {
            await runner.finishAll(.failure(.processFailed))
            let pendingFetchCount = await runner.pendingFetchCount
            let pendingStartObservationCount = await runner.pendingStartObservationCount
            XCTAssertEqual(pendingFetchCount, 0)
            XCTAssertEqual(pendingStartObservationCount, 0)
        }
        return runner
    }

    @MainActor
    private func expectRunnerStarted(
        _ runner: ControllableRunner,
        count: Int
    ) async {
        let observationID = UUID()
        let started = expectation(description: "runner starts fetch \(count)")
        await runner.registerStartObservation(
            id: observationID,
            targetCount: count,
            expectation: started
        )
        await fulfillment(of: [started], timeout: testObservationTimeout)
        await runner.cancelStartObservation(id: observationID)
    }

    @MainActor
    private func expectModel(
        _ model: AgentUsageViewModel,
        description: String,
        matching condition: @escaping ([String: AgentUsageRuntimeState], Bool) -> Bool
    ) async {
        let published = expectation(description: description)
        let observation = Publishers.CombineLatest(model.$states, model.$isRefreshing)
            .first { output in
                condition(output.0, output.1)
            }
            .sink { _ in
                published.fulfill()
            }

        await fulfillment(of: [published], timeout: testObservationTimeout)
        observation.cancel()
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

    private struct StartObservation {
        let id: UUID
        let targetCount: Int
        let expectation: XCTestExpectation
    }

    private(set) var startedCount = 0
    private(set) var startedProviderKeys: [String] = []
    private var pendingFetches: [PendingFetch] = []
    private var startObservations: [UUID: StartObservation] = [:]
    private var teardownAttempt: AgentUsageAttempt?

    var pendingFetchCount: Int {
        pendingFetches.count
    }

    var pendingStartObservationCount: Int {
        startObservations.count
    }

    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt {
        startedCount += 1
        startedProviderKeys.append(provider.key)
        fulfillReadyStartObservations()
        if let teardownAttempt {
            return teardownAttempt
        }
        return await withCheckedContinuation { continuation in
            pendingFetches.append(PendingFetch(
                providerKey: provider.key,
                continuation: continuation
            ))
        }
    }

    func registerStartObservation(
        id: UUID,
        targetCount: Int,
        expectation: XCTestExpectation
    ) {
        precondition(targetCount > 0)
        if startedCount >= targetCount {
            expectation.fulfill()
        } else {
            startObservations[id] = StartObservation(
                id: id,
                targetCount: targetCount,
                expectation: expectation
            )
        }
    }

    func cancelStartObservation(id: UUID) {
        startObservations.removeValue(forKey: id)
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

    func finishAll(_ attempt: AgentUsageAttempt) {
        teardownAttempt = attempt
        startObservations.removeAll()
        let pendingFetches = self.pendingFetches
        self.pendingFetches.removeAll()
        for pendingFetch in pendingFetches {
            pendingFetch.continuation.resume(returning: attempt)
        }
    }

    private func resumePendingFetch(at index: Int, with attempt: AgentUsageAttempt) {
        let pendingFetch = pendingFetches.remove(at: index)
        pendingFetch.continuation.resume(returning: attempt)
    }

    private func fulfillReadyStartObservations() {
        let readyObservations = startObservations.values.filter {
            $0.targetCount <= startedCount
        }
        for observation in readyObservations {
            startObservations.removeValue(forKey: observation.id)
            observation.expectation.fulfill()
        }
    }
}

private final class ManualScheduler: AgentUsageScheduling {
    private(set) var interval: TimeInterval?
    private(set) var startCount = 0
    private var action: (@MainActor () -> Void)?

    func start(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        startCount += 1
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

private let testObservationTimeout: TimeInterval = 1
