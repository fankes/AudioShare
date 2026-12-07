import CoreMedia
import Foundation
import OSLog
@preconcurrency import ScreenCaptureKit

@MainActor
final class SystemAudioCapture: NSObject, SCStreamDelegate {
    private var stream: SCStream?
    private var output: AudioOutput?
    private let onFailure: @Sendable (String) -> Void

    init(onFailure: @escaping @Sendable (String) -> Void) {
        self.onFailure = onFailure
    }

    func prepare() async throws -> SCContentFilter {
        do {
            let content: SCShareableContent = try await withDeadline(
                seconds: 60, message: "等待系统音频录制授权超时，请重试",
            ) { complete in
                SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, error in
                    if let error {
                        complete(.failure(error))
                    } else if let content {
                        complete(.success(content))
                    } else {
                        complete(.failure(SharingError("无法取得系统音频采集源")))
                    }
                }
            }
            try Task.checkCancellation()
            guard let display = content.displays.first else {
                throw SharingError("没有可用的显示器，无法采集系统音频")
            }
            return SCContentFilter(display: display, excludingWindows: [])
        } catch {
            throw Self.captureError(error)
        }
    }

    func start(filter: SCContentFilter, transport: PCMTransport) async throws {
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.captureMicrophone = false
        configuration.excludesCurrentProcessAudio = false
        configuration.sampleRate = Int(AudioProtocol.sampleRate)
        configuration.channelCount = Int(AudioProtocol.channels)
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let output = AudioOutput(transport: transport, onFailure: self.onFailure)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
        self.output = output
        self.stream = stream
        do {
            let _: Bool = try await withDeadline(seconds: 15, message: "启动系统音频采集超时") { [self] complete in
                stream.startCapture { error in
                    if let error {
                        complete(.failure(error))
                    } else {
                        complete(.success(true))
                        Task { @MainActor [weak self] in
                            if self?.stream !== stream {
                                try? await stream.stopCapture()
                            }
                        }
                    }
                }
            }
            try Task.checkCancellation()
        } catch {
            await self.stop()
            throw Self.captureError(error)
        }
    }

    func stop() async {
        self.output?.disable()
        let stream = self.stream
        self.stream = nil
        self.output = nil
        if let stream {
            let cleanup = Task { @MainActor in
                let _: Bool? = try? await withDeadline(seconds: 3, message: "停止音频采集超时") { complete in
                    stream.stopCapture { error in
                        if let error {
                            complete(.failure(error))
                        } else {
                            complete(.success(true))
                        }
                    }
                }
            }
            await cleanup.value
        }
    }

    nonisolated func stream(_: SCStream, didStopWithError error: any Error) {
        self.onFailure(Self.captureError(error).localizedDescription)
    }

    private nonisolated static func captureError(_ error: any Error) -> any Error {
        let nsError = error as NSError
        let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Latency")
        let isScreenCaptureError = nsError.domain == SCStreamErrorDomain ? 1 : 0
        logger.error("captureFailureCode=\(nsError.code) screenCaptureError=\(isScreenCaptureError)")
        if nsError.domain == SCStreamErrorDomain, nsError.code == -3801 {
            return SharingError("请在系统设置的“屏幕与系统音频录制”中允许 AudioShare，随后重试")
        }
        if error is CancellationError || error is SharingError {
            return error
        }
        return SharingError("系统音频采集失败：\(error.localizedDescription)")
    }
}

/// Converter access is confined to the serial sample queue; enabled is protected by lock.
private final class AudioOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.fankes.AudioShare.capture")
    private let converter = PCMConverter()
    private let transport: PCMTransport
    private let onFailure: @Sendable (String) -> Void
    private let lock = NSLock()
    private var enabled = true

    init(transport: PCMTransport, onFailure: @escaping @Sendable (String) -> Void) {
        self.transport = transport
        self.onFailure = onFailure
    }

    func disable() {
        self.lock.withLock { self.enabled = false }
    }

    func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, self.lock.withLock({ self.enabled }) else { return }
        do {
            let pcm = try self.converter.convert(sampleBuffer)
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            let age = CMTimeGetSeconds(CMTimeSubtract(now, timestamp)) * 1000
            self.transport.enqueue(pcm, captureAgeMilliseconds: age.isFinite && age >= 0 ? age : nil)
        } catch {
            self.disable()
            let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Latency")
            logger.error("conversionFailureCode=\((error as NSError).code)")
            self.onFailure(error.localizedDescription)
        }
    }
}
