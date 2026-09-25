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
        XCTAssertEqual(model.statusBand, .critical)
        XCTAssertEqual(model.reason, "Spend limit reached")
        XCTAssertEqual(model.fiveHour.percentText, "38%")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
    }

    func testSessionAtHundredMarksOnlySessionMaxAndKeepsWeeklyVisible() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot(fiveHour: 100, sevenDay: 82)))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertNil(model.statusLabel)
        XCTAssertEqual(model.fiveHour.percentText, "100%")
        XCTAssertEqual(model.fiveHour.meter.fillFraction, 1)
        XCTAssertEqual(model.fiveHour.meter.band, .critical)
        XCTAssertEqual(model.fiveHour.meter.label, "MAX")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
        XCTAssertNil(model.sevenDay.meter.label)
    }

    func testFreshMissingWindowMarksOnlyThatRowNotReported() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot(fiveHour: nil, sevenDay: 82)))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertNil(model.statusLabel)
        XCTAssertNil(model.reason)
        XCTAssertEqual(model.fiveHour.percentText, "Not reported")
        XCTAssertEqual(model.fiveHour.resetText, "No reset reported")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
        XCTAssertGreaterThan(model.sevenDay.meter.fillFraction, 0)
    }

    func testNoWindowStatusExplainsBothUnreportedRows() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot(
            status: .noWindow, fiveHour: nil, sevenDay: nil
        )))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertNil(model.statusLabel)
        XCTAssertEqual(model.reason, "No quota windows reported")
        XCTAssertEqual(model.fiveHour.percentText, "Not reported")
        XCTAssertEqual(model.sevenDay.percentText, "Not reported")
    }

    func testStaleStateKeepsValuesDimmedAndShowsSourceAge() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.failure(.processFailed))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state,
            now: AgentUsageFixtures.now.addingTimeInterval(15 * 60),
            timeZone: timeZone
        )
        XCTAssertEqual(model.statusLabel, "STALE")
        XCTAssertEqual(model.sourceAgeText, "Last confirmed 15m ago")
        XCTAssertEqual(model.fiveHour.percentText, "38%")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
        XCTAssertTrue(model.fiveHour.meter.isDimmed)
        XCTAssertFalse(model.fiveHour.meter.isOutlineOnly)
        XCTAssertTrue(model.sevenDay.meter.isDimmed)
        XCTAssertFalse(model.sevenDay.meter.isOutlineOnly)
    }

    func testOfflineStateKeepsLabelledHistoryButRemovesActiveFills() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.failure(.processFailed))
        state.apply(.failure(.processFailed))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state,
            now: AgentUsageFixtures.now.addingTimeInterval(15 * 60),
            timeZone: timeZone
        )
        XCTAssertEqual(model.statusLabel, "OFFLINE")
        XCTAssertEqual(model.sourceAgeText, "Last confirmed 15m ago")
        XCTAssertEqual(model.fiveHour.percentText, "38%")
        XCTAssertEqual(model.sevenDay.percentText, "82%")
        XCTAssertEqual(model.fiveHour.meter.fillFraction, 0)
        XCTAssertTrue(model.fiveHour.meter.isOutlineOnly)
        XCTAssertEqual(model.sevenDay.meter.fillFraction, 0)
        XCTAssertTrue(model.sevenDay.meter.isOutlineOnly)
    }

    func testSignedOutStateDoesNotMasqueradeOldHistoryAsCurrent() throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.success(AgentUsageFixtures.snapshot(
            status: .signedOut, fiveHour: nil, sevenDay: nil
        )))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let model = AgentUsageProviderPresentation.make(
            state: state, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertEqual(model.statusLabel, "SIGNED OUT")
        XCTAssertNil(model.reason)
        XCTAssertNil(model.sourceAgeText)
        XCTAssertEqual(model.fiveHour.percentText, "Not reported")
        XCTAssertEqual(model.sevenDay.percentText, "Not reported")
        XCTAssertEqual(model.fiveHour.meter.fillFraction, 0)
        XCTAssertTrue(model.fiveHour.meter.isOutlineOnly)
        XCTAssertEqual(model.sevenDay.meter.fillFraction, 0)
        XCTAssertTrue(model.sevenDay.meter.isOutlineOnly)
    }

    func testCompactMeterSemanticsDistinguishMissingWindowFromZeroPercent() throws {
        var missingState = AgentUsageRuntimeState()
        missingState.apply(.success(AgentUsageFixtures.snapshot(fiveHour: nil)))
        var zeroState = AgentUsageRuntimeState()
        zeroState.apply(.success(AgentUsageFixtures.snapshot(fiveHour: 0)))
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let missing = AgentUsageProviderPresentation.make(
            state: missingState, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        let zero = AgentUsageProviderPresentation.make(
            state: zeroState, now: AgentUsageFixtures.now, timeZone: timeZone
        )
        XCTAssertEqual(missing.fiveHour.percentText, "Not reported")
        XCTAssertEqual(zero.fiveHour.percentText, "0%")
        XCTAssertEqual(missing.fiveHour.meter.fillFraction, 0)
        XCTAssertTrue(missing.fiveHour.meter.isOutlineOnly)
        XCTAssertEqual(missing.fiveHour.meter.band, .unknown)
        XCTAssertEqual(zero.fiveHour.meter.fillFraction, 0)
        XCTAssertFalse(zero.fiveHour.meter.isOutlineOnly)
        XCTAssertEqual(zero.fiveHour.meter.band, .normal)
    }

    func testSessionAndWeeklyBlockersMarkOnlyTheirMatchingRows() throws {
        let cases = [
            (
                blocker: AgentUsageBlocker(
                    kind: .session, label: "Session limit reached", resetsAt: nil
                ),
                fiveHourLabel: "MAX" as String?, sevenDayLabel: nil as String?
            ),
            (
                blocker: AgentUsageBlocker(
                    kind: .weekly, label: "Weekly limit reached", resetsAt: nil
                ),
                fiveHourLabel: nil as String?, sevenDayLabel: "MAX" as String?
            ),
        ]
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))

        for testCase in cases {
            var state = AgentUsageRuntimeState()
            state.apply(.success(AgentUsageFixtures.snapshot(
                status: .limited, blocker: testCase.blocker
            )))
            let model = AgentUsageProviderPresentation.make(
                state: state, now: AgentUsageFixtures.now, timeZone: timeZone
            )
            XCTAssertNil(model.statusLabel)
            XCTAssertEqual(model.fiveHour.percentText, "38%")
            XCTAssertEqual(model.sevenDay.percentText, "82%")
            XCTAssertEqual(model.fiveHour.meter.label, testCase.fiveHourLabel)
            XCTAssertEqual(model.sevenDay.meter.label, testCase.sevenDayLabel)
        }
    }
}
