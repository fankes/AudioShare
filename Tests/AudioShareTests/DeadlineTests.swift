@testable import AudioShare
import Foundation
import Testing

struct DeadlineTests {
    @Test func `asynchronous callback returns value`() async throws {
        let value: Int = try await withDeadline(seconds: 1, message: "等待超时") { completion in
            DispatchQueue.global().async { completion(.success(42)) }
        }
        #expect(value == 42)
    }

    @Test func `asynchronous callback propagates error`() async {
        do {
            let _: Int = try await withDeadline(seconds: 1, message: "等待超时") { completion in
                DispatchQueue.global().async { completion(.failure(SharingError("回调失败"))) }
            }
            Issue.record("回调错误应传播给调用方")
        } catch {
            #expect(error.localizedDescription == "回调失败")
        }
    }

    @Test func `missing callback times out`() async {
        let start = ContinuousClock.now
        do {
            let _: Int = try await withDeadline(seconds: 0.02, message: "没有收到回调") { _ in }
            Issue.record("没有回调时应超时")
        } catch {
            #expect(error.localizedDescription == "没有收到回调")
        }
        #expect(start.duration(to: .now) < .seconds(1))
    }

    @Test func `cancellation before installation does not start operation`() async {
        let probe = DeadlineCallbackProbe()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await withDeadline(seconds: 1, message: "等待超时") { probe.install($0) }
        }
        do {
            _ = try await task.value
            Issue.record("已取消的任务应抛出 CancellationError")
        } catch is CancellationError {
        } catch {
            Issue.record("取消错误类型不正确：\(error)")
        }
        #expect(!probe.isInstalled)
    }

    @Test func `cancellation after installation finishes without callback`() async {
        let probe = DeadlineCallbackProbe()
        let (installed, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await withDeadline(seconds: 10, message: "等待超时") { completion in
                probe.install(completion)
                signal.yield(())
                signal.finish()
            }
        }
        for await _ in installed {
            break
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("等待回调的任务取消后应立即结束")
        } catch is CancellationError {
        } catch {
            Issue.record("取消错误类型不正确：\(error)")
        }
        probe.complete(.success(99))
        probe.complete(.failure(SharingError("迟到错误")))
    }

    @Test func `duplicate callback keeps first result`() async throws {
        let probe = DeadlineCallbackProbe()
        let value: Int = try await withDeadline(seconds: 1, message: "等待超时") { completion in
            probe.install(completion)
            completion(.success(17))
            completion(.success(99))
            completion(.failure(SharingError("重复错误")))
        }
        #expect(value == 17)
        probe.complete(.success(100))
    }

    @Test func `callback after timeout does not resume again`() async {
        let probe = DeadlineCallbackProbe()
        do {
            let _: Int = try await withDeadline(seconds: 0.01, message: "已经超时") { probe.install($0) }
            Issue.record("等待回调应超时")
        } catch {
            #expect(error.localizedDescription == "已经超时")
        }
        probe.complete(.success(12))
        probe.complete(.failure(SharingError("迟到错误")))
    }
}

/// Tests retain the callback so cancellation and late delivery can be exercised independently.
private final class DeadlineCallbackProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (@Sendable (Result<Int, any Error>) -> Void)?

    var isInstalled: Bool {
        self.lock.withLock { self.callback != nil }
    }

    func install(_ callback: @escaping @Sendable (Result<Int, any Error>) -> Void) {
        self.lock.withLock { self.callback = callback }
    }

    func complete(_ result: Result<Int, any Error>) {
        let callback = self.lock.withLock { self.callback }
        callback?(result)
    }
}
