@testable import AudioShare
import Foundation
import Testing

struct LatencyDiagnosticsTests {
    @Test func `feedback decodes receiver wire values and rejects malformed data`() throws {
        let data = self.feedback(underruns: 3, writePeak: 15000)
        let feedback = try #require(PlaybackFeedback(data: data))
        #expect(feedback.bufferFrames == 7680)
        #expect(feedback.writtenFrames == 9600)
        #expect(feedback.queuedFrames == 1920)
        #expect(feedback.underruns == 3)
        #expect(feedback.performanceMode == 0)
        #expect(feedback.outputPendingMilliseconds == -1)
        #expect(feedback.routeType == 8)
        #expect(feedback.writePeakMicroseconds == 15000)
        #expect(PlaybackFeedback(data: data.dropLast()) == nil)
        var invalid = data
        invalid[0] = 0
        #expect(PlaybackFeedback(data: invalid) == nil)
    }

    @Test func `interval peaks survive smaller samples and reset after reporting`() throws {
        var diagnostics = LatencyDiagnostics()
        diagnostics.record(queueMilliseconds: 50, captureAgeMilliseconds: 60)
        diagnostics.recordSend(milliseconds: 450)
        diagnostics.record(queueMilliseconds: 1, captureAgeMilliseconds: 62)
        let first = try #require(PlaybackFeedback(data: self.feedback(underruns: 3, writePeak: 15000)))
        diagnostics.record(feedback: first, unwrittenFrames: 43200)
        let report = diagnostics.report(feedback: first)
        #expect(report.contains("captureAgeMs=62.0 packets=2 senderQueuePeakMs=50.0 sendCompletionPeakMs=450.0"))
        #expect(report.contains("trackQueueMs=40.0 bufferFrames=7680 outputPendingMs=-1"))
        #expect(report.contains("underruns=3 underrunDelta=0"))
        #expect(report.contains("writePeakMs=15.0"))
        #expect(report.contains("unwrittenPeakMs=900.0"))
        diagnostics.record(queueMilliseconds: 2, captureAgeMilliseconds: nil)
        diagnostics.recordSend(milliseconds: 10)
        let next = try #require(PlaybackFeedback(data: self.feedback(underruns: 5, writePeak: 2000)))
        diagnostics.record(feedback: next)
        let nextReport = diagnostics.report(feedback: next)
        #expect(nextReport.contains("captureAgeMs=-1.0 packets=1 senderQueuePeakMs=2.0 sendCompletionPeakMs=10.0"))
        #expect(nextReport.contains("underruns=5 underrunDelta=2"))
        #expect(nextReport.contains("writePeakMs=2.0"))
        #expect(nextReport.contains("unwrittenPeakMs=0.0"))
    }

    @Test func `unsupported underrun count stays unknown`() throws {
        var diagnostics = LatencyDiagnostics()
        let feedback = try #require(PlaybackFeedback(data: self.feedback(underruns: .max, writePeak: 0)))
        #expect(diagnostics.report(feedback: feedback).contains("underruns=-1 underrunDelta=-1"))
    }

    private func feedback(underruns: UInt32, writePeak: UInt64) -> Data {
        var data = Data("ASD1".utf8)
        self.append(UInt32(7680), to: &data)
        self.append(UInt64(9600), to: &data)
        self.append(UInt64(1920), to: &data)
        self.append(underruns, to: &data)
        self.append(UInt32(0), to: &data)
        self.append(Int32(-1), to: &data)
        self.append(UInt32(8), to: &data)
        self.append(writePeak, to: &data)
        return data
    }

    private func append(_ value: some FixedWidthInteger, to data: inout Data) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }
}
