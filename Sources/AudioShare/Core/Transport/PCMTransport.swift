import Foundation
import Network

/// Network state belongs to queue; the capture callback only accesses the locked mailbox.
final class PCMTransport: @unchecked Sendable {
    private struct Mailbox {
        var chunks: [Data] = []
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

    init(onFailure: @escaping @Sendable (String) -> Void) {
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

    func enqueue(_ data: Data) {
        guard !data.isEmpty else { return }
        let result: Int = self.lock.withLock {
            guard !self.mailbox.closed else { return 0 }
            guard data.count % AudioProtocol.bytesPerFrame == 0,
                  self.mailbox.bytes + data.count <= AudioProtocol.maximumPendingBytes
            else {
                self.mailbox.closed = true
                return -1
            }
            self.mailbox.chunks.append(data)
            self.mailbox.bytes += data.count
            guard !self.mailbox.pumping else { return 0 }
            self.mailbox.pumping = true
            return 1
        }
        if result < 0 {
            self.queue.async { self.fail("音频发送积压，设备或连接速度不足，请重新连接") }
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
                    let waiter = self.handshakeWaiter
                    self.handshakeWaiter = nil
                    waiter?.resume()
                    self.monitorDisconnect()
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

    private func monitorDisconnect() {
        self.connection?.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, error in
            guard let self, !self.isClosed else { return }
            self.fail(error.map { "音频连接中断：\($0.localizedDescription)" } ?? "Android 接收端已断开")
        }
    }

    private func pump() {
        guard !self.isClosed, let connection = self.connection else { return }
        let data: Data? = self.lock.withLock {
            guard !self.mailbox.closed, !self.mailbox.chunks.isEmpty else {
                self.mailbox.pumping = false
                return nil
            }
            let data = self.mailbox.chunks.removeFirst()
            self.mailbox.bytes -= data.count
            return data
        }
        guard let data else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, !self.isClosed else { return }
            if let error {
                self.fail("发送音频失败：\(error.localizedDescription)")
            } else {
                self.pump()
            }
        })
    }

    private func fail(_ message: String) {
        guard !self.isClosed, !self.isClosing else { return }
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
