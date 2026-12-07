import Darwin
import Foundation

struct ProcessResult: Sendable, Equatable {
    let stdout: String
    let stderr: String
    let status: Int32
}

struct ProcessExecutionError: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? {
        self.message
    }
}

enum ProcessRunner {
    static func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval = 15,
    ) async throws -> ProcessResult {
        try Task.checkCancellation()
        let process = try RunningProcess(executable: executable, arguments: arguments)
        process.setTimeout(timeout)
        return try await process.wait()
    }
}

final class RunningProcess: Sendable {
    private let bridge: ProcessBridge

    init(executable: URL, arguments: [String], acceptsInput: Bool = false) throws {
        self.bridge = ProcessBridge(executable: executable, arguments: arguments, acceptsInput: acceptsInput)
        try self.bridge.start()
    }

    func wait() async throws -> ProcessResult {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.bridge.addWaiter(continuation)
            }
        } onCancel: {
            self.bridge.requestStop(reason: .cancelled)
        }
    }

    func stop() async {
        self.bridge.requestStop(reason: nil)
        _ = try? await self.wait()
    }

    func writeInput(_ data: Data) throws {
        try self.bridge.writeInput(data)
    }

    func outputSnapshot() -> String {
        self.bridge.snapshot(stderr: false)
    }

    func stderrSnapshot() -> String {
        self.bridge.snapshot(stderr: true)
    }

    fileprivate func setTimeout(_ timeout: TimeInterval) {
        self.bridge.setTimeout(timeout)
    }
}

