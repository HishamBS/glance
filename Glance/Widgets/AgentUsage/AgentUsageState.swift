enum AgentUsageDisplayState: Equatable {
    case fresh, max, stale, offline, signedOut
}

enum AgentUsageFetchFailure: String, Error, Equatable {
    case launchFailed, timeout, outputTooLarge, processFailed, invalidPayload
}

enum AgentUsageAttempt: Equatable {
    case success(AgentUsageSnapshot)
    case failure(AgentUsageFetchFailure)
}

struct AgentUsageRuntimeState: Equatable {
    private(set) var lastConfirmed: AgentUsageSnapshot?
    private(set) var consecutiveFailures = 0
    private(set) var displayState: AgentUsageDisplayState = .offline

    mutating func apply(_ attempt: AgentUsageAttempt) {
        self = applying(attempt)
    }

    func applying(_ attempt: AgentUsageAttempt) -> Self {
        var updated = self
        switch attempt {
        case .success(let snapshot):
            updated.consecutiveFailures = 0
            if snapshot.sourceStatus == .signedOut {
                updated.lastConfirmed = nil
                updated.displayState = .signedOut
                return updated
            }

            updated.lastConfirmed = snapshot
            let exhausted = [snapshot.windows.fiveHour, snapshot.windows.sevenDay]
                .compactMap { $0 }
                .contains { $0.usedPercent == 100 }
            updated.displayState = snapshot.sourceStatus == .limited
                || snapshot.blocker != nil || exhausted ? .max : .fresh
        case .failure:
            updated.consecutiveFailures += 1
            updated.displayState = updated.lastConfirmed == nil || updated.consecutiveFailures >= 2
                ? .offline : .stale
        }
        return updated
    }
}
