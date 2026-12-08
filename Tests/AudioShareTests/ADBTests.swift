@testable import AudioShare
import Foundation
import Testing

struct ADBTests {
    @Test func `parses empty device lists`() {
        #expect(ADBDevice.parse("").isEmpty)
        #expect(ADBDevice.parse("List of devices attached\n\n").isEmpty)
    }

    @Test func `parses mixed USB and wi fi devices`() {
        let devices = ADBDevice.parse("""
        * daemon not running; starting now at tcp:5037
        * daemon started successfully
        List of devices attached
        USB123 device product:oriole model:Pixel_6 device:oriole transport_id:1
        USB456 unauthorized transport_id:2
        192.168.1.8:5555 offline transport_id:3
        adb-pixel._adb-tls-connect._tcp device model:Pixel_8 transport_id:4
        USB789 recovery transport_id:5
        """)
        #expect(devices == [
            ADBDevice(serial: "USB123", name: "Pixel 6", state: .device),
            ADBDevice(serial: "USB456", name: "USB456", state: .unauthorized),
            ADBDevice(serial: "192.168.1.8:5555", name: "192.168.1.8:5555", state: .offline),
            ADBDevice(serial: "adb-pixel._adb-tls-connect._tcp", name: "Pixel 8", state: .device),
            ADBDevice(serial: "USB789", name: "USB789", state: .other("recovery")),
        ])
        #expect(devices[0].id == "USB123")
        #expect(devices[0].isAvailable)
        #expect(!devices[1].isAvailable)
        #expect(devices[1].statusTitle == L10n.string("Unauthorized. Allow USB debugging on the device."))
        #expect(!devices[2].isAvailable)
        #expect(devices[2].statusTitle == L10n.string("Offline"))
    }

    @Test func `explicit executable takes precedence and invalid does not fall back`() throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: "#!/bin/sh\nexit 0\n")
        #expect(ADBClient.resolveExecutable(configuredPath: executable.path) == executable)
        #expect(ADBClient.resolveExecutable(configuredPath: directory.appendingPathComponent("missing").path) == nil)
        #expect(ADBClient.resolveExecutable(configuredPath: directory.path) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: executable.path)
        #expect(ADBClient.resolveExecutable(configuredPath: executable.path) == nil)
    }

    @Test func `shell arguments remain literal and script executes`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: """
        #!/bin/sh
        [ "$1" = '-s' ] || exit 1
        [ "$2" = 'serial with spaces' ] || exit 2
        shift 2
        [ "$1" = 'shell' ] || exit 3
        shift
        exec /bin/sh -c "$1"
        """)
        let client = ADBClient(executable: executable)
        let value = "space ' quote; $(printf injected)\nnext line"
        let result = try await client.run(serial: "serial with spaces", arguments: ["shell", "printf", "%s", value])
        #expect(result.stdout == value)
        let script = try await client.run(
            serial: "serial with spaces", arguments: ["shell", "if [ 1 = 1 ]; then printf '条件成立'; fi"],
        )
        #expect(script.stdout == "条件成立")
    }

    @Test func `receiver uses positional arguments and quoted remote path`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: """
        #!/bin/sh
        [ "$1" = '-s' ] || exit 1
        [ "$2" = 'wifi:5555' ] || exit 2
        [ "$3" = 'shell' ] || exit 3
        exec /bin/sh -c 'app_process() { printf "%s\\n" "$@"; }; eval "$1"' sh "$4"
        """)
        let receiver = try ADBClient(executable: executable).launchReceiver(
            serial: "wifi:5555", remotePath: "/data/local/tmp/a ' b.jar", socketName: "socket;literal",
            token: "token' literal",
        )
        let result = try await receiver.wait()
        #expect(result.stdout == """
        -Djava.class.path=/data/local/tmp/a ' b.jar
        /data/local/tmp
        io.github.fankes.audioshare.Main
        socket;literal
        token' literal

        """)
    }

    @Test func `devices invokes long listing and parses it`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: """
        #!/bin/sh
        [ "$1" = 'devices' ] && [ "$2" = '-l' ] || exit 1
        printf 'List of devices attached\\n123 device model:Pixel_9\\n'
        """)
        let devices = try await ADBClient(executable: executable).devices()
        #expect(devices == [ADBDevice(serial: "123", name: "Pixel 9", state: .device)])
    }

    @Test func `manual playback buffer reaches receiver as a separate argument`() async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: """
        #!/bin/sh
        exec /bin/sh -c 'app_process() { printf "%s\\n" "$@"; }; eval "$1"' sh "$4"
        """)
        let receiver = try ADBClient(executable: executable).launchReceiver(
            serial: "test", remotePath: "/data/local/tmp/test.jar", socketName: "socket", token: "token",
            playbackBufferMilliseconds: 95,
        )
        let result = try await receiver.wait()
        #expect(result.status == 0)
        #expect(result.stdout.hasSuffix("socket\ntoken\n90\n"))
    }

    @Test(arguments: [0, 1])
    func `scheduling boost is isolated from receiver launch and ignores root failure`(status: Int) async throws {
        let directory = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = try self.script(in: directory, content: """
        #!/bin/sh
        [ "$1" = '-s' ] && [ "$2" = 'test' ] && [ "$3" = 'shell' ] || exit 2
        exec /bin/sh -c 'su() { printf "%s\\n" "$@" > "\(directory.path)/root-arguments"; return \(status); }; app_process() { printf "receiver started"; }; eval "$1"' sh "$4"
        """)
        let client = ADBClient(executable: executable)
        await client.boostReceiverScheduling(serial: "test", pid: 1234, remotePath: "/data/local/tmp/a ' b.jar")
        let arguments = try String(contentsOf: directory.appendingPathComponent("root-arguments"), encoding: .utf8)
        #expect(arguments.hasPrefix("-c\nif [ -r /proc/1234/cmdline ]"))
        #expect(arguments.contains("grep -F -x -q -- '-Djava.class.path=/data/local/tmp/a '\\'' b.jar'"))
        #expect(arguments.contains("printf '%s\\n' 1234 > /dev/cpuctl/top-app/cgroup.procs"))
        let receiver = try client.launchReceiver(
            serial: "test", remotePath: "test.jar", socketName: "socket", token: "token",
        )
        let result = try await receiver.wait()
        #expect(result.status == 0)
        #expect(result.stdout == "receiver started")
        #expect(try String(contentsOf: directory.appendingPathComponent("root-arguments"), encoding: .utf8) ==
            arguments)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func script(in directory: URL, content: String) throws -> URL {
        let url = directory.appendingPathComponent("adb")
        try content.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}