/// The lock owns results, buffers and waiters; the serial queue exclusively drains the pipe descriptors.
private final class ProcessBridge: @unchecked Sendable {
    enum StopReason {
        case cancelled
        case timedOut
    }

    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let inputPipe: Pipe?
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "AudioShare.ProcessOutput")
    private var stdout = Data()
    private var stderr = Data()
    private var stdoutSource: DispatchSourceRead?
    private var stderrSource: DispatchSourceRead?
    private var completion: Result<ProcessResult, any Error>?
    private var waiters: [CheckedContinuation<ProcessResult, any Error>] = []
    private var stopReason: StopReason?
    private var stopping = false
    private var timeoutWork: DispatchWorkItem?

    init(executable: URL, arguments: [String], acceptsInput: Bool) {
        self.inputPipe = acceptsInput ? Pipe() : nil
        self.process.executableURL = executable
        self.process.arguments = arguments
        self.process.standardInput = self.inputPipe?.fileHandleForReading ?? FileHandle.nullDevice
        self.process.standardOutput = self.stdoutPipe
        self.process.standardError = self.stderrPipe
    }

    func start() throws {
        self.process.terminationHandler = { [self] _ in
            self.queue.async { self.finish() }
        }
        do {
            // Reader setup and exit handling are serialized even when the process exits immediately.
            try self.queue.sync {
                if let descriptor = self.inputPipe?.fileHandleForWriting.fileDescriptor {
                    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                    _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
                }
                try self.process.run()
                self.stdoutSource = self.makeReader(self.stdoutPipe.fileHandleForReading.fileDescriptor, stderr: false)
                self.stderrSource = self.makeReader(self.stderrPipe.fileHandleForReading.fileDescriptor, stderr: true)
            }
        } catch {
            self.process.terminationHandler = nil
            throw ProcessExecutionError(message: "无法启动进程：\(error.localizedDescription)")
        }
    }

    private func makeReader(_ descriptor: Int32, stderr: Bool) -> DispatchSourceRead {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: self.queue)
        source.setEventHandler { [self] in self.drain(descriptor, stderr: stderr) }
        source.activate()
        return source
    }

    private func drain(_ descriptor: Int32, stderr: Bool) {
        var bytes = [UInt8](repeating: 0, count: 16384)
        for _ in 0 ..< 64 {
            let count = Darwin.read(descriptor, &bytes, bytes.count)
            if count > 0 {
                self.lock.withLock {
                    if stderr {
                        self.stderr.append(contentsOf: bytes.prefix(count))
                        if self.stderr.count > 16384 {
                            self.stderr.removeFirst(self.stderr.count - 16384)
                        }
                    } else {
                        self.stdout.append(contentsOf: bytes.prefix(count))
                        if self.stdout.count > 1_048_576 {
                            self.stdout.removeFirst(self.stdout.count - 1_048_576)
                        }
                    }
                }
            } else if count < 0, errno == EINTR {
                continue
            } else {
                if count == 0 {
                    if stderr {
                        self.stderrSource?.cancel()
                    } else {
                        self.stdoutSource?.cancel()
                    }
                }
                return
            }
        }
    }

    func writeInput(_ data: Data) throws {
        try self.queue.sync {
            guard let inputPipe = self.inputPipe, self.process.isRunning, data.count <= 128 else {
                throw ProcessExecutionError(message: "播放器控制通道不可用")
            }
            let count = data.withUnsafeBytes {
                Darwin.write(inputPipe.fileHandleForWriting.fileDescriptor, $0.baseAddress, $0.count)
            }
            guard count == data.count else {
                throw ProcessExecutionError(message: "播放器控制通道繁忙")
            }
        }
    }

    func snapshot(stderr: Bool) -> String {
        // A bounded pipe tail may begin inside a UTF-8 sequence; retain all readable diagnostics.
        // swiftlint:disable:next optional_data_string_conversion
        self.lock.withLock { String(decoding: stderr ? self.stderr : self.stdout, as: UTF8.self) }
    }

    func addWaiter(_ waiter: CheckedContinuation<ProcessResult, any Error>) {
        let result: Result<ProcessResult, any Error>? = self.lock.withLock {
            if let completion = self.completion {
                return completion
            }
            self.waiters.append(waiter)
            return nil
        }
        if let result {
            waiter.resume(with: result)
        }
    }

    func setTimeout(_ timeout: TimeInterval) {
        guard timeout.isFinite, timeout > 0 else {
            self.requestStop(reason: .timedOut)
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.requestStop(reason: .timedOut) }
        self.lock.withLock {
            guard self.completion == nil else { return }
            self.timeoutWork = work
            self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
        }
    }

    func requestStop(reason: StopReason?) {
        self.lock.withLock {
            guard self.completion == nil, self.process.isRunning else { return }
            if self.stopReason == nil {
                self.stopReason = reason
            }
            guard !self.stopping else { return }
            self.stopping = true
            self.process.terminate()
            self.queue.asyncAfter(deadline: .now() + 0.5) { [self] in
                self.lock.withLock {
                    guard self.completion == nil, self.process.isRunning else { return }
                    _ = Darwin.kill(self.process.processIdentifier, SIGKILL)
                }
            }
        }
    }

    private func finish() {
        self.drain(self.stdoutPipe.fileHandleForReading.fileDescriptor, stderr: false)
        self.drain(self.stderrPipe.fileHandleForReading.fileDescriptor, stderr: true)
        self.stdoutSource?.cancel()
        self.stderrSource?.cancel()
        self.stdoutSource = nil
        self.stderrSource = nil
        try? self.inputPipe?.fileHandleForWriting.close()
        try? self.inputPipe?.fileHandleForReading.close()
        try? self.stdoutPipe.fileHandleForReading.close()
        try? self.stderrPipe.fileHandleForReading.close()
        self.process.terminationHandler = nil

        let (result, waiters) = self.lock.withLock {
            self.timeoutWork?.cancel()
            self.timeoutWork = nil
            let output = ProcessResult(
                // Bounded tails may split UTF-8; decoding is intentionally lossy for diagnostics.
                // swiftlint:disable:next optional_data_string_conversion
                stdout: String(decoding: self.stdout, as: UTF8.self),
                // swiftlint:disable:next optional_data_string_conversion
                stderr: String(decoding: self.stderr, as: UTF8.self),
                status: self.process.terminationStatus,
            )
            let result: Result<ProcessResult, any Error> = switch self.stopReason {
            case .cancelled:
                .failure(CancellationError())
            case .timedOut:
                .failure(ProcessExecutionError(message: "进程执行超时。\(output.stderr)"))
            case nil where output.status != 0:
                .failure(ProcessExecutionError(message: "进程退出（状态 \(output.status)）：\(output.stderr)"))
            case nil:
                .success(output)
            }
            self.completion = result
            let waiters = self.waiters
            self.waiters.removeAll()
            return (result, waiters)
        }
        for waiter in waiters {
            waiter.resume(with: result)
        }
    }
}
