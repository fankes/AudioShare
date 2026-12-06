@testable import AudioShare
import Foundation
import Network
import Testing

struct TransportTests {
    private let token = "0123456789abcdef0123456789abcdef"

    @Test func `fragmented handshake then ordered PCM`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        let port = try await transport.start()
        let client = try await Client(port: port)
        defer { client.close() }
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data(self.token.prefix(10).utf8))
        try await client.send(Data(self.token.dropFirst(10).utf8))
        #expect(try await client.receive(8) == Data([0x80, 0xBB, 0, 0, 2, 0, 16, 0]))
        try await client.send(Data("REA".utf8))
        try await client.send(Data("DY\n".utf8))
        try await handshake
        transport.enqueue(Data([1, 2, 3, 4]))
        transport.enqueue(Data([5, 6, 7, 8]))
        #expect(try await client.receive(8) == Data([1, 2, 3, 4, 5, 6, 7, 8]))
    }

    @Test func `wrong token fails handshake`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        let port = try await transport.start()
        let client = try await Client(port: port)
        defer { client.close() }
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data(repeating: 120, count: 32))
        do {
            try await handshake
            Issue.record("错误 token 被接受")
        } catch {
            #expect(error.localizedDescription.contains("身份校验"))
        }
    }

    @Test func `early EOF does not hang handshake`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        let port = try await transport.start()
        let client = try await Client(port: port)
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data([1]))
        client.close()
        do {
            try await handshake
            Issue.record("提前断开没有失败")
        } catch {
            #expect(error.localizedDescription.contains("断开") || error.localizedDescription.contains("响应"))
        }
    }

    @Test func `oversized audio fails instead of accumulating`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        _ = try await transport.start()
        async let handshake: Void = transport.authenticate(token: self.token)
        transport.enqueue(Data(repeating: 0, count: 48004))
        do {
            try await handshake
            Issue.record("超过上限仍被接受")
        } catch {
            #expect(error.localizedDescription.contains("积压"))
        }
    }

    @Test func `cancellation closes pending handshake`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        _ = try await transport.start()
        let task = Task { try await transport.authenticate(token: self.token) }
        task.cancel()
        do {
            try await task.value
            Issue.record("取消仍成功")
        } catch is CancellationError {
            // Cancellation must finish without waiting for the connection deadline.
        } catch {
            Issue.record("意外错误：\(error)")
        }
    }
}

private final class Client: Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "AudioShare.transport.test")

    init(port: UInt16) async throws {
        self.connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            self.connection.stateUpdateHandler = { state in
                if case .ready = state {
                    continuation.resume()
                }
                if case let .failed(error) = state {
                    continuation.resume(throwing: error)
                }
            }
            self.connection.start(queue: self.queue)
        }
        self.connection.stateUpdateHandler = nil
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            self.connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func receive(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            self.connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: SharingError("测试连接响应不完整"))
                }
            }
        }
    }

    func close() {
        self.connection.cancel()
    }
}
