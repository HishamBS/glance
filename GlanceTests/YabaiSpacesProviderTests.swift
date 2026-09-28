import XCTest
@testable import Glance

final class YabaiSpacesProviderTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func window(
        id: Int, app: String, space: Int, axReference: Bool
    ) -> String {
        """
        {"id":\(id),"app":"\(app)","title":"","space":\(space),"has-focus":false,
         "stack-index":0,"is-hidden":false,"is-floating":false,"is-sticky":false,
         "has-ax-reference":\(axReference)}
        """
    }

    func testSpacesListOnlyWindowsYabaiCanReachOrThatAreOnScreen() throws {
        let spaces = try decode(
            [YabaiSpace].self,
            #"[{"index":1,"has-focus":true},{"index":2,"has-focus":false}]"#
        )
        let windows = try decode([YabaiWindow].self, "[" + [
            window(id: 122, app: "Paseo", space: 1, axReference: true),
            window(id: 114, app: "Calendar", space: 1, axReference: false),
            window(id: 1057, app: "OpenClaw", space: 1, axReference: false),
            window(id: 91, app: "Telegram", space: 1, axReference: false),
            window(id: 2983, app: "JumpConnect", space: 2, axReference: false),
        ].joined(separator: ",") + "]")

        let rows: [(onScreen: Set<Int>, expected: [Int: [String]])] = [
            ([122], [1: ["Paseo"]]),
            ([122, 91], [1: ["Paseo", "Telegram"]]),
        ]

        for row in rows {
            let result = YabaiSpacesProvider.spacesWithWindows(
                spaces: spaces, windows: windows, onScreenWindowIDs: row.onScreen
            )
            let apps = Dictionary(uniqueKeysWithValues: result.map {
                ($0.id, $0.windows.compactMap(\.appName).sorted())
            })
            XCTAssertEqual(apps, row.expected, "on screen: \(row.onScreen.sorted())")
        }
    }
}
