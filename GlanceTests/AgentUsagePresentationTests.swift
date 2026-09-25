import Foundation
import XCTest
@testable import Glance

final class AgentUsagePresentationTests: XCTestCase {
    func testResetShowsLocalTimeAndCountdown() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let text = AgentUsageResetFormatter.text(
            resetsAt: date("2026-09-24T16:30:00Z"),
            now: date("2026-09-24T16:15:00Z"),
            timeZone: timeZone
        )
        XCTAssertEqual(text, "Resets 7:30 PM · in 15m")
    }

    private func date(_ raw: String) -> Date {
        guard let value = ISO8601DateFormatter().date(from: raw) else {
            fatalError("invalid fixed date fixture")
        }
        return value
    }
}
