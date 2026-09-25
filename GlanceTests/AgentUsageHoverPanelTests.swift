import AppKit
import XCTest
@testable import Glance

final class AgentUsageHoverPanelTests: XCTestCase {
    func testHoverPanelCannotTakeFocus() {
        let panel = AgentUsageHoverPanel.makePanel()
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.ignoresMouseEvents)
    }
}
