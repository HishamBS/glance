import XCTest
@testable import Glance

final class AgentUsageStateTests: XCTestCase {
    func testFirstFailureRetainsConfirmedSnapshotAsStale() {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.failure(.processFailed))
        XCTAssertEqual(state.displayState, .stale)
        XCTAssertEqual(state.consecutiveFailures, 1)
        XCTAssertNotNil(state.lastConfirmed)
    }

    func testFirstFailureWithoutConfirmedSnapshotIsOffline() {
        var state = AgentUsageRuntimeState()
        state.apply(.failure(.processFailed))
        XCTAssertEqual(state.displayState, .offline)
        XCTAssertEqual(state.consecutiveFailures, 1)
        XCTAssertNil(state.lastConfirmed)
    }

    func testSecondConsecutiveFailureIsOfflineAndRetainsHistory() {
        let snapshot = AgentUsageFixtures.snapshot()
        var state = AgentUsageRuntimeState()
        state.apply(.success(snapshot))
        state.apply(.failure(.processFailed))
        state.apply(.failure(.processFailed))
        XCTAssertEqual(state.displayState, .offline)
        XCTAssertEqual(state.consecutiveFailures, 2)
        XCTAssertEqual(state.lastConfirmed, snapshot)
    }

    func testSuccessAfterOfflineBecomesFreshAndClearsFailures() {
        let snapshot = AgentUsageFixtures.snapshot()
        var state = AgentUsageRuntimeState()
        state.apply(.failure(.processFailed))
        state.apply(.failure(.processFailed))
        state.apply(.success(snapshot))
        XCTAssertEqual(state.displayState, .fresh)
        XCTAssertEqual(state.consecutiveFailures, 0)
        XCTAssertEqual(state.lastConfirmed, snapshot)
    }

    func testLimitedSnapshotBecomesMax() {
        let snapshot = AgentUsageFixtures.snapshot(status: .limited)
        var state = AgentUsageRuntimeState()
        state.apply(.success(snapshot))
        XCTAssertEqual(state.displayState, .max)
        XCTAssertEqual(state.consecutiveFailures, 0)
        XCTAssertEqual(state.lastConfirmed, snapshot)
    }

    func testSpendBlockerBecomesMaxWithoutChangingWindows() {
        let blocker = AgentUsageBlocker(
            kind: .spend,
            label: "Spend limit reached",
            resetsAt: nil
        )
        let snapshot = AgentUsageFixtures.snapshot(
            blocker: blocker,
            fiveHour: 38,
            sevenDay: 82
        )
        var state = AgentUsageRuntimeState()
        state.apply(.success(snapshot))
        XCTAssertEqual(state.displayState, .max)
        XCTAssertEqual(state.lastConfirmed?.windows.fiveHour?.usedPercent, 38)
        XCTAssertEqual(state.lastConfirmed?.windows.sevenDay?.usedPercent, 82)
    }

    func testSignedOutSnapshotClearsHistoryImmediately() {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.failure(.processFailed))
        state.apply(.success(AgentUsageFixtures.snapshot(
            status: .signedOut,
            fiveHour: nil,
            sevenDay: nil
        )))
        XCTAssertEqual(state.displayState, .signedOut)
        XCTAssertEqual(state.consecutiveFailures, 0)
        XCTAssertNil(state.lastConfirmed)
    }

    func testApplyingReturnsUpdatedCopyWithoutMutatingOriginal() {
        let snapshot = AgentUsageFixtures.snapshot()
        let original = AgentUsageRuntimeState()
        let updated = original.applying(.success(snapshot))

        XCTAssertEqual(original.displayState, .offline)
        XCTAssertNil(original.lastConfirmed)
        XCTAssertEqual(updated.displayState, .fresh)
        XCTAssertEqual(updated.consecutiveFailures, 0)
        XCTAssertEqual(updated.lastConfirmed, snapshot)
    }
}
