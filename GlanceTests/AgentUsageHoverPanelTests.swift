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

    @MainActor
    func testRapidHoverPresentsOnlyTheLatestProvider() async {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        let presentation = AgentUsageProviderPresentation.make(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: TimeZone(identifier: "Asia/Riyadh")!
        )
        let requestA = AgentUsageHoverRequest(
            providerID: "A",
            rect: CGRect(x: 0, y: 0, width: 10, height: 10),
            presentation: presentation
        )
        let requestB = AgentUsageHoverRequest(
            providerID: "B",
            rect: CGRect(x: 20, y: 20, width: 10, height: 10),
            presentation: presentation
        )
        var presentedProviderIDs: [String] = []
        let didPresent = expectation(description: "latest provider presented")
        didPresent.assertForOverFulfill = true
        let controller = AgentUsageHoverController(
            delay: .milliseconds(10),
            present: { request in
                presentedProviderIDs.append(request.providerID)
                didPresent.fulfill()
            },
            dismiss: { _ in }
        )
        defer { controller.exit(providerID: "B") }

        controller.enter(requestA)
        controller.enter(requestB)

        await fulfillment(of: [didPresent], timeout: 1)
        XCTAssertEqual(presentedProviderIDs, ["B"])
    }
}
