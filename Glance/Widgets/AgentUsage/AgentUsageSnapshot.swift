import Foundation

enum AgentUsageSourceStatus: String, Decodable, Equatable {
    case ok, limited, signedOut, noWindow
}

enum AgentUsageBlockerKind: String, Decodable, Equatable {
    case session, weekly, spend, credits, other
}

struct AgentUsageBlocker: Decodable, Equatable {
    let kind: AgentUsageBlockerKind
    let label: String
    let resetsAt: Date?
}

struct AgentUsageWindow: Decodable, Equatable {
    let usedPercent: Int
    let resetsAt: Date?
}

struct AgentUsageWindows: Decodable, Equatable {
    let fiveHour: AgentUsageWindow?
    let sevenDay: AgentUsageWindow?
}

struct AgentUsageSnapshot: Decodable, Equatable {
    let version: Int
    let provider: String
    let account: String
    let fetchedAt: Date
    let sourceStatus: AgentUsageSourceStatus
    let blocker: AgentUsageBlocker?
    let windows: AgentUsageWindows

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let ordinary = ISO8601DateFormatter()
            ordinary.formatOptions = [.withInternetDateTime]
            guard let date = fractional.date(from: raw) ?? ordinary.date(from: raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "invalid ISO-8601 timestamp"
                )
            }
            return date
        }

        let value = try decoder.decode(Self.self, from: data)
        guard value.version == 2,
              !value.provider.isEmpty,
              !value.account.isEmpty
        else {
            throw AgentUsageSnapshotError.invalidIdentityOrVersion
        }
        for window in [value.windows.fiveHour, value.windows.sevenDay].compactMap({ $0 }) {
            guard (0...100).contains(window.usedPercent) else {
                throw AgentUsageSnapshotError.invalidPercentage
            }
        }
        return value
    }
}

enum AgentUsageSnapshotError: Error, Equatable {
    case invalidIdentityOrVersion
    case invalidPercentage
}
