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
}

private actor ControllableRunner: AgentUsageCommandRunning {
    private(set) var startedCount = 0
    private var continuations: [CheckedContinuation<AgentUsageAttempt, Never>] = []

    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt {
        startedCount += 1
        return await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func finishNext(_ attempt: AgentUsageAttempt) {
        guard let continuation = continuations.first else {
            preconditionFailure("No suspended fetch to finish")
        }
        continuations.removeFirst()
        continuation.resume(returning: attempt)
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
