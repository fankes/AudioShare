import Foundation
import OSLog

extension AppState {
    func restorePlaybackBuffer() {
        self.playbackBufferMilliseconds = PlaybackBuffer.defaultMilliseconds
        self.applyPlaybackBuffer()
    }

    func applyPlaybackBuffer() {
        self.bufferUpdateTask?.cancel()
        guard self.isStreaming, !self.isStopping, let session = self.session else { return }
        let requested = self.requestedPlaybackBufferMilliseconds
        self.bufferUpdateTask = Task { [weak self] in
            do {
                let frames = try await session.updatePlaybackBuffer(milliseconds: requested)
                guard let self, !Task.isCancelled, self.session?.id == session.id, !self.isStopping else { return }
                if let frames {
                    Self.logger.info("播放缓冲已应用 requestedMs=\(requested ?? 0) actualFrames=\(frames)")
                } else {
                    Self.logger.info("当前 Android 版本的播放缓冲将在下次共享时生效")
                }
            } catch {
                guard let self, !Task.isCancelled, self.session?.id == session.id, !self.isStopping else { return }
                Self.logger.error("调整播放缓冲失败：\(error.localizedDescription, privacy: .private)")
            }
        }
    }
}
