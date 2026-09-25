import Darwin
import Foundation
import XCTest
@testable import Glance

final class AgentUsageCommandRunnerTests: XCTestCase {
    func testRunnerDecodesOneV2Object() async {
        let provider = AgentUsageFixtures.provider(
            command: "printf '%s' '\(AgentUsageFixtures.okJSON)'"
        )
        let attempt = await AgentUsageCommandRunner(deadline: .seconds(1)).fetch(provider)
        XCTAssertEqual(attempt, .success(AgentUsageFixtures.snapshot()))
    }

    func testRunnerTimesOutPastDeadline() async {
        let provider = AgentUsageFixtures.provider(command: "sleep 5")
        let attempt = await AgentUsageCommandRunner(deadline: .milliseconds(50)).fetch(provider)
        XCTAssertEqual(attempt, .failure(.timeout))
    }

    func testRunnerRejectsOversizedStdout() async {
        let provider = AgentUsageFixtures.provider(
            command: "/usr/bin/head -c 65537 /dev/zero"
        )
        let attempt = await AgentUsageCommandRunner(deadline: .seconds(1)).fetch(provider)
        XCTAssertEqual(attempt, .failure(.outputTooLarge))
    }

    func testRunnerRejectsOversizedStderr() async {
        let provider = AgentUsageFixtures.provider(
            command: "/usr/bin/head -c 65537 /dev/zero 1>&2; printf '%s' '\(AgentUsageFixtures.okJSON)'"
        )
        let attempt = await AgentUsageCommandRunner(deadline: .seconds(1)).fetch(provider)
        XCTAssertEqual(attempt, .failure(.outputTooLarge))
    }

    func testRunnerRejectsMalformedStdout() async {
        let provider = AgentUsageFixtures.provider(command: "printf '%s' 'not-json'")
        let attempt = await AgentUsageCommandRunner(deadline: .seconds(1)).fetch(provider)
        XCTAssertEqual(attempt, .failure(.invalidPayload))
    }

    func testRunnerMapsNonzeroExitWithoutExposingStderr() async {
        let provider = AgentUsageFixtures.provider(
            command: "printf '%s' 'secret-response-body' >&2; exit 7"
        )
        let attempt = await AgentUsageCommandRunner(deadline: .seconds(1)).fetch(provider)
        XCTAssertEqual(attempt, .failure(.processFailed))
        XCTAssertFalse(String(describing: attempt).contains("secret-response-body"))
    }

