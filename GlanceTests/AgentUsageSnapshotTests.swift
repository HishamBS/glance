import XCTest
@testable import Glance

final class AgentUsageSnapshotTests: XCTestCase {
    func testDecodesSpendBlockerWithoutChangingWindowPercentages() throws {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
        )

        let snapshot = try AgentUsageSnapshot.decode(data)

        XCTAssertEqual(snapshot.blocker?.kind, .spend)
        XCTAssertEqual(try XCTUnwrap(snapshot.windows.fiveHour).usedPercent, 38)
        XCTAssertEqual(try XCTUnwrap(snapshot.windows.sevenDay).usedPercent, 82)
    }

    func testDecodesOneMissingWindowWithoutRejectingTheOther() throws {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
        )

        let snapshot = try AgentUsageSnapshot.decode(data)

        XCTAssertNil(snapshot.windows.fiveHour)
        XCTAssertEqual(try XCTUnwrap(snapshot.windows.sevenDay).usedPercent, 82)
    }

    func testRejectsPercentagesOutsideZeroThroughOneHundred() {
        for usedPercent in [-1, 101] {
            let data = Data(
                #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":\#(usedPercent),"resetsAt":"2026-09-24T16:30:00Z"}}}"#.utf8
            )

            XCTAssertThrowsError(try AgentUsageSnapshot.decode(data)) { error in
                guard let snapshotError = error as? AgentUsageSnapshotError else {
                    XCTFail("Expected AgentUsageSnapshotError.invalidPercentage for \(usedPercent), got \(error)")
                    return
                }
                guard case .invalidPercentage = snapshotError else {
                    XCTFail("Expected AgentUsageSnapshotError.invalidPercentage for \(usedPercent), got \(snapshotError)")
                    return
                }
            }
        }
    }

    func testRejectsMalformedFetchedTimestamp() {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"not-a-timestamp","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
        )

        XCTAssertThrowsError(try AgentUsageSnapshot.decode(data))
    }

    func testPastResetTimestampDoesNotMutateUsage() throws {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T15:00:00Z"}}}"#.utf8
        )

        let snapshot = try AgentUsageSnapshot.decode(data)
        let fiveHour = try XCTUnwrap(snapshot.windows.fiveHour)
        let resetsAt = try XCTUnwrap(fiveHour.resetsAt)

        XCTAssertEqual(fiveHour.usedPercent, 38)
        XCTAssertLessThan(resetsAt, snapshot.fetchedAt)
    }

    func testDecodesSignedOutSnapshotWithEmptyWindows() throws {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"signedOut","blocker":null,"windows":{}}"#.utf8
        )

        let snapshot = try AgentUsageSnapshot.decode(data)

        XCTAssertEqual(snapshot.sourceStatus, .signedOut)
        XCTAssertNil(snapshot.blocker)
        XCTAssertNil(snapshot.windows.fiveHour)
        XCTAssertNil(snapshot.windows.sevenDay)
    }

    func testDecodesFractionalSecondTimestamps() throws {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00.123Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00.456Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00.789Z"}}}"#.utf8
        )

        let snapshot = try AgentUsageSnapshot.decode(data)
        let fiveHour = try XCTUnwrap(snapshot.windows.fiveHour)
        let sevenDay = try XCTUnwrap(snapshot.windows.sevenDay)

        XCTAssertNotNil(fiveHour.resetsAt)
        XCTAssertNotNil(sevenDay.resetsAt)
        XCTAssertEqual(fiveHour.usedPercent, 38)
        XCTAssertEqual(sevenDay.usedPercent, 82)
    }

    func testRejectsUnsupportedSnapshotVersion() {
        let data = Data(
            #"{"version":1,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
        )

        XCTAssertThrowsError(try AgentUsageSnapshot.decode(data)) { error in
            guard let snapshotError = error as? AgentUsageSnapshotError else {
                XCTFail("Expected AgentUsageSnapshotError.invalidIdentityOrVersion, got \(error)")
                return
            }
            guard case .invalidIdentityOrVersion = snapshotError else {
                XCTFail("Expected AgentUsageSnapshotError.invalidIdentityOrVersion, got \(snapshotError)")
                return
            }
        }
    }

    func testRejectsEmptyProviderOrAccount() {
        let identityCases = [
            (name: "empty provider", provider: "", account: "work"),
            (name: "empty account", provider: "claude", account: ""),
        ]

        for identityCase in identityCases {
            let data = Data(
                #"{"version":2,"provider":"\#(identityCase.provider)","account":"\#(identityCase.account)","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
            )

            XCTAssertThrowsError(try AgentUsageSnapshot.decode(data), identityCase.name) { error in
                guard let snapshotError = error as? AgentUsageSnapshotError else {
                    XCTFail("Expected AgentUsageSnapshotError.invalidIdentityOrVersion for \(identityCase.name), got \(error)")
                    return
                }
                guard case .invalidIdentityOrVersion = snapshotError else {
                    XCTFail("Expected AgentUsageSnapshotError.invalidIdentityOrVersion for \(identityCase.name), got \(snapshotError)")
                    return
                }
            }
        }
    }

    func testRejectsSevenDayPercentageAboveOneHundred() {
        let data = Data(
            #"{"version":2,"provider":"claude","account":"work","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"limited","blocker":{"kind":"spend","label":"Spend limit reached","resetsAt":null},"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":101,"resetsAt":"2026-09-27T07:00:00Z"}}}"#.utf8
        )

        XCTAssertThrowsError(try AgentUsageSnapshot.decode(data)) { error in
            guard let snapshotError = error as? AgentUsageSnapshotError else {
                XCTFail("Expected AgentUsageSnapshotError.invalidPercentage, got \(error)")
                return
            }
            guard case .invalidPercentage = snapshotError else {
                XCTFail("Expected AgentUsageSnapshotError.invalidPercentage, got \(snapshotError)")
                return
            }
        }
    }
}
