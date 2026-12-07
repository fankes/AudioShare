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

    @Test func `fragmented playback telemetry does not alter continuous PCM`() async throws {
        let (feedbacks, continuation) = AsyncStream<PlaybackFeedback>.makeStream()
        let transport = PCMTransport(onFeedback: { continuation.yield($0) }, onFailure: { _ in })
        defer { transport.close(); continuation.finish() }
        let client = try await Client(port: transport.start())
        defer { client.close() }
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data(self.token.utf8))
        _ = try await client.receive(8)
        try await client.send(Data("READY\n".utf8))
        try await handshake
        var telemetry = Data("ASD1".utf8)
        telemetry.append(Data(repeating: 0, count: 44))
        try await client.send(telemetry.prefix(7))
        try await client.send(telemetry.dropFirst(7))
        var iterator = feedbacks.makeAsyncIterator()
        let feedback = try #require(await iterator.next())
        #expect(feedback.writtenFrames == 0)

        let clock = ContinuousClock()
        let started = clock.now
        for index in 0 ..< 35 {
            transport.enqueue(Data(repeating: UInt8(index), count: 3840))
            try await clock.sleep(until: started + .milliseconds((index + 1) * 20))
        }
        for index in 0 ..< 35 {
            #expect(try await client.receive(3840) == Data(repeating: UInt8(index), count: 3840))
        }
        try await client.send(Data(repeating: 0, count: 48))
        transport.enqueue(Data([1, 2, 3, 4]))
        #expect(try await client.receive(4) == Data([1, 2, 3, 4]))
    }

    @Test func `unwritten audio is bounded across socket and receiver instead of accumulating seconds`() async throws {
        let (failures, continuation) = AsyncStream<String>.makeStream()
        let transport = PCMTransport { continuation.yield($0) }
        defer { transport.close(); continuation.finish() }
        let client = try await Client(port: transport.start())
        defer { client.close() }
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data(self.token.utf8))
        _ = try await client.receive(8)
        try await client.send(Data("READY\n".utf8))
        try await handshake
        for index in 0 ..< 50 {
            transport.enqueue(Data(repeating: UInt8(index), count: 3840))
            #expect(try await client.receive(3840) == Data(repeating: UInt8(index), count: 3840))
        }
        for _ in 0 ..< 13 {
            transport.enqueue(Data(repeating: 100, count: 3840))
        }
        var iterator = failures.makeAsyncIterator()
        #expect(await iterator.next() == "音频发送积压，设备或连接速度不足，请重新连接")
    }

    @Test func `written progress releases credit without dropping or reordering PCM`() async throws {
        let transport = PCMTransport { _ in }
        defer { transport.close() }
        let client = try await Client(port: transport.start())
        defer { client.close() }
        async let handshake: Void = transport.authenticate(token: self.token)
        try await client.send(Data(self.token.utf8))
        _ = try await client.receive(8)
        try await client.send(Data("READY\n".utf8))
        try await handshake
        for index in 0 ..< 50 {
            transport.enqueue(Data(repeating: UInt8(index), count: 3840))
            _ = try await client.receive(3840)
        }
        transport.enqueue(Data(repeating: 50, count: 3840))
        transport.enqueue(Data(repeating: 51, count: 3840))
        var feedback = Data("ASD1".utf8)
        feedback.append(Data(repeating: 0, count: 4))
        var written = UInt64(1920).littleEndian
        withUnsafeBytes(of: &written) { feedback.append(contentsOf: $0) }
        feedback.append(Data(repeating: 0, count: 32))
        try await client.send(feedback)
        #expect(try await client.receive(7680) == Data(repeating: 50, count: 3840) + Data(repeating: 51, count: 3840))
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
