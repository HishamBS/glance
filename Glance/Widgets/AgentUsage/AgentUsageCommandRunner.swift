import Darwin
import Foundation

protocol AgentUsageCommandRunning {
    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt
}

struct AgentUsageCommandRunner: AgentUsageCommandRunning {
    private static let shellPath = "/bin/bash"
    private static let shellCommandArgument = "-lc"
    private static let streamByteLimit = 64 * 1024
    private static let readChunkByteCount = 8 * 1024
    private static let defaultDeadline: Duration = .seconds(20)
    private static let terminationGrace: Duration = .milliseconds(100)
    private static let cleanupGrace: Duration = .milliseconds(250)
    private static let pollIntervalMilliseconds: Int32 = 5

    private let deadline: Duration

    init(deadline: Duration = AgentUsageCommandRunner.defaultDeadline) {
        self.deadline = deadline
    }

    func fetch(_ provider: AgentUsageProvider) async -> AgentUsageAttempt {
        guard let stdoutPipe = AgentUsagePipe() else {
            return .failure(.launchFailed)
        }
        guard let stderrPipe = AgentUsagePipe() else {
            stdoutPipe.closeAll()
            return .failure(.launchFailed)
        }
        defer {
            stdoutPipe.closeAll()
            stderrPipe.closeAll()
        }

        let processID = Self.spawn(
            command: provider.command,
            stdoutPipe: stdoutPipe,
            stderrPipe: stderrPipe
        )
        stdoutPipe.closeWrite()
        stderrPipe.closeWrite()

        guard let processID else {
            return .failure(.launchFailed)
        }

        var stdoutDrain = AgentUsageStreamDrain(
            pipe: stdoutPipe,
            byteLimit: Self.streamByteLimit
        )
        var stderrDrain = AgentUsageStreamDrain(
            pipe: stderrPipe,
            byteLimit: Self.streamByteLimit
        )
        let clock = ContinuousClock()
        let operationDeadline = clock.now.advanced(by: deadline)
        var waitStatus: Int32?
        var waitFailed = false
        var requestedFailure: AgentUsageFetchFailure?
        var terminationDeadline: ContinuousClock.Instant?
        var cleanupDeadline: ContinuousClock.Instant?
        var sentKill = false
        var processGroupGone = false
        var transferredReap = false

        while true {
            if waitStatus == nil, !waitFailed, !transferredReap {
                switch Self.pollLeader(processID) {
                case .running:
                    break
                case .exited(let status):
                    waitStatus = status
                case .failed:
                    waitFailed = true
                }
            }

            let now = clock.now
            let normalCleanupInProgress = terminationDeadline != nil
                && requestedFailure == nil
            if Task.isCancelled
                || (now >= operationDeadline && !normalCleanupInProgress) {
                requestedFailure = .timeout
            } else if requestedFailure == nil,
                      stdoutDrain.exceededLimit || stderrDrain.exceededLimit {
                requestedFailure = .outputTooLarge
            } else if requestedFailure == nil,
                      waitFailed || stdoutDrain.readFailed || stderrDrain.readFailed {
                requestedFailure = .processFailed
            }

            if requestedFailure != nil, terminationDeadline == nil {
                Self.signalProcessGroup(processID, signal: SIGTERM)
                terminationDeadline = now.advanced(by: Self.terminationGrace)
                cleanupDeadline = now.advanced(by: Self.cleanupGrace)
            }

            let leaderFinished = waitStatus != nil || waitFailed || transferredReap
            let streamsFinished = stdoutDrain.isFinished && stderrDrain.isFinished
            if terminationDeadline == nil, leaderFinished, streamsFinished {
                processGroupGone = Self.processGroupIsGone(processID)
                if !processGroupGone {
                    Self.signalProcessGroup(processID, signal: SIGTERM)
                    terminationDeadline = now.advanced(by: Self.terminationGrace)
                    cleanupDeadline = now.advanced(by: Self.cleanupGrace)
                }
            }

            if let terminationDeadline,
               now >= terminationDeadline,
               !processGroupGone,
               !sentKill {
                Self.signalProcessGroup(processID, signal: SIGKILL)
                sentKill = true
                stdoutDrain.stop()
                stderrDrain.stop()
            }

            if terminationDeadline != nil, !processGroupGone {
                processGroupGone = Self.processGroupIsGone(processID)
            }

            let groupCleanupFinished = terminationDeadline == nil || processGroupGone
            if leaderFinished,
               streamsFinished,
               groupCleanupFinished {
                break
            }

            if let cleanupDeadline, now >= cleanupDeadline {
                if !sentKill, !processGroupGone {
                    Self.signalProcessGroup(processID, signal: SIGKILL)
                    sentKill = true
                }
                stdoutDrain.stop()
                stderrDrain.stop()

                if waitStatus == nil, !waitFailed {
                    switch Self.pollLeader(processID) {
                    case .running:
                        Self.reapEventually(processID)
                        transferredReap = true
                    case .exited(let status):
                        waitStatus = status
                    case .failed:
                        waitFailed = true
                    }
                }
                break
            }

            if Self.pollStreams(stdout: &stdoutDrain, stderr: &stderrDrain) {
                if requestedFailure == nil {
                    requestedFailure = .processFailed
                }
            }
            await Task.yield()
        }

        if let requestedFailure {
            return .failure(requestedFailure)
        }
        guard !stdoutDrain.exceededLimit, !stderrDrain.exceededLimit else {
            return .failure(.outputTooLarge)
        }
        guard !stdoutDrain.readFailed,
              !stderrDrain.readFailed,
              !waitFailed,
              waitStatus == 0
        else {
            return .failure(.processFailed)
        }

        do {
            return .success(try AgentUsageSnapshot.decode(stdoutDrain.data))
        } catch {
            return .failure(.invalidPayload)
        }
    }

