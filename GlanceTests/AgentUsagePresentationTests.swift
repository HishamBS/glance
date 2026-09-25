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

    func testPastResetAwaitsRefresh() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let reset = date("2026-09-24T16:15:00Z")
        let text = AgentUsageResetFormatter.text(
            resetsAt: reset,
            now: reset,
            timeZone: timeZone
        )
        XCTAssertEqual(text, "Reset due · awaiting refresh")
    }

    func testMissingResetIsReportedExplicitly() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let text = AgentUsageResetFormatter.text(
            resetsAt: nil,
            now: date("2026-09-24T16:15:00Z"),
            timeZone: timeZone
        )
        XCTAssertEqual(text, "No reset reported")
    }

    func testResetCountdownUsesElapsedTimeAcrossDSTJump() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let text = AgentUsageResetFormatter.text(
            resetsAt: date("2026-03-08T07:30:00Z"),
            now: date("2026-03-08T06:30:00Z"),
            timeZone: timeZone
        )
        XCTAssertEqual(text, "Resets 3:30 AM · in 1h")
    }

    func testResetCountdownUsesReadableLargestUnits() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let now = date("2026-09-24T16:00:00Z")
        let cases: [(resetsAt: String, expected: String)] = [
            ("2026-09-24T16:59:00Z", "Resets 7:59 PM · in 59m"),
            ("2026-09-24T18:58:00Z", "Resets 9:58 PM · in 2h 58m"),
            ("2026-09-25T19:12:00Z", "Resets 10:12 PM · in 1d 3h"),
            ("2026-09-26T16:28:00Z", "Resets 7:28 PM · in 2d"),
        ]

        for testCase in cases {
            let text = AgentUsageResetFormatter.text(
                resetsAt: date(testCase.resetsAt),
                now: now,
                timeZone: timeZone
            )
            XCTAssertEqual(text, testCase.expected)
        }
    }

    func testHundredPercentIsFullRedMax() {
        let model = AgentUsageMeterModel.make(
            percent: 100,
            displayState: .max,
            bands: AgentUsageBands(notice: 50, warning: 75, critical: 90)
        )
        XCTAssertEqual(model.fillFraction, 1)
        XCTAssertEqual(model.band, .critical)
        XCTAssertEqual(model.label, "MAX")
        XCTAssertFalse(model.isDimmed)
        XCTAssertFalse(model.isOutlineOnly)
    }

    func testZeroPercentIsEmptyNormalMeter() {
        let model = AgentUsageMeterModel.make(
            percent: 0,
            displayState: .fresh,
            bands: AgentUsageBands(notice: 50, warning: 75, critical: 90)
        )
        XCTAssertEqual(model.fillFraction, 0)
        XCTAssertEqual(model.band, .normal)
        XCTAssertNil(model.label)
        XCTAssertFalse(model.isDimmed)
        XCTAssertFalse(model.isOutlineOnly)
    }

    func testThresholdBoundariesAreInclusive() {
        let cases: [(percent: Int, band: AgentUsageBand, fill: Double)] = [
            (50, .notice, 0.50),
            (75, .warning, 0.75),
            (90, .critical, 0.90),
        ]
        let bands = AgentUsageBands(notice: 50, warning: 75, critical: 90)

        for testCase in cases {
            let model = AgentUsageMeterModel.make(
                percent: testCase.percent,
                displayState: .fresh,
                bands: bands
            )
            XCTAssertEqual(model.band, testCase.band)
            XCTAssertEqual(model.fillFraction, testCase.fill)
        }
    }

    func testStaleMeterRetainsValueAndDims() {
        let model = AgentUsageMeterModel.make(
            percent: 82,
            displayState: .stale,
            bands: AgentUsageBands(notice: 50, warning: 75, critical: 90)
        )
        XCTAssertEqual(model.fillFraction, 0.82)
        XCTAssertEqual(model.band, .warning)
        XCTAssertTrue(model.isDimmed)
        XCTAssertFalse(model.isOutlineOnly)
    }

    func testOfflineMeterIsOutlineOnlyWithNoFill() {
        let model = AgentUsageMeterModel.make(
            percent: 82,
            displayState: .offline,
            bands: AgentUsageBands(notice: 50, warning: 75, critical: 90)
        )
        XCTAssertEqual(model.fillFraction, 0)
        XCTAssertEqual(model.band, .unknown)
        XCTAssertTrue(model.isOutlineOnly)
    }

    private func date(_ raw: String) -> Date {
        guard let value = ISO8601DateFormatter().date(from: raw) else {
            fatalError("invalid fixed date fixture")
        }
        return value
    }
}
