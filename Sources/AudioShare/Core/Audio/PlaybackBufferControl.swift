import Foundation

@MainActor
enum PlaybackBufferControl {
    static func apply(to receiver: RunningProcess, sequence: Int32, milliseconds: Int?) async throws -> Int? {
        try Task.checkCancellation()
        let value = milliseconds.map(PlaybackBuffer.normalized) ?? 0
        try receiver.writeInput(Data("BUFFER \(sequence) \(value)\n".utf8))
        let prefix = "AUDIOSHARE_BUFFER:\(sequence):"
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let lines = receiver.outputSnapshot().split(separator: "\n", omittingEmptySubsequences: false).dropLast()
            if let line = lines.last(where: { $0.hasPrefix(prefix) }) {
                let fields = line.dropFirst(prefix.count).split(separator: ":")
                guard fields.count == 2, let frames = Int(fields[1]), frames > 0 else {
                    throw SharingError("播放缓冲反馈异常")
                }
                switch fields[0] {
                case "ok": return frames
                case "unsupported": return nil
                default: throw SharingError("播放缓冲调整失败")
                }
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw SharingError("播放缓冲调整响应超时")
    }
}