    private static func spawn(
        command: String,
        stdoutPipe: AgentUsagePipe,
        stderrPipe: AgentUsagePipe
    ) -> pid_t? {
        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            return nil
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        guard posix_spawn_file_actions_adddup2(
            &fileActions,
            stdoutPipe.writeDescriptor,
            STDOUT_FILENO
        ) == 0,
        posix_spawn_file_actions_adddup2(
            &fileActions,
            stderrPipe.writeDescriptor,
            STDERR_FILENO
        ) == 0,
        posix_spawn_file_actions_addclose(
            &fileActions,
            stdoutPipe.readDescriptor
        ) == 0,
        posix_spawn_file_actions_addclose(
            &fileActions,
            stdoutPipe.writeDescriptor
        ) == 0,
        posix_spawn_file_actions_addclose(
            &fileActions,
            stderrPipe.readDescriptor
        ) == 0,
        posix_spawn_file_actions_addclose(
            &fileActions,
            stderrPipe.writeDescriptor
        ) == 0
        else {
            return nil
        }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            return nil
        }
        defer { posix_spawnattr_destroy(&attributes) }

        guard posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawnattr_setflags(
                &attributes,
                Int16(POSIX_SPAWN_SETPGROUP)
              ) == 0
        else {
            return nil
        }

        var processID: pid_t = 0
        let spawnResult = shellPath.withCString { executablePath in
            shellPath.withCString { executableArgument in
                shellCommandArgument.withCString { commandArgument in
                    command.withCString { commandString in
                        var arguments: [UnsafeMutablePointer<CChar>?] = [
                            UnsafeMutablePointer(mutating: executableArgument),
                            UnsafeMutablePointer(mutating: commandArgument),
                            UnsafeMutablePointer(mutating: commandString),
                            nil
                        ]
                        return arguments.withUnsafeMutableBufferPointer { buffer in
                            posix_spawn(
                                &processID,
                                executablePath,
                                &fileActions,
                                &attributes,
                                buffer.baseAddress,
                                environ
                            )
                        }
                    }
                }
            }
        }

        guard spawnResult == 0, processID > 0 else {
            return nil
        }
        return processID
    }

    private static func pollStreams(
        stdout: inout AgentUsageStreamDrain,
        stderr: inout AgentUsageStreamDrain
    ) -> Bool {
        var descriptors: [pollfd] = []
        if let descriptor = stdout.descriptor {
            descriptors.append(pollfd(
                fd: descriptor,
                events: Int16(POLLIN | POLLHUP | POLLERR),
                revents: 0
            ))
        }
        if let descriptor = stderr.descriptor {
            descriptors.append(pollfd(
                fd: descriptor,
                events: Int16(POLLIN | POLLHUP | POLLERR),
                revents: 0
            ))
        }

        guard !descriptors.isEmpty else {
            return false
        }

        let pollResult = descriptors.withUnsafeMutableBufferPointer { buffer in
            Darwin.poll(
                buffer.baseAddress,
                nfds_t(buffer.count),
                pollIntervalMilliseconds
            )
        }
        if pollResult < 0 {
            return errno != EINTR
        }

        for descriptor in descriptors where descriptor.revents != 0 {
            if descriptor.fd == stdout.descriptor {
                stdout.readOnce(chunkByteCount: readChunkByteCount)
            } else if descriptor.fd == stderr.descriptor {
                stderr.readOnce(chunkByteCount: readChunkByteCount)
            }
        }
        return false
    }

    private static func pollLeader(_ processID: pid_t) -> AgentUsageLeaderPoll {
        var status: Int32 = 0
        while true {
            let result = Darwin.waitpid(processID, &status, WNOHANG)
            if result == processID {
                return .exited(status)
            }
            if result == 0 {
                return .running
            }
            if result == -1, errno == EINTR {
                continue
            }
            return .failed
        }
    }

    private static func signalProcessGroup(_ processID: pid_t, signal: Int32) {
        guard processID > 0 else { return }
        _ = Darwin.kill(-processID, signal)
    }

    private static func processGroupIsGone(_ processID: pid_t) -> Bool {
        guard processID > 0 else { return true }
        while true {
            if Darwin.kill(-processID, 0) == 0 {
                return false
            }
            if errno == ESRCH {
                return true
            }
            if errno == EINTR {
                continue
            }
            return false
        }
    }

    private static func reapEventually(_ processID: pid_t) {
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            while true {
                let result = Darwin.waitpid(processID, &status, 0)
                if result == processID {
                    return
                }
                if result == -1, errno == EINTR {
                    continue
                }
                return
            }
        }
    }
}

