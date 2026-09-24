import Foundation
@testable import Glance

enum AgentUsageFixtures {
    static let now = Date(timeIntervalSince1970: 1_790_254_800)
    static let okJSON = #"{"version":2,"provider":"fixture","account":"personal","fetchedAt":"2026-09-24T16:00:00Z","sourceStatus":"ok","blocker":null,"windows":{"fiveHour":{"usedPercent":38,"resetsAt":"2026-09-24T16:30:00Z"},"sevenDay":{"usedPercent":82,"resetsAt":"2026-09-27T07:00:00Z"}}}"#

    static func snapshot(
        status: AgentUsageSourceStatus = .ok,
        blocker: AgentUsageBlocker? = nil,
        fiveHour: Int? = 38,
        sevenDay: Int? = 82
    ) -> AgentUsageSnapshot {
        AgentUsageSnapshot(
            version: 2, provider: "fixture", account: "personal", fetchedAt: now,
            sourceStatus: status, blocker: blocker,
            windows: AgentUsageWindows(
                fiveHour: fiveHour.map {
                    AgentUsageWindow(
                        usedPercent: $0,
                        resetsAt: Date(timeIntervalSince1970: 1_790_256_600)
                    )
                },
                sevenDay: sevenDay.map {
                    AgentUsageWindow(
                        usedPercent: $0,
                        resetsAt: Date(timeIntervalSince1970: 1_790_481_600)
                    )
                }
            )
        )
    }

    static func provider(command: String = "printf '{}'") -> AgentUsageProvider {
        guard let provider = AgentUsageProvider([
            "key": .string("fixture"), "command": .string(command)
        ]) else {
            fatalError("invalid fixed provider fixture")
        }
        return provider
    }
}