    func testRunnerForceKillsCommandThatIgnoresTermination() async {
        let provider = AgentUsageFixtures.provider(
            command: "trap '' TERM; sleep 1; printf '%s' 'not-json'"
        )
        let clock = ContinuousClock()
        let startedAt = clock.now

        let attempt = await AgentUsageCommandRunner(
            deadline: .milliseconds(50)
        ).fetch(provider)
        let elapsed = startedAt.duration(to: clock.now)

        XCTAssertEqual(attempt, .failure(.timeout), "elapsed: \(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(500), "elapsed: \(elapsed)")
    }

    func testRunnerKillsDescendantThatKeepsPipesOpenAfterShellExit() async {
        let pidFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("glance-agent-usage-\(UUID().uuidString).pid")
        defer {
            try? FileManager.default.removeItem(at: pidFileURL)
        }
        let provider = AgentUsageFixtures.provider(
            command: "trap '' HUP; sleep 1 & printf '%s' \"$!\" > '\(pidFileURL.path)'; exit 0"
        )
        let clock = ContinuousClock()
        let startedAt = clock.now

        let attempt = await AgentUsageCommandRunner(
            deadline: .milliseconds(50)
        ).fetch(provider)
        let elapsed = startedAt.duration(to: clock.now)

        XCTAssertEqual(attempt, .failure(.timeout), "elapsed: \(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(500), "elapsed: \(elapsed)")

        let pidText: String
        do {
            pidText = try String(contentsOf: pidFileURL, encoding: .utf8)
        } catch {
            XCTFail("Unable to read descendant PID: \(error)")
            return
        }
        guard let childPID = pid_t(
            pidText.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else {
            XCTFail("Invalid descendant PID")
            return
        }

        errno = 0
        let probeResult = Darwin.kill(childPID, 0)
        let probeErrno = errno
        XCTAssertEqual(probeResult, -1, "descendant PID still exists: \(childPID)")
        XCTAssertEqual(probeErrno, ESRCH, "descendant PID still exists: \(childPID)")
    }

    func testRunnerKillsTermIgnoringDescendantAfterLeaderAndPipesClose() async {
        let pidFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("glance-agent-usage-\(UUID().uuidString).pid")
        defer {
            try? FileManager.default.removeItem(at: pidFileURL)
        }
        let provider = AgentUsageFixtures.provider(
            command: "(trap '' TERM HUP; sleep 1) >/dev/null 2>&1 & printf '%s' \"$!\" > '\(pidFileURL.path)'; wait"
        )
        let clock = ContinuousClock()
        let startedAt = clock.now

        let attempt = await AgentUsageCommandRunner(
            deadline: .milliseconds(50)
        ).fetch(provider)
        let elapsed = startedAt.duration(to: clock.now)

        XCTAssertEqual(attempt, .failure(.timeout), "elapsed: \(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(500), "elapsed: \(elapsed)")

        let pidText: String
        do {
            pidText = try String(contentsOf: pidFileURL, encoding: .utf8)
        } catch {
            XCTFail("Unable to read descendant PID: \(error)")
            return
        }
        guard let childPID = pid_t(
            pidText.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else {
            XCTFail("Invalid descendant PID")
            return
        }

        errno = 0
        let probeResult = Darwin.kill(childPID, 0)
        let probeErrno = errno
        let cleanupEvidence = "descendant PID \(childPID), elapsed: \(elapsed)"
        XCTAssertEqual(probeResult, -1, cleanupEvidence)
        XCTAssertEqual(probeErrno, ESRCH, cleanupEvidence)
    }

    func testRunnerCleansDetachedChildAfterNormalShellExit() async {
        let pidFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("glance-agent-usage-\(UUID().uuidString).pid")
        defer {
            try? FileManager.default.removeItem(at: pidFileURL)
        }
        let provider = AgentUsageFixtures.provider(
            command: "(trap '' TERM HUP; sleep 1) >/dev/null 2>&1 & printf '%s' \"$!\" > '\(pidFileURL.path)'; exit 0"
        )
        let clock = ContinuousClock()
        let startedAt = clock.now

        let attempt = await AgentUsageCommandRunner(
            deadline: .seconds(1)
        ).fetch(provider)
        let elapsed = startedAt.duration(to: clock.now)

        XCTAssertEqual(attempt, .failure(.invalidPayload), "elapsed: \(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(500), "elapsed: \(elapsed)")

        let pidText: String
        do {
            pidText = try String(contentsOf: pidFileURL, encoding: .utf8)
        } catch {
            XCTFail("Unable to read descendant PID: \(error)")
            return
        }
        guard let childPID = pid_t(
            pidText.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else {
            XCTFail("Invalid descendant PID")
            return
        }

        errno = 0
        let probeResult = Darwin.kill(childPID, 0)
        let probeErrno = errno
        let cleanupEvidence = "descendant PID \(childPID), elapsed: \(elapsed)"
        XCTAssertEqual(probeResult, -1, cleanupEvidence)
        XCTAssertEqual(probeErrno, ESRCH, cleanupEvidence)
    }

    func testRunnerUsesBashForConfiguredCommands() async {
        let provider = AgentUsageFixtures.provider(
            command: "if [ -n \"$BASH_VERSION\" ]; then printf '%s' '\(AgentUsageFixtures.okJSON)'; else exit 9; fi"
        )

        let attempt = await AgentUsageCommandRunner(
            deadline: .seconds(1)
        ).fetch(provider)

        XCTAssertEqual(attempt, .success(AgentUsageFixtures.snapshot()))
    }
}
