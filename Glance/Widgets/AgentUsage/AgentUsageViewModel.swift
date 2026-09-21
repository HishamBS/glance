import Foundation
import SwiftUI

/// Polls every declared provider on one timer and publishes their readings.
///
/// Providers are run concurrently and independently: one hanging script must
/// not delay the others, and one failing script must not blank the widget.
@MainActor
final class AgentUsageViewModel: ObservableObject {
    @Published private(set) var readings: [String: AgentUsageReading] = [:]
    @Published private(set) var providers: [AgentUsageProvider] = []

    private var timer: Timer?
    private var interval: TimeInterval = 60
    private let logger = AppLogger.shared

    /// Scripts are given a hard deadline. A provider that reaches out to a
    /// network is the normal case, and an unbounded wait would leak processes
    /// once per interval.
    private let deadline: TimeInterval = 20

    func configure(providers: [AgentUsageProvider], interval: TimeInterval) {
        let changed = providers != self.providers || interval != self.interval
        self.providers = providers
        self.interval = max(10, interval)
        guard changed else { return }
        readings = readings.filter { key, _ in providers.contains { $0.key == key } }
        restart()
    }

    private func restart() {
        timer?.invalidate()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = interval / 10
    }

    func refresh() {
        for provider in providers {
            Task.detached(priority: .utility) { [deadline, logger] in
                let reading = Self.run(provider, deadline: deadline, logger: logger)
                await MainActor.run { [weak self] in
                    self?.readings[provider.key] = reading
                }
            }
        }
    }

    private nonisolated static func run(_ provider: AgentUsageProvider,
                            deadline: TimeInterval,
                            logger: AppLogger) -> AgentUsageReading {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = ["-lc", provider.command]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do { try task.run() } catch {
            logger.warning("agent-usage \(provider.key): \(error.localizedDescription)", category: .agentUsage)
            return .unavailable
        }

        // Read before waitUntilExit: a script that fills the pipe buffer would
        // block forever otherwise.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()

        let expiry = Date().addingTimeInterval(deadline)
        while task.isRunning && Date() < expiry { usleep(50_000) }
        if task.isRunning {
            task.terminate()
            logger.warning("agent-usage \(provider.key): timed out", category: .agentUsage)
            return .unavailable
        }
        guard task.terminationStatus == 0, !data.isEmpty else { return .unavailable }
        return AgentUsageReading(json: data)
    }

    deinit { timer?.invalidate() }
}
