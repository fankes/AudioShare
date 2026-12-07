@testable import AudioShare
import Darwin
import Foundation
import Testing

struct ProcessRunnerTests {
    @Test func `control input arrives intact and closed input fails without a signal`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "IFS= read -r line; printf '%s\\n' \"$line\""], acceptsInput: true,
        )
        try process.writeInput(Data("BUFFER 1 80\n".utf8))
        let result = try await process.wait()
        #expect(result.stdout == "BUFFER 1 80\n")
        #expect(throws: ProcessExecutionError.self) { try process.writeInput(Data("x\n".utf8)) }
    }

    @Test func `drains both pipes beyond capacity`() async throws {
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                "i=0; while [ $i -lt 12000 ]; do printf 'output-line\\n'; printf 'error-line\\n' >&2; i=$((i+1)); done",
            ],
        )
        #expect(result.status == 0)
        #expect(result.stdout == String(repeating: "output-line\n", count: 12000))
        #expect(result.stderr.utf8.count <= 16384)
        #expect(result.stderr.hasSuffix("error-line\n"))
    }

    @Test func `nonzero exit includes bounded diagnostics`() async throws {
        do {
            _ = try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: [
                    "-c",
                    "i=0; while [ $i -lt 5000 ]; do printf 'diagnostic\\n' >&2; i=$((i+1)); done; "
                        + "printf '最终错误' >&2; exit 7",
                ],
            )
            Issue.record("非零退出状态应抛出错误")
        } catch {
            #expect(error.localizedDescription.contains("7"))
            #expect(error.localizedDescription.contains("最终错误"))
            #expect(error.localizedDescription.utf8.count < 17000)
        }
    }

    @Test func `wait after exit returns captured output`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "printf 'PID:123\\n'; printf '诊断' >&2"],
        )
        try await Task.sleep(for: .milliseconds(100))
        let result = try await process.wait()
        #expect(result.stdout == "PID:123\n")
        #expect(process.outputSnapshot() == "PID:123\n")
        #expect(process.stderrSnapshot() == "诊断")
        #expect(try await process.wait() == result)
    }

    @Test func `inherited descriptors do not delay exit`() async throws {
        let start = ContinuousClock.now
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "sleep 2 & printf '完成'"], timeout: 1,
        )
        #expect(result.stdout == "完成")
        #expect(start.duration(to: .now) < .seconds(1))
    }

    @Test func `timeout kills and reaps term ignoring process`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid")
        let start = ContinuousClock.now
        do {
            _ = try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; echo $$ > \"$1\"; while :; do :; done", "sh", pidFile.path],
                timeout: 0.15,
            )
            Issue.record("超时应抛出错误")
        } catch {
            #expect(error.localizedDescription.contains("超时"))
        }
        #expect(start.duration(to: .now) < .seconds(3))
        let pid =
            try #require(Int32(String(contentsOf: pidFile, encoding: .utf8)
                        .trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test func `cancellation kills and reaps process`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid")
        let task = Task {
            try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; echo $$ > \"$1\"; while :; do :; done", "sh", pidFile.path],
            )
        }
        for _ in 0 ..< 100 {
            if FileManager.default.fileExists(atPath: pidFile.path) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("取消应抛出 CancellationError")
        } catch is CancellationError {}
        let pid =
            try #require(Int32(String(contentsOf: pidFile, encoding: .utf8)
                        .trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test func `stop terminates process and is repeatable`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "trap '' TERM; printf 'PID:%s\\n' $$; while :; do :; done"],
        )
        for _ in 0 ..< 100 {
            if process.outputSnapshot().contains("PID:") {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let pid =
            try #require(Int32(process.outputSnapshot().replacingOccurrences(of: "PID:", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)))
        await process.stop()
        await process.stop()
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test func `launch failure is localized`() async {
        do {
            _ = try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/nonexistent/audio-share-process"),
                arguments: [],
            )
            Issue.record("无效可执行路径应抛出错误")
        } catch {
            #expect(error.localizedDescription.contains("无法启动进程"))
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
