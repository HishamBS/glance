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
}
