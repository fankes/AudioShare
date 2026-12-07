import Foundation
import Network
import OSLog

/// Network state belongs to queue; the capture callback only accesses the locked mailbox.
final class PCMTransport: @unchecked Sendable {
    private struct Chunk {
        let data: Data
        let enqueuedAt: TimeInterval
        let captureAgeMilliseconds: Double?
    }

    private struct Mailbox {
        var chunks: [Chunk] = []
        var bytes = 0
        var pumping = false
        var closed = false
    }

    private let queue = DispatchQueue(label: "io.github.fankes.AudioShare.transport")
    private let lock = NSLock()
    private var mailbox = Mailbox()
    private var listener: NWListener?
    private var connection: NWConnection?
    private var startWaiter: CheckedContinuation<UInt16, any Error>?
    private var handshakeWaiter: CheckedContinuation<Void, any Error>?
    private var expectedToken: Data?
    private var handshakeStarted = false
    private var isClosed = false
    private var isClosing = false
    private var terminalError: (any Error)?
    private let onFailure: @Sendable (String) -> Void
    private let onFeedback: @Sendable (PlaybackFeedback) -> Void
    private var diagnostics = LatencyDiagnostics()
    private var lastDiagnosticTime = 0.0
    private var diagnosticBytes = Data()
    private var diagnosticsEnabled = true
    private var submittedFrames: UInt64 = 0
    private var writtenFrames: UInt64 = 0
    private var lastFeedbackTime: TimeInterval?
    private var sending = false
    private var ready = false
    private static let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Latency")

    init(
        onFeedback: @escaping @Sendable (PlaybackFeedback) -> Void = { _ in },
        onFailure: @escaping @Sendable (String) -> Void,
    ) {
        self.onFeedback = onFeedback
        self.onFailure = onFailure
    }

