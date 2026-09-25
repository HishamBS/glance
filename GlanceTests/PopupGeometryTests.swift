import AppKit
import Foundation
import XCTest
@testable import Glance

final class PopupGeometryTests: XCTestCase {
    func testPopupClampsInsideTheOwningDisplay() {
        let origin = PopupGeometry.clampedOrigin(
            anchor: CGRect(x: 1910, y: 1060, width: 20, height: 20),
            content: CGSize(width: 260, height: 180),
            screen: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            margin: 20
        )
        XCTAssertLessThanOrEqual(origin.x + 260, 1900)
    }

    @MainActor
    func testScreenRectConvertsViewBoundsThroughOwningWindow() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 320, y: 240, width: 400, height: 300),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        let child = NSView(frame: CGRect(x: 40, y: 30, width: 80, height: 50))
        let contentView = try XCTUnwrap(window.contentView)
        contentView.addSubview(child)
        let expected = window.convertToScreen(child.convert(child.bounds, to: nil))

        let screenRect = try XCTUnwrap(PopupGeometry.screenRect(for: child))

        XCTAssertEqual(screenRect, expected)
        XCTAssertNotEqual(screenRect, child.frame)
    }

    @MainActor
    func testScreenRectReporterUpdatesWhenOwningWindowMoves() async throws {
        let initialReport = expectation(description: "initial screen rect reported")
        let movedReport = expectation(description: "moved screen rect reported")
        var initialRect: CGRect?
        var movedRect: CGRect?
        var windowHasMoved = false
        let reporter = ScreenRectReportingView { rect in
            if windowHasMoved {
                guard movedRect == nil else { return }
                movedRect = rect
                movedReport.fulfill()
            } else {
                guard initialRect == nil else { return }
                initialRect = rect
                initialReport.fulfill()
            }
        }
        reporter.frame = CGRect(x: 40, y: 30, width: 80, height: 50)
        let window = NSWindow(
            contentRect: CGRect(x: 320, y: 240, width: 400, height: 300),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        let contentView = try XCTUnwrap(window.contentView)
        contentView.addSubview(reporter)

        await fulfillment(of: [initialReport], timeout: 1)

        let windowDelta = CGVector(dx: 120, dy: -80)
        windowHasMoved = true
        window.setFrameOrigin(
            CGPoint(
                x: window.frame.origin.x + windowDelta.dx,
                y: window.frame.origin.y + windowDelta.dy
            )
        )

        await fulfillment(of: [movedReport], timeout: 1)

        let first = try XCTUnwrap(initialRect)
        let second = try XCTUnwrap(movedRect)
        XCTAssertEqual(
            second.origin,
            CGPoint(x: first.origin.x + windowDelta.dx, y: first.origin.y + windowDelta.dy)
        )
        XCTAssertEqual(second.size, first.size)
    }

    func testPopupClampsAllEdgesNonzeroOriginsAndOversizedContent() {
        let cases: [(
            name: String,
            anchor: CGRect,
            content: CGSize,
            screen: CGRect,
            margin: CGFloat,
            expected: CGPoint
        )] = [
            (
                "lower-left on negative-origin display",
                CGRect(x: -2000, y: -250, width: 20, height: 20),
                CGSize(width: 200, height: 100),
                CGRect(x: -1920, y: -200, width: 1920, height: 1080),
                20,
                CGPoint(x: -1900, y: -180)
            ),
            (
                "upper-right on positive-origin display",
                CGRect(x: 1760, y: 1090, width: 20, height: 10),
                CGSize(width: 200, height: 100),
                CGRect(x: 1000, y: 500, width: 800, height: 600),
                20,
                CGPoint(x: 1580, y: 980)
            ),
            (
                "anchor already inside available region",
                CGRect(x: 490, y: 600, width: 20, height: 20),
                CGSize(width: 200, height: 100),
                CGRect(x: 100, y: 200, width: 1000, height: 800),
                20,
                CGPoint(x: 400, y: 500)
            ),
            (
                "oversized content pinned to inset minimum",
                CGRect(x: 0, y: 600, width: 20, height: 20),
                CGSize(width: 600, height: 400),
                CGRect(x: -300, y: 400, width: 500, height: 300),
                20,
                CGPoint(x: -280, y: 420)
            ),
        ]

        for testCase in cases {
            let origin = PopupGeometry.clampedOrigin(
                anchor: testCase.anchor,
                content: testCase.content,
                screen: testCase.screen,
                margin: testCase.margin
            )
            XCTAssertEqual(origin, testCase.expected, testCase.name)
        }
    }
}
