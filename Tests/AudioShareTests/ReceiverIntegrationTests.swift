@testable import AudioShare
import Foundation
import Testing

struct ReceiverIntegrationTests {
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["AUDIOSHARE_TEST_DEVICE"] != nil),
        arguments: [0, 40, 160, 500],
    )
    func `real receiver accepts PCM and exits on EOF`(bufferMilliseconds: Int) async throws {
        let environment = ProcessInfo.processInfo.environment
        let serial = try #require(environment["AUDIOSHARE_TEST_DEVICE"])
        let jarPath = try #require(environment["AUDIOSHARE_RECEIVER_JAR"])
        let executable = try #require(ADBClient.resolveExecutable(configuredPath: ""))
        let adb = ADBClient(executable: executable)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let socket = "audioshare_test_\(token)"
        let remote = "/data/local/tmp/audioshare_test_\(token).jar"
        let (feedbacks, continuation) = AsyncStream<PlaybackFeedback>.makeStream()
        let transport = PCMTransport(onFeedback: { continuation.yield($0) }, onFailure: { _ in })
        defer { continuation.finish() }
        var receiver: RunningProcess?
        let baseline = try await adb.run(serial: serial, arguments: ["reverse", "--list"])
        do {
            let port = try await transport.start()
            _ = try await adb.run(serial: serial, arguments: ["push", jarPath, remote])
            _ = try await adb.run(serial: serial, arguments: ["reverse", "localabstract:\(socket)", "tcp:\(port)"])
            let process = try adb.launchReceiver(
                serial: serial, remotePath: remote, socketName: socket, token: token,
                playbackBufferMilliseconds: bufferMilliseconds == 0 ? nil : bufferMilliseconds,
            )
            receiver = process
            try await transport.authenticate(token: token)
            // Real AudioTrack initialization and PCM consumption, without recording or audible output.
            let clock = ContinuousClock()
            let started = clock.now
            async let adjustments: Void = self.adjustBuffer(process: process)
            for index in 0 ..< 600 {
                transport.enqueue(Data(repeating: 0, count: 1920))
                try await clock.sleep(until: started + .milliseconds((index + 1) * 10))
            }
            try await adjustments
            #expect(process.outputSnapshot().contains("AUDIOSHARE_PID:"))
            let feedback = try await withThrowingTaskGroup(of: PlaybackFeedback.self) { group in
                group.addTask {
                    for await feedback in feedbacks where feedback.writtenFrames == 288_000 {
                        return feedback
                    }
                    throw SharingError("接收端诊断提前结束")
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(3))
                    throw SharingError("接收端未报告完整 PCM 写入")
                }
                defer { group.cancelAll() }
                return try #require(await group.next())
            }
            #expect(feedback.writtenFrames == 288_000)
            #expect(feedback.bufferFrames > 0)
            #expect(feedback.queuedFrames <= UInt64(feedback.bufferFrames))
            print("Receiver: requestedMs=\(bufferMilliseconds) actualBufferFrames=\(feedback.bufferFrames) "
                + "writtenFrames=\(feedback.writtenFrames) underruns=\(feedback.underruns)")
            transport.close()
            let result = try await withThrowingTaskGroup(of: ProcessResult.self) { group in
                group.addTask { try await process.wait() }
                group.addTask {
                    try await Task.sleep(for: .seconds(5))
                    throw SharingError("接收端没有在 EOF 后退出")
                }
                defer { group.cancelAll() }
                let result = try await group.next()
                return try #require(result)
            }
            #expect(result.status == 0)
        } catch {
            transport.close()
            await receiver?.stop()
            _ = try? await adb.run(serial: serial, arguments: ["reverse", "--remove", "localabstract:\(socket)"])
            _ = try? await adb.run(serial: serial, arguments: ["shell", "rm", "-f", remote])
            throw error
        }
        _ = try await adb.run(serial: serial, arguments: ["reverse", "--remove", "localabstract:\(socket)"])
        _ = try await adb.run(serial: serial, arguments: ["shell", "rm", "-f", remote])
        let remaining = try await adb.run(serial: serial, arguments: ["reverse", "--list"])
        #expect(remaining.stdout == baseline.stdout)
    }

    @MainActor
    private func adjustBuffer(process: RunningProcess) async throws {
        try await Task.sleep(for: .seconds(1))
        for (index, milliseconds) in [500, 40, 160, 0].enumerated() {
            let frames = try await PlaybackBufferControl.apply(
                to: process, sequence: Int32(index + 1), milliseconds: milliseconds == 0 ? nil : milliseconds,
            )
            let actual = try #require(frames)
            if milliseconds != 0 {
                #expect(actual == milliseconds * 48)
            }
            print("Live buffer: requestedMs=\(milliseconds) actualFrames=\(actual)")
            try await Task.sleep(for: .milliseconds(750))
        }
    }
}
