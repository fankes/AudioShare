import Foundation

struct PlaybackFeedback: Sendable {
    static let byteCount = 48
    let bufferFrames: UInt32
    let writtenFrames: UInt64
    let queuedFrames: UInt64
    let underruns: UInt32
    let performanceMode: UInt32
    let outputPendingMilliseconds: Int32
    let routeType: UInt32
    let writePeakMicroseconds: UInt64

    init?(data: Data) {
        guard data.count == Self.byteCount, data.prefix(4) == Data("ASD1".utf8) else { return nil }
        self.bufferFrames = Self.integer(data, at: 4)
        self.writtenFrames = Self.integer(data, at: 8)
        self.queuedFrames = Self.integer(data, at: 16)
        self.underruns = Self.integer(data, at: 24)
        self.performanceMode = Self.integer(data, at: 28)
        self.outputPendingMilliseconds = Self.integer(data, at: 32)
        self.routeType = Self.integer(data, at: 36)
        self.writePeakMicroseconds = Self.integer(data, at: 40)
    }

    private static func integer<Value: FixedWidthInteger>(_ data: Data, at offset: Int) -> Value {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Value.self).littleEndian }
    }
}

struct LatencyDiagnostics {
    private var packets = 0
    private var captureAgeMilliseconds = -1.0
    private var queuePeakMilliseconds = 0.0
    private var sendPeakMilliseconds = 0.0
    private var writePeakMicroseconds: UInt64 = 0
    private var previousUnderruns: UInt32?
    private var unwrittenPeakFrames: UInt64 = 0

    mutating func record(queueMilliseconds: Double, captureAgeMilliseconds: Double?) {
        self.packets += 1
        self.queuePeakMilliseconds = max(self.queuePeakMilliseconds, queueMilliseconds)
        self.captureAgeMilliseconds = captureAgeMilliseconds ?? -1
    }

    mutating func recordSend(milliseconds: Double) {
        self.sendPeakMilliseconds = max(self.sendPeakMilliseconds, milliseconds)
    }

    mutating func record(feedback: PlaybackFeedback, unwrittenFrames: UInt64 = 0) {
        self.unwrittenPeakFrames = max(self.unwrittenPeakFrames, unwrittenFrames)
        self.writePeakMicroseconds = max(self.writePeakMicroseconds, feedback.writePeakMicroseconds)
    }

    mutating func report(feedback: PlaybackFeedback) -> String {
        let knownUnderruns = feedback.underruns != UInt32.max
        let underrunDelta = knownUnderruns
            ? Int64(feedback.underruns &- (self.previousUnderruns ?? feedback.underruns)) : -1
        let message = "captureAgeMs=\(self.captureAgeMilliseconds) packets=\(self.packets) "
            + "senderQueuePeakMs=\(self.queuePeakMilliseconds) sendCompletionPeakMs=\(self.sendPeakMilliseconds) "
            + "trackQueueMs=\(Double(feedback.queuedFrames) / 48) bufferFrames=\(feedback.bufferFrames) "
            + "outputPendingMs=\(feedback.outputPendingMilliseconds) "
            + "performanceMode=\(feedback.performanceMode == UInt32.max ? -1 : Int64(feedback.performanceMode)) "
            + "underruns=\(knownUnderruns ? Int64(feedback.underruns) : -1) underrunDelta=\(underrunDelta) "
            + "routeType=\(feedback.routeType) writePeakMs=\(Double(self.writePeakMicroseconds) / 1000) "
            + "writtenFrames=\(feedback.writtenFrames) unwrittenPeakMs=\(Double(self.unwrittenPeakFrames) / 48)"
        self.previousUnderruns = knownUnderruns ? feedback.underruns : nil
        self.packets = 0
        self.queuePeakMilliseconds = 0
        self.sendPeakMilliseconds = 0
        self.writePeakMicroseconds = 0
        self.unwrittenPeakFrames = 0
        return message
    }
}
