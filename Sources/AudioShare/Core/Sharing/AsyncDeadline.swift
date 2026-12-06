import Foundation

/// A framework callback may arrive after cancellation or timeout; only the first result wins.
private final class DeadlineResult<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?
    private var result: Result<Value, any Error>?

    func install(_ continuation: CheckedContinuation<Value, any Error>) {
        let result: Result<Value, any Error>? = self.lock.withLock {
            if let result = self.result {
                return result
            }
            self.continuation = continuation
            return nil as Result<Value, any Error>?
        }
        if let result {
            continuation.resume(with: result)
        }
    }

    func finish(_ result: Result<Value, any Error>) {
        let continuation = self.lock.withLock {
            guard self.result == nil else { return nil as CheckedContinuation<Value, any Error>? }
            self.result = result
            let continuation = self.continuation
            self.continuation = nil
            return continuation
        }
        continuation?.resume(with: result)
    }
}

func withDeadline<Value: Sendable>(
    seconds: TimeInterval, message: String,
    operation: @escaping @Sendable (@escaping @Sendable (Result<Value, any Error>) -> Void) -> Void,
) async throws -> Value {
    let result = DeadlineResult<Value>()
    return try await withTaskCancellationHandler {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            result.install(continuation)
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                result.finish(.failure(SharingError(message)))
            }
            operation { result.finish($0) }
        }
    } onCancel: {
        result.finish(.failure(CancellationError()))
    }
}
