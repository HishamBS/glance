import XCTest
@testable import Glance

final class AppLaunchPolicyTests: XCTestCase {
    func testHostedUnitTestFlagSuppressesApplicationStartup() {
        XCTAssertFalse(
            AppLaunchPolicy.shouldInitialize(environment: ["GLANCE_TEST_HOST": "1"])
        )
        XCTAssertTrue(AppLaunchPolicy.shouldInitialize(environment: [:]))
        XCTAssertTrue(
            AppLaunchPolicy.shouldInitialize(environment: ["GLANCE_TEST_HOST": "0"])
        )
    }
}