    func start() async throws -> UInt16 {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.queue.async {
                    guard !self.isClosed else {
                        continuation.resume(throwing: self.terminalError ?? CancellationError())
                        return
                    }
                    self.startWaiter = continuation
                    do {
                        let parameters = NWParameters.tcp
                        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
                        let listener = try NWListener(using: parameters)
                        self.listener = listener
                        listener.stateUpdateHandler = { [weak self, weak listener] state in
                            guard let self else { return }
                            switch state {
                            case .ready:
                                if let port = listener?.port, let waiter = self.startWaiter {
                                    self.startWaiter = nil
                                    waiter.resume(returning: port.rawValue)
                                }
                            case let .failed(error): self.fail("音频监听失败：\(error.localizedDescription)")
                            default: break
                            }
                        }
                        listener.newConnectionHandler = { [weak self] connection in
                            self?.accept(connection)
                        }
                        listener.start(queue: self.queue)
                        self.queue.asyncAfter(deadline: .now() + 10) { [weak self] in
                            guard let self, self.startWaiter != nil else { return }
                            self.fail("创建音频监听超时")
                        }
                    } catch {
                        self.fail("无法创建音频监听：\(error.localizedDescription)")
                    }
                }
            }
        } onCancel: {
            self.close()
        }
    }

    func authenticate(token: String) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                self.queue.async {
                    guard !self.isClosed else {
                        continuation.resume(throwing: self.terminalError ?? CancellationError())
                        return
                    }
                    self.handshakeWaiter = continuation
                    self.expectedToken = Data(token.utf8)
                    self.beginHandshakeIfReady()
                    self.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                        guard let self, self.handshakeWaiter != nil else { return }
                        self.fail("Android 接收端连接超时，请检查 ADB 连接")
                    }
                }
            }
        } onCancel: {
            self.close()
        }
    }

    func enqueue(_ data: Data, captureAgeMilliseconds: Double? = nil) {
        guard !data.isEmpty else { return }
        let result: Int = self.lock.withLock {
            guard !self.mailbox.closed else { return 0 }
            guard data.count % AudioProtocol.bytesPerFrame == 0,
                  self.mailbox.bytes + data.count <= AudioProtocol.maximumPendingBytes
            else {
                self.mailbox.closed = true
                return -1
            }
            self.mailbox.chunks.append(Chunk(
                data: data, enqueuedAt: ProcessInfo.processInfo.systemUptime,
                captureAgeMilliseconds: captureAgeMilliseconds,
            ))
            self.mailbox.bytes += data.count
            guard !self.mailbox.pumping else { return 0 }
            self.mailbox.pumping = true
            return 1
        }
        if result < 0 {
            self.queue.async {
                self.fail("音频发送积压，设备或连接速度不足，请重新连接", reason: 1, incomingBytes: data.count)
            }
        } else if result > 0 {
            self.queue.async { self.pump() }
        }
    }

    func close() {
        self.lock.withLock {
            self.mailbox.closed = true
            self.mailbox.chunks.removeAll()
            self.mailbox.bytes = 0
        }
        self.queue.async {
            guard !self.isClosed, !self.isClosing else { return }
            self.isClosing = true
            if let connection = self.connection, self.handshakeStarted {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                self.queue.asyncAfter(deadline: .now() + 0.2) { self.finish(error: CancellationError()) }
            } else {
                self.finish(error: CancellationError())
            }
        }
    }

    private func accept(_ connection: NWConnection) {
        guard !self.isClosed, self.connection == nil else {
            connection.cancel()
            return
        }
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.beginHandshakeIfReady()
            case let .failed(error): self.fail("音频连接中断：\(error.localizedDescription)")
            default: break
            }
        }
        connection.start(queue: self.queue)
    }

    private func beginHandshakeIfReady() {
        guard !self.isClosed, !self.handshakeStarted, self.handshakeWaiter != nil,
              let token = self.expectedToken, let connection = self.connection,
              case .ready = connection.state
        else { return }
        self.handshakeStarted = true
        self.receiveExactly(token.count) { [weak self] data in
            guard let self else { return }
            guard data == token else {
                self.fail("Android 接收端身份校验失败")
                return
            }
            connection.send(content: AudioProtocol.header, completion: .contentProcessed { [weak self] error in
                guard let self, !self.isClosed else { return }
                if let error {
                    self.fail("发送音频格式失败：\(error.localizedDescription)")
                    return
                }
                self.receiveExactly(AudioProtocol.ready.count) { [weak self] reply in
                    guard let self else { return }
                    guard reply == AudioProtocol.ready else {
                        self.fail("Android 接收端未能初始化播放器")
                        return
                    }
                    self.ready = true
                    let waiter = self.handshakeWaiter
                    self.handshakeWaiter = nil
                    waiter?.resume()
                    self.monitorDisconnect()
                    self.pump()
                }
            })
        }
    }

    private func receiveExactly(_ count: Int, completion: @escaping @Sendable (Data) -> Void) {
        guard let connection = self.connection, !self.isClosed else { return }
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, done, error in
            guard let self, !self.isClosed else { return }
            if let error {
                self.fail("读取接收端响应失败：\(error.localizedDescription)")
            } else if let data, data.count == count {
                completion(data)
            } else if done {
                self.fail("Android 接收端提前断开连接")
            } else {
                self.fail("Android 接收端响应不完整")
            }
        }
    }
}

