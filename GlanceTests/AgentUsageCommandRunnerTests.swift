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
}
