@testable import AudioShare
import Foundation
import Testing

struct ReceiverIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AUDIOSHARE_TEST_DEVICE"] != nil))
    func `real receiver accepts PCM and exits on EOF`() async throws {
        let environment = ProcessInfo.processInfo.environment
        let serial = try #require(environment["AUDIOSHARE_TEST_DEVICE"])
        let jarPath = try #require(environment["AUDIOSHARE_RECEIVER_JAR"])
        let executable = try #require(ADBClient.resolveExecutable(configuredPath: ""))
        let adb = ADBClient(executable: executable)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let socket = "audioshare_test_\(token)"
        let remote = "/data/local/tmp/audioshare_test_\(token).jar"
        let transport = PCMTransport { _ in }
        var receiver: RunningProcess?
        let baseline = try await adb.run(serial: serial, arguments: ["reverse", "--list"])
        do {
            let port = try await transport.start()
            _ = try await adb.run(serial: serial, arguments: ["push", jarPath, remote])
            _ = try await adb.run(serial: serial, arguments: ["reverse", "localabstract:\(socket)", "tcp:\(port)"])
            let process = try adb.launchReceiver(serial: serial, remotePath: remote, socketName: socket, token: token)
            receiver = process
            try await transport.authenticate(token: token)
            // Real AudioTrack initialization and PCM consumption, without recording or audible output.
            for _ in 0 ..< 20 {
                transport.enqueue(Data(repeating: 0, count: 1920))
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(process.outputSnapshot().contains("AUDIOSHARE_PID:"))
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
}