private extension PCMTransport {
    func monitorDisconnect() {
        let remaining = self.diagnosticsEnabled ? PlaybackFeedback.byteCount - self.diagnosticBytes.count
            : PlaybackFeedback.byteCount
        self.connection?
            .receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self] data, _, done, error in
                guard let self, !self.isClosed else { return }
                if let error {
                    self.fail("音频连接中断：\(error.localizedDescription)", reason: 3)
                } else if done {
                    self.fail("Android 接收端已断开", reason: 4)
                } else {
                    if let data, self.diagnosticsEnabled {
                        self.diagnosticBytes.append(data)
                        if self.diagnosticBytes.count == PlaybackFeedback.byteCount {
                            if let feedback = PlaybackFeedback(data: self.diagnosticBytes) {
                                guard feedback.writtenFrames >= self.writtenFrames,
                                      feedback.writtenFrames <= self.submittedFrames
                                else {
                                    let progress = "invalidProgressFrames=\(feedback.writtenFrames) "
                                        + "previousFrames=\(self.writtenFrames)"
                                    Self.logger.error("\(progress, privacy: .public)")
                                    self.fail("播放进度异常，请重新连接", reason: 2)
                                    return
                                }
                                self.writtenFrames = feedback.writtenFrames
                                self.lastFeedbackTime = ProcessInfo.processInfo.systemUptime
                                self.onFeedback(feedback)
                                self.diagnostics.record(
                                    feedback: feedback,
                                    unwrittenFrames: self.submittedFrames - self.writtenFrames,
                                )
                                self.pump()
                                let now = ProcessInfo.processInfo.systemUptime
                                if now - self.lastDiagnosticTime >= 5 {
                                    self.lastDiagnosticTime = now
                                    let message = self.diagnostics.report(feedback: feedback)
                                    Self.logger.info("\(message, privacy: .public)")
                                }
                            } else {
                                self.diagnosticsEnabled = false
                                Self.logger.error("播放诊断格式异常，停止解析诊断，音频继续")
                            }
                            self.diagnosticBytes.removeAll(keepingCapacity: true)
                        }
                    }
                    self.monitorDisconnect()
                }
            }
    }

    private func pump() {
        guard self.ready, !self.isClosed, !self.sending, let connection = self.connection else { return }
        let available = AudioProtocol.maximumUnwrittenFrames - (self.submittedFrames - self.writtenFrames)
        let chunk: Chunk? = self.lock.withLock {
            self.mailbox.pumping = false
            guard !self.mailbox.closed, let first = self.mailbox.chunks.first,
                  UInt64(first.data.count / AudioProtocol.bytesPerFrame) <= available else { return nil }
            let chunk = self.mailbox.chunks.removeFirst()
            self.mailbox.bytes -= chunk.data.count
            return chunk
        }
        guard let chunk else { return }
        self.sending = true
        self.submittedFrames += UInt64(chunk.data.count / AudioProtocol.bytesPerFrame)
        let sentAt = ProcessInfo.processInfo.systemUptime
        self.diagnostics.record(
            queueMilliseconds: (sentAt - chunk.enqueuedAt) * 1000,
            captureAgeMilliseconds: chunk.captureAgeMilliseconds,
        )
        connection.send(content: chunk.data, completion: .contentProcessed { [weak self] error in
            guard let self, !self.isClosed else { return }
            self.sending = false
            self.diagnostics.recordSend(milliseconds: (ProcessInfo.processInfo.systemUptime - sentAt) * 1000)
            if let error {
                self.fail("发送音频失败：\(error.localizedDescription)")
            } else {
                self.pump()
            }
        })
    }

    private func fail(_ message: String, reason: Int = 0, incomingBytes: Int = 0) {
        guard !self.isClosed, !self.isClosing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let (pendingBytes, oldestAge, captureAge) = self.lock.withLock {
            (
                self.mailbox.bytes,
                self.mailbox.chunks.first.map { (now - $0.enqueuedAt) * 1000 } ?? -1,
                self.mailbox.chunks.last?.captureAgeMilliseconds ?? -1,
            )
        }
        let feedbackAge = self.lastFeedbackTime.map { (now - $0) * 1000 } ?? -1
        let snapshot = "transportFailure=\(reason) incomingBytes=\(incomingBytes) pendingBytes=\(pendingBytes) "
            + "submittedFrames=\(self.submittedFrames) writtenFrames=\(self.writtenFrames) "
            + "feedbackAgeMs=\(feedbackAge) sending=\(self.sending ? 1 : 0) "
            + "oldestPendingMs=\(oldestAge) pendingCaptureAgeMs=\(captureAge)"
        Self.logger.error("\(snapshot, privacy: .public)")
        self.finish(error: SharingError(message))
        self.onFailure(message)
    }

    private func finish(error: any Error) {
        guard !self.isClosed else { return }
        self.isClosed = true
        self.terminalError = error
        self.lock.withLock {
            self.mailbox.closed = true
            self.mailbox.chunks.removeAll()
            self.mailbox.bytes = 0
        }
        self.connection?.cancel()
        self.listener?.cancel()
        self.connection = nil
        self.listener = nil
        let start = self.startWaiter
        let handshake = self.handshakeWaiter
        self.startWaiter = nil
        self.handshakeWaiter = nil
        start?.resume(throwing: error)
        handshake?.resume(throwing: error)
    }
}
