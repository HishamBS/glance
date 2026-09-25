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
}
