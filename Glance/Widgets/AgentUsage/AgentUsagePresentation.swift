import Foundation

private enum AgentUsagePresentationCopy {
    static let fiveHour = "5h"
    static let sevenDay = "7d"
    static let max = "MAX"
    static let stale = "STALE"
    static let offline = "OFFLINE"
    static let signedOut = "SIGNED OUT"
    static let notReported = "Not reported"
    static let noQuotaWindows = "No quota windows reported"
    static let lastConfirmed = "Last confirmed"
}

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
        percent: Int?, displayState: AgentUsageDisplayState, bands: AgentUsageBands,
        isBlocked: Bool = false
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
                band: isBlocked ? .critical : .unknown,
                label: isBlocked ? AgentUsagePresentationCopy.max : nil,
                isDimmed: displayState == .stale,
                isOutlineOnly: !isBlocked
            )
        }

        let clampedPercent = min(max(percent, 0), fullPercent)
        let band: AgentUsageBand
        if isBlocked || clampedPercent >= bands.critical {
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
            label: isBlocked || clampedPercent == fullPercent
                ? AgentUsagePresentationCopy.max : nil,
            isDimmed: displayState == .stale,
            isOutlineOnly: false
        )
    }
}

struct AgentUsageWindowPresentation: Equatable {
    let title: String
    let percentText: String
    let resetText: String
    let meter: AgentUsageMeterModel
}

struct AgentUsageProviderPresentation: Equatable {
    let statusLabel: String?
    let statusBand: AgentUsageBand
    let reason: String?
    let sourceAgeText: String?
    let fiveHour: AgentUsageWindowPresentation
    let sevenDay: AgentUsageWindowPresentation

    static func make(
        state: AgentUsageRuntimeState, now: Date, timeZone: TimeZone,
        bands: AgentUsageBands = .standard
    ) -> Self {
        let snapshot = state.lastConfirmed
        let statusLabel: String?
        switch state.displayState {
        case .fresh:
            statusLabel = nil
        case .max:
            statusLabel = showsProviderMax(for: snapshot)
                ? AgentUsagePresentationCopy.max : nil
        case .stale:
            statusLabel = AgentUsagePresentationCopy.stale
        case .offline:
            statusLabel = AgentUsagePresentationCopy.offline
        case .signedOut:
            statusLabel = AgentUsagePresentationCopy.signedOut
        }

        let reason = snapshot?.blocker?.label
            ?? (snapshot?.sourceStatus == .noWindow
                ? AgentUsagePresentationCopy.noQuotaWindows : nil)

        return Self(
            statusLabel: statusLabel,
            statusBand: statusLabel == AgentUsagePresentationCopy.max
                ? .critical : .unknown,
            reason: reason,
            sourceAgeText: snapshot.map {
                AgentUsageSourceAgeFormatter.text(fetchedAt: $0.fetchedAt, now: now)
            },
            fiveHour: makeWindow(
                title: AgentUsagePresentationCopy.fiveHour,
                window: snapshot?.windows.fiveHour,
                displayState: state.displayState,
                isBlocked: snapshot?.blocker?.kind == .session,
                now: now,
                timeZone: timeZone,
                bands: bands
            ),
            sevenDay: makeWindow(
                title: AgentUsagePresentationCopy.sevenDay,
                window: snapshot?.windows.sevenDay,
                displayState: state.displayState,
                isBlocked: snapshot?.blocker?.kind == .weekly,
                now: now,
                timeZone: timeZone,
                bands: bands
            )
        )
    }

    private static func makeWindow(
        title: String,
        window: AgentUsageWindow?,
        displayState: AgentUsageDisplayState,
        isBlocked: Bool,
        now: Date,
        timeZone: TimeZone,
        bands: AgentUsageBands
    ) -> AgentUsageWindowPresentation {
        let meter = AgentUsageMeterModel.make(
            percent: window?.usedPercent,
            displayState: displayState,
            bands: bands,
            isBlocked: isBlocked
        )

        return AgentUsageWindowPresentation(
            title: title,
            percentText: window.map { "\($0.usedPercent)%" }
                ?? AgentUsagePresentationCopy.notReported,
            resetText: AgentUsageResetFormatter.text(
                resetsAt: window?.resetsAt,
                now: now,
                timeZone: timeZone
            ),
            meter: meter
        )
    }

    private static func showsProviderMax(for snapshot: AgentUsageSnapshot?) -> Bool {
        guard let snapshot else { return true }
        switch snapshot.blocker?.kind {
        case .session, .weekly:
            return false
        case .spend, .credits, .other:
            return true
        case nil:
            return ![snapshot.windows.fiveHour, snapshot.windows.sevenDay]
                .compactMap { $0 }
                .contains { $0.usedPercent == 100 }
        }
    }
}

private enum AgentUsageSourceAgeFormatter {
    private static let secondsPerMinute = 60
    private static let minutesPerHour = 60
    private static let hoursPerDay = 24

    static func text(fetchedAt: Date, now: Date) -> String {
        let elapsedSeconds = max(0, Int(now.timeIntervalSince(fetchedAt)))
        guard elapsedSeconds >= secondsPerMinute else {
            return "\(AgentUsagePresentationCopy.lastConfirmed) just now"
        }

        let elapsedMinutes = elapsedSeconds / secondsPerMinute
        guard elapsedMinutes >= minutesPerHour else {
            return "\(AgentUsagePresentationCopy.lastConfirmed) \(elapsedMinutes)m ago"
        }

        let elapsedHours = elapsedMinutes / minutesPerHour
        guard elapsedHours >= hoursPerDay else {
            return "\(AgentUsagePresentationCopy.lastConfirmed) \(elapsedHours)h ago"
        }

        return "\(AgentUsagePresentationCopy.lastConfirmed) \(elapsedHours / hoursPerDay)d ago"
    }
}

enum AgentUsageResetFormatter {
    private static let secondsPerMinute: TimeInterval = 60
    private static let minutesPerHour = 60
    private static let hoursPerDay = 24
    private static let minutesPerDay = minutesPerHour * hoursPerDay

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
        let countdown: String
        if remainingMinutes < minutesPerHour {
            countdown = "\(remainingMinutes)m"
        } else if remainingMinutes < minutesPerDay {
            let hours = remainingMinutes / minutesPerHour
            let minutes = remainingMinutes % minutesPerHour
            countdown = minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        } else {
            let days = remainingMinutes / minutesPerDay
            let hours = remainingMinutes % minutesPerDay / minutesPerHour
            countdown = hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
        }
        return "Resets \(formatter.string(from: resetsAt)) · in \(countdown)"
    }
}