private enum AgentUsageLeaderPoll {
    case running
    case exited(Int32)
    case failed
}

private final class AgentUsagePipe {
    private(set) var readDescriptor: Int32
    private(set) var writeDescriptor: Int32

    init?() {
        var descriptors: [Int32] = [-1, -1]
        let pipeResult = descriptors.withUnsafeMutableBufferPointer { buffer in
            Darwin.pipe(buffer.baseAddress!)
        }
        guard pipeResult == 0 else {
            return nil
        }

        var readDescriptor = descriptors[0]
        var writeDescriptor = descriptors[1]
        guard Self.moveAboveStandardDescriptors(&readDescriptor),
              Self.moveAboveStandardDescriptors(&writeDescriptor),
              Self.setCloseOnExec(readDescriptor),
              Self.setCloseOnExec(writeDescriptor)
        else {
            Self.close(&readDescriptor)
            Self.close(&writeDescriptor)
            return nil
        }

        self.readDescriptor = readDescriptor
        self.writeDescriptor = writeDescriptor
    }

    func closeRead() {
        Self.close(&readDescriptor)
    }

    func closeWrite() {
        Self.close(&writeDescriptor)
    }

    func closeAll() {
        closeRead()
        closeWrite()
    }

    deinit {
        closeAll()
    }

    private static func moveAboveStandardDescriptors(_ descriptor: inout Int32) -> Bool {
        guard descriptor <= STDERR_FILENO else {
            return true
        }
        let duplicate = Darwin.fcntl(
            descriptor,
            F_DUPFD_CLOEXEC,
            STDERR_FILENO + 1
        )
        guard duplicate >= 0 else {
            return false
        }
        _ = Darwin.close(descriptor)
        descriptor = duplicate
        return true
    }

    private static func setCloseOnExec(_ descriptor: Int32) -> Bool {
        let flags = Darwin.fcntl(descriptor, F_GETFD)
        guard flags >= 0 else {
            return false
        }
        return Darwin.fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC) == 0
    }

    private static func close(_ descriptor: inout Int32) {
        guard descriptor >= 0 else { return }
        let openDescriptor = descriptor
        descriptor = -1
        _ = Darwin.close(openDescriptor)
    }
}

private struct AgentUsageStreamDrain {
    private let pipe: AgentUsagePipe
    private let byteLimit: Int
    private(set) var data: Data
    private(set) var exceededLimit = false
    private(set) var readFailed = false
    private(set) var isFinished = false

    var descriptor: Int32? {
        pipe.readDescriptor >= 0 ? pipe.readDescriptor : nil
    }

    init(pipe: AgentUsagePipe, byteLimit: Int) {
        self.pipe = pipe
        self.byteLimit = byteLimit
        data = Data()
        data.reserveCapacity(byteLimit)
    }

    mutating func readOnce(chunkByteCount: Int) {
        guard let descriptor else {
            isFinished = true
            return
        }

        var buffer = [UInt8](repeating: 0, count: chunkByteCount)
        let count = buffer.withUnsafeMutableBytes { bytes in
            Darwin.read(descriptor, bytes.baseAddress, bytes.count)
        }
        if count > 0 {
            let receivedByteCount = Int(count)
            let retainedByteCount = min(
                max(byteLimit - data.count, 0),
                receivedByteCount
            )
            if retainedByteCount > 0 {
                data.append(contentsOf: buffer.prefix(retainedByteCount))
            }
            if receivedByteCount > retainedByteCount {
                exceededLimit = true
            }
            return
        }
        if count < 0, errno == EINTR {
            return
        }
        if count < 0 {
            readFailed = true
        }
        stop()
    }

    mutating func stop() {
        guard !isFinished else { return }
        pipe.closeRead()
        isFinished = true
    }
}
