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
        switch attempt {
        case .success(let snapshot):
            consecutiveFailures = 0
            if snapshot.sourceStatus == .signedOut {
                lastConfirmed = nil
                displayState = .signedOut
                return
            }

            lastConfirmed = snapshot
            let exhausted = [snapshot.windows.fiveHour, snapshot.windows.sevenDay]
                .compactMap { $0 }
                .contains { $0.usedPercent == 100 }
            displayState = snapshot.sourceStatus == .limited
                || snapshot.blocker != nil || exhausted ? .max : .fresh
        case .failure:
            consecutiveFailures += 1
            displayState = lastConfirmed == nil || consecutiveFailures >= 2
                ? .offline : .stale
        }
    }
}
