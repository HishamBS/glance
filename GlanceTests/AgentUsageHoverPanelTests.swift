import AppKit
import SwiftUI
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
    func testHoverPanelUsesReadOnlyNonactivatingStyle() {
        let panel = AgentUsageHoverPanel.makePanel()

        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.styleMask.contains(.borderless))
        XCTAssertEqual(panel.styleMask, [.borderless, .nonactivatingPanel])
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor, .clear)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
    }

    @MainActor
    func testVisibleHoverPanelResizesAndReclampsForChangedContent() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let visibleFrame = screen.visibleFrame
        let panelID = "relayout"
        let screenMargin: CGFloat = 20
        let largerSize = CGSize(width: 320, height: 240)
        let anchor = CGRect(
            x: visibleFrame.midX - 10,
            y: visibleFrame.midY - 10,
            width: 20,
            height: 20
        )
        defer { AgentUsageHoverPanel.hide(id: panelID) }

        AgentUsageHoverPanel.show(rect: anchor, id: panelID) {
            Color.clear.frame(width: 80, height: 60)
        }

        let frame = try XCTUnwrap(
            AgentUsageHoverPanel.updateLayout(id: panelID, contentSize: largerSize)
        )

        XCTAssertEqual(frame.size, largerSize)
        XCTAssertGreaterThanOrEqual(frame.minX, visibleFrame.minX + screenMargin)
        XCTAssertGreaterThanOrEqual(frame.minY, visibleFrame.minY + screenMargin)
        XCTAssertLessThanOrEqual(frame.maxX, visibleFrame.maxX - screenMargin)
        XCTAssertLessThanOrEqual(frame.maxY, visibleFrame.maxY - screenMargin)
    }

    @MainActor
    func testVisibleHoverPanelFollowsUpdatedAnchor() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let visibleFrame = screen.visibleFrame
        let screenMargin: CGFloat = 20
        let panelID = "anchor-update"
        let initialAnchor = CGRect(
            x: visibleFrame.midX - 10,
            y: visibleFrame.midY - 10,
            width: 20,
            height: 20
        )
        let updatedAnchor = CGRect(
            x: visibleFrame.maxX - 30,
            y: initialAnchor.minY,
            width: 20,
            height: 20
        )
        defer { AgentUsageHoverPanel.hide(id: panelID) }

        AgentUsageHoverPanel.show(rect: initialAnchor, id: panelID) {
            Color.clear.frame(width: 240, height: 160)
        }
        let initialFrame = try XCTUnwrap(AgentUsageHoverPanel.visibleFrame(id: panelID))

        let returnedFrame = try XCTUnwrap(
            AgentUsageHoverPanel.updateAnchor(id: panelID, rect: updatedAnchor)
        )
        let visibleUpdatedFrame = try XCTUnwrap(
            AgentUsageHoverPanel.visibleFrame(id: panelID)
        )

        XCTAssertEqual(returnedFrame, visibleUpdatedFrame)
        XCTAssertGreaterThan(returnedFrame.minX, initialFrame.minX)
        XCTAssertEqual(returnedFrame.minY, initialFrame.minY)
        XCTAssertEqual(returnedFrame.size, initialFrame.size)
        XCTAssertEqual(returnedFrame.maxX, visibleFrame.maxX - screenMargin)
        XCTAssertGreaterThanOrEqual(returnedFrame.minX, visibleFrame.minX + screenMargin)
        XCTAssertGreaterThanOrEqual(returnedFrame.minY, visibleFrame.minY + screenMargin)
        XCTAssertLessThanOrEqual(returnedFrame.maxX, visibleFrame.maxX - screenMargin)
        XCTAssertLessThanOrEqual(returnedFrame.maxY, visibleFrame.maxY - screenMargin)
    }

    @MainActor
    func testLiveHoverPresentationResizesAndReclampsActualPanel() async throws {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        let config: ConfigData = [:]
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Riyadh"))
        let fresh = AgentUsageHoverCard.presentation(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: timeZone,
            config: config
        )
        state.apply(.failure(.processFailed))
        let stale = AgentUsageHoverCard.presentation(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: timeZone,
            config: config
        )
        let screen = try XCTUnwrap(NSScreen.main)
        let visibleFrame = screen.visibleFrame
        let screenMargin: CGFloat = 20
        let panelID = "live-content-relayout"
        let anchor = CGRect(
            x: visibleFrame.maxX - 30,
            y: visibleFrame.maxY - 30,
            width: 20,
            height: 20
        )
        let initialLayout = expectation(description: "initial hosted content laid out")
        let staleLayout = expectation(description: "stale hosted content relaid out")
        var observePresentationChange = false
        var staleLayoutRequested = false
        let harness = HoverPresentationHarness(presentation: fresh)
        defer { AgentUsageHoverPanel.hide(id: panelID) }

        AgentUsageHoverPanel.show(rect: anchor, id: panelID) {
            HoverPresentationHarnessView(
                harness: harness,
                provider: AgentUsageFixtures.provider(),
                onPresentationChange: {
                    guard observePresentationChange, !staleLayoutRequested else { return }
                    staleLayoutRequested = true
                    AgentUsageHoverPanel.requestLayout(id: panelID)
                    DispatchQueue.main.async {
                        staleLayout.fulfill()
                    }
                }
            )
        }
        AgentUsageHoverPanel.requestLayout(id: panelID)
        DispatchQueue.main.async {
            initialLayout.fulfill()
        }

        await fulfillment(of: [initialLayout], timeout: 1)
        let initialFrame = try XCTUnwrap(AgentUsageHoverPanel.visibleFrame(id: panelID))

        observePresentationChange = true
        harness.presentation = stale
        await fulfillment(of: [staleLayout], timeout: 1)
        let staleFrame = try XCTUnwrap(AgentUsageHoverPanel.visibleFrame(id: panelID))

        XCTAssertGreaterThan(staleFrame.height, initialFrame.height)
        XCTAssertGreaterThanOrEqual(staleFrame.minX, visibleFrame.minX + screenMargin)
        XCTAssertGreaterThanOrEqual(staleFrame.minY, visibleFrame.minY + screenMargin)
        XCTAssertLessThanOrEqual(staleFrame.maxX, visibleFrame.maxX - screenMargin)
        XCTAssertLessThanOrEqual(staleFrame.maxY, visibleFrame.maxY - screenMargin)
    }

    @MainActor
    func testHoverPresentationAdvancesSourceAgeAndResetCountdown() {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        state.apply(.failure(.processFailed))
        let config: ConfigData = [:]
        let timeZone = TimeZone(identifier: "Asia/Riyadh")!
        let oneMinuteLater = AgentUsageFixtures.now.addingTimeInterval(60)

        let initial = AgentUsageHoverCard.presentation(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: timeZone,
            config: config
        )
        let later = AgentUsageHoverCard.presentation(
            state: state,
            now: oneMinuteLater,
            timeZone: timeZone,
            config: config
        )

        XCTAssertEqual(initial.sourceAgeText, "Last confirmed just now")
        XCTAssertEqual(later.sourceAgeText, "Last confirmed 1m ago")
        XCTAssertEqual(initial.fiveHour.resetText, "Resets 7:30 PM · in 30m")
        XCTAssertEqual(later.fiveHour.resetText, "Resets 7:30 PM · in 29m")
        XCTAssertEqual(initial.fiveHour.percentText, "38%")
        XCTAssertEqual(later.fiveHour.percentText, "38%")
    }

    @MainActor
    func testHoverPresentationUsesCurrentConfiguredBands() {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        let defaultConfig: ConfigData = [:]
        let configuredBands: ConfigData = [
            "notice-level": .int(90),
            "warning-level": .int(95),
            "critical-level": .int(99),
        ]
        let timeZone = TimeZone(identifier: "Asia/Riyadh")!

        let defaults = AgentUsageHoverCard.presentation(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: timeZone,
            config: defaultConfig
        )
        let configured = AgentUsageHoverCard.presentation(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: timeZone,
            config: configuredBands
        )

        XCTAssertEqual(defaults.sevenDay.meter.band, .warning)
        XCTAssertEqual(configured.sevenDay.meter.band, .normal)
        XCTAssertEqual(defaults.sevenDay.percentText, "82%")
        XCTAssertEqual(configured.sevenDay.percentText, "82%")
    }

    @MainActor
    func testPendingHoverPresentsLatestUpdatedRect() async {
        var state = AgentUsageRuntimeState()
        state.apply(.success(AgentUsageFixtures.snapshot()))
        let presentation = AgentUsageProviderPresentation.make(
            state: state,
            now: AgentUsageFixtures.now,
            timeZone: TimeZone(identifier: "Asia/Riyadh")!
        )
        let initialRect = CGRect(x: 10, y: 20, width: 30, height: 40)
        let updatedRect = CGRect(x: 110, y: 120, width: 50, height: 60)
        let didPresent = expectation(description: "updated pending hover presented")
        let noSecondPresentation = expectation(description: "no duplicate hover presentation")
        noSecondPresentation.isInverted = true
        var presentedRequests: [AgentUsageHoverRequest] = []
        let controller = AgentUsageHoverController(
            delay: .milliseconds(20),
            present: { request in
                presentedRequests.append(request)
                if presentedRequests.count == 1 {
                    didPresent.fulfill()
                } else {
                    noSecondPresentation.fulfill()
                }
            },
            dismiss: { _ in }
        )
        defer { controller.exit(providerID: "A") }

        controller.enter(
            AgentUsageHoverRequest(
                providerID: "A",
                rect: initialRect,
                presentation: presentation
            )
        )
        controller.update(providerID: "A", rect: updatedRect)

        await fulfillment(of: [didPresent], timeout: 1)
        await fulfillment(of: [noSecondPresentation], timeout: 0.1)
        XCTAssertEqual(presentedRequests.count, 1)
        XCTAssertEqual(presentedRequests.first?.providerID, "A")
        XCTAssertEqual(presentedRequests.first?.rect, updatedRect)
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

    @MainActor
    func testExitingPendingProviderDismissesPreviouslyPresentedProvider() async {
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
        let didPresentA = expectation(description: "provider A presented")
        let didPresentB = expectation(description: "provider B not presented")
        didPresentB.isInverted = true
        let didDismiss = expectation(description: "visible provider dismissed")
        var dismissedProviderIDs: [String] = []
        let controller = AgentUsageHoverController(
            delay: .milliseconds(20),
            present: { request in
                if request.providerID == "A" {
                    didPresentA.fulfill()
                } else if request.providerID == "B" {
                    didPresentB.fulfill()
                }
            },
            dismiss: { providerID in
                dismissedProviderIDs.append(providerID)
                didDismiss.fulfill()
            }
        )
        defer {
            controller.exit(providerID: "A")
            controller.exit(providerID: "B")
        }

        controller.enter(requestA)
        await fulfillment(of: [didPresentA], timeout: 1)

        controller.enter(requestB)
        controller.exit(providerID: "B")

        await fulfillment(of: [didDismiss], timeout: 1)
        await fulfillment(of: [didPresentB], timeout: 0.1)
        XCTAssertEqual(dismissedProviderIDs, ["A"])
    }

    @MainActor
    func testStaleExitCannotCancelNewCurrentProvider() async {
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
        let didPresent = expectation(description: "current provider presented")
        didPresent.assertForOverFulfill = true
        let didDismiss = expectation(description: "current provider dismissed")
        didDismiss.assertForOverFulfill = true
        var presentedProviderIDs: [String] = []
        var dismissedProviderIDs: [String] = []
        let controller = AgentUsageHoverController(
            delay: .milliseconds(20),
            present: { request in
                presentedProviderIDs.append(request.providerID)
                didPresent.fulfill()
            },
            dismiss: { providerID in
                dismissedProviderIDs.append(providerID)
                didDismiss.fulfill()
            }
        )

        controller.enter(requestA)
        controller.enter(requestB)
        controller.exit(providerID: "A")

        await fulfillment(of: [didPresent], timeout: 1)
        XCTAssertEqual(presentedProviderIDs, ["B"])
        XCTAssertTrue(dismissedProviderIDs.isEmpty)

        controller.exit(providerID: "B")
        await fulfillment(of: [didDismiss], timeout: 1)
        XCTAssertEqual(dismissedProviderIDs, ["B"])
    }

    @MainActor
    func testPresentedReplacementSurvivesStalePreviousExit() async {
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
        let didPresentA = expectation(description: "provider A presented")
        let didPresentB = expectation(description: "provider B replaced A")
        let staleExitDismissed = expectation(description: "stale A exit did not dismiss")
        staleExitDismissed.isInverted = true
        let didDismissB = expectation(description: "provider B dismissed")
        var presentations: [String] = []
        var dismissals: [String] = []
        var finalExitStarted = false
        let controller = AgentUsageHoverController(
            delay: .milliseconds(20),
            present: { request in
                presentations.append(request.providerID)
                if request.providerID == "A" {
                    didPresentA.fulfill()
                } else if request.providerID == "B" {
                    didPresentB.fulfill()
                }
            },
            dismiss: { providerID in
                dismissals.append(providerID)
                if finalExitStarted {
                    didDismissB.fulfill()
                } else {
                    staleExitDismissed.fulfill()
                }
            }
        )

        controller.enter(requestA)
        await fulfillment(of: [didPresentA], timeout: 1)

        controller.enter(requestB)
        await fulfillment(of: [didPresentB], timeout: 1)

        controller.exit(providerID: "A")
        await fulfillment(of: [staleExitDismissed], timeout: 0.1)
        XCTAssertEqual(presentations, ["A", "B"])
        XCTAssertTrue(dismissals.isEmpty)

        finalExitStarted = true
        controller.exit(providerID: "B")
        await fulfillment(of: [didDismissB], timeout: 1)
        XCTAssertEqual(dismissals, ["B"])
    }
}

@MainActor
private final class HoverPresentationHarness: ObservableObject {
    @Published var presentation: AgentUsageProviderPresentation

    init(presentation: AgentUsageProviderPresentation) {
        self.presentation = presentation
    }
}

@MainActor
private struct HoverPresentationHarnessView: View {
    @ObservedObject var harness: HoverPresentationHarness
    let provider: AgentUsageProvider
    let onPresentationChange: () -> Void

    var body: some View {
        AgentUsageHoverCardContent(
            provider: provider,
            presentation: harness.presentation,
            onPresentationChange: onPresentationChange
        )
    }
}
