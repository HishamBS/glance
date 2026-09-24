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
}
