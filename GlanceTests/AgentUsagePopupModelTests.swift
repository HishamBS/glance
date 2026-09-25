import Foundation
import XCTest
@testable import Glance

final class AgentUsagePopupModelTests: XCTestCase {
    func testSpendBlockerShowsProviderMaxAndKeepsBothWindowValues() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot(
            status: .limited,
            blocker: AgentUsageBlocker(kind: .spend, label: "Spend limit reached", resetsAt: nil)
        )))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertEqual(model.statusLabel, "MAX")
        XCTAssertEqual(model.reason, "Spend limit reached")
        XCTAssertEqual(model.fiveHour.percentText, "38%")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
    }
}
