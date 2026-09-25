import Foundation

enum AgentUsageBand: Equatable {
    case unknown, normal, notice, warning, critical
}

struct AgentUsageMeterModel: Equatable {
    private static let fullPercent = 100

    let fillFraction: Double
    let band: AgentUsageBand
    let label: String?
    let isDimmed: Bool
    let isOutlineOnly: Bool

    static func make(
        percent: Int?, displayState: AgentUsageDisplayState, bands: AgentUsageBands
    ) -> Self {
        if displayState == .offline || displayState == .signedOut {
            return Self(
                fillFraction: 0,
                band: .unknown,
                label: nil,
                isDimmed: false,
                isOutlineOnly: true
            )
        }

        guard let percent else {
            return Self(
                fillFraction: 0,
                band: .unknown,
                label: nil,
                isDimmed: displayState == .stale,
                isOutlineOnly: false
            )
        }

        let clampedPercent = min(max(percent, 0), fullPercent)
        let band: AgentUsageBand
        if clampedPercent >= bands.critical {
            band = .critical
        } else if clampedPercent >= bands.warning {
            band = .warning
        } else if clampedPercent >= bands.notice {
            band = .notice
        } else {
            band = .normal
        }

        return Self(
            fillFraction: Double(clampedPercent) / Double(fullPercent),
            band: band,
            label: clampedPercent == fullPercent ? "MAX" : nil,
            isDimmed: displayState == .stale,
            isOutlineOnly: false
        )
    }
}

enum AgentUsageResetFormatter {
    private static let secondsPerMinute: TimeInterval = 60
    private static let minutesPerHour = 60

    static func text(resetsAt: Date?, now: Date, timeZone: TimeZone) -> String {
        guard let resetsAt else { return "No reset reported" }
        guard resetsAt > now else { return "Reset due · awaiting refresh" }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a"

        let remainingMinutes = max(
            1,
            Int((resetsAt.timeIntervalSince(now) / secondsPerMinute).rounded(.up))
        )
        let countdown = remainingMinutes == minutesPerHour ? "1h" : "\(remainingMinutes)m"
        return "Resets \(formatter.string(from: resetsAt)) · in \(countdown)"
    }
}
