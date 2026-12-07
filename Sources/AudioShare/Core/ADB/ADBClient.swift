import Foundation

struct ADBClient: Sendable {
    let executable: URL

    static func resolveExecutable(configuredPath: String) -> URL? {
        if !configuredPath.isEmpty {
            return self.executableURL(configuredPath)
        }
        let environment = ProcessInfo.processInfo.environment
        var paths = [String]()
        for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let root = environment[key], !root.isEmpty {
                paths.append((root as NSString).appendingPathComponent("platform-tools/adb"))
            }
        }
        paths += [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            (NSHomeDirectory() as NSString).appendingPathComponent("Library/Android/sdk/platform-tools/adb"),
        ]
        return paths.lazy.compactMap { self.executableURL($0) }.first
    }

    private static func executableURL(_ path: String) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: expanded) else { return nil }
        return URL(fileURLWithPath: expanded)
    }

    static func parseDevices(_ output: String) -> [ADBDevice] {
        ADBDevice.parse(output)
    }

    func devices() async throws -> [ADBDevice] {
        let result = try await ProcessRunner.run(executable: self.executable, arguments: ["devices", "-l"])
        return ADBDevice.parse(result.stdout)
    }

    func run(serial: String, arguments: [String], timeout: TimeInterval = 15) async throws -> ProcessResult {
        try await ProcessRunner.run(
            executable: self.executable,
            arguments: self.arguments(serial: serial, arguments: arguments),
            timeout: timeout,
        )
    }

    func launchReceiver(
        serial: String,
        remotePath: String,
        socketName: String,
        token: String,
        playbackBufferMilliseconds: Int? = nil,
    ) throws -> RunningProcess {
        let options = playbackBufferMilliseconds.map { [String(PlaybackBuffer.normalized($0))] } ?? []
        return try RunningProcess(
            executable: self.executable,
            arguments: self.arguments(serial: serial, arguments: [
                "shell", "app_process", "-Djava.class.path=\(remotePath)", "/data/local/tmp",
                "io.github.fankes.audioshare.Main", socketName, token,
            ] + options),
        )
    }

    func boostReceiverScheduling(serial: String, pid: Int32, remotePath: String) async {
        guard pid > 1, !Task.isCancelled else { return }
        let path = "'-Djava.class.path=" + remotePath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = "if [ -r /proc/\(pid)/cmdline ] && "
            + "tr '\\000' '\\n' < /proc/\(pid)/cmdline | grep -F -x -q -- \(path); "
            + "then printf '%s\\n' \(pid) > /dev/cpuctl/top-app/cgroup.procs; fi"
        _ = try? await self.run(serial: serial, arguments: ["shell", "su", "-c", command], timeout: 3)
    }

    private func arguments(serial: String, arguments: [String]) -> [String] {
        guard arguments.first == "shell" else { return ["-s", serial] + arguments }
        // A single shell argument is a script; multiple arguments are an executable and its literal arguments.
        let remoteArguments = arguments.count == 2 ? ["sh", "-c", arguments[1]] : Array(arguments.dropFirst())
        let command = remoteArguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        return ["-s", serial, "shell", command]
    }
}
