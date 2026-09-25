import Foundation

protocol AgentUsageCommandRunning {
    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt
}

struct AgentUsageCommandRunner: AgentUsageCommandRunning {
    private static let shellURL = URL(fileURLWithPath: "/bin/bash")
    private static let streamByteLimit = 64 * 1024
    private static let readChunkByteCount = 8 * 1024
    private static let defaultDeadline: Duration = .seconds(20)

    private let deadline: Duration

    init(deadline: Duration = AgentUsageCommandRunner.defaultDeadline) {
        self.deadline = deadline
    }

    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let completion = AgentUsageProcessCompletion()

        process.executableURL = Self.shellURL
        process.arguments = ["-lc", provider.command]
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { process in
            completion.finish(status: process.terminationStatus)
        }

        let stdoutTask = Self.startDraining(stdout.fileHandleForReading)
        let stderrTask = Self.startDraining(stderr.fileHandleForReading)

        do {
            try process.run()
        } catch {
            Self.closeWritingEnds(stdout: stdout, stderr: stderr)
            _ = await (stdoutTask.value, stderrTask.value)
            return .failure(.launchFailed)
        }

        Self.closeWritingEnds(stdout: stdout, stderr: stderr)
        let waitResult = await waitForExit(process, completion: completion)
        let (stdoutCapture, stderrCapture) = await (stdoutTask.value, stderrTask.value)

        guard case .exited(let status) = waitResult else {
            return .failure(.timeout)
        }
        guard !stdoutCapture.exceededLimit, !stderrCapture.exceededLimit else {
            return .failure(.outputTooLarge)
        }
        guard !stdoutCapture.readFailed, !stderrCapture.readFailed, status == 0 else {
            return .failure(.processFailed)
        }

        do {
            return .success(try AgentUsageSnapshot.decode(stdoutCapture.data))
        } catch {
            return .failure(.invalidPayload)
        }
    }

    private func waitForExit(
        _ process: Process,
        completion: AgentUsageProcessCompletion
    ) async -> AgentUsageProcessWaitResult {
        await withTaskGroup(
            of: AgentUsageProcessWaitResult.self,
            returning: AgentUsageProcessWaitResult.self
        ) { group in
            group.addTask {
                .exited(await completion.wait())
            }
            group.addTask {
                do {
                    try await Task.sleep(for: deadline)
                } catch {
                    return .timedOut
                }
                return .timedOut
            }

            let result = await group.next() ?? .timedOut
            if case .timedOut = result, process.isRunning {
                process.terminate()
            }
            group.cancelAll()
            return result
        }
    }

    private static func startDraining(
        _ handle: FileHandle
    ) -> Task<AgentUsageStreamCapture, Never> {
        Task.detached(priority: .utility) {
            var data = Data()
            data.reserveCapacity(streamByteLimit)
            var exceededLimit = false

            defer { try? handle.close() }

            do {
                while let chunk = try handle.read(upToCount: readChunkByteCount), !chunk.isEmpty {
                    let remainingByteCount = max(streamByteLimit - data.count, 0)
                    if remainingByteCount > 0 {
                        data.append(contentsOf: chunk.prefix(remainingByteCount))
                    }
                    if chunk.count > remainingByteCount {
                        exceededLimit = true
                    }
                }
                return AgentUsageStreamCapture(
                    data: data,
                    exceededLimit: exceededLimit,
                    readFailed: false
                )
            } catch {
                return AgentUsageStreamCapture(
                    data: data,
                    exceededLimit: exceededLimit,
                    readFailed: true
                )
            }
        }
    }

    private static func closeWritingEnds(stdout: Pipe, stderr: Pipe) {
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
    }
}

private enum AgentUsageProcessWaitResult {
    case exited(Int32)
    case timedOut
}

private struct AgentUsageStreamCapture {
    let data: Data
    let exceededLimit: Bool
    let readFailed: Bool
}

private final class AgentUsageProcessCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var status: Int32?
    private var continuation: CheckedContinuation<Int32, Never>?

    func finish(status: Int32) {
        lock.lock()
        guard self.status == nil else {
            lock.unlock()
            return
        }

        self.status = status
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()

        continuation?.resume(returning: status)
    }

    func wait() async -> Int32 {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let status {
                lock.unlock()
                continuation.resume(returning: status)
            } else {
                precondition(self.continuation == nil)
                self.continuation = continuation
                lock.unlock()
            }
        }
    }
}
