import Foundation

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
