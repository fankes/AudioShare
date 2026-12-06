@testable import AudioShare
import Foundation
import Testing

@MainActor
struct AppStateTests {
    @Test func `refresh clears old disconnect and stopped notices immediately`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/missing/adb"
        state.sharingError = "连接意外断开，请重新连接"
        state.sharingStatus = "已停止共享"
        state.deviceError = "旧错误"

        state.refreshDevices()

        #expect(state.sharingError == nil)
        #expect(state.deviceError == nil)
        #expect(state.sharingStatus.isEmpty)
        await state.shutdown()
    }

    @Test func `refresh failure does not expose subprocess diagnostics`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let adb = directory.appendingPathComponent("adb")
        try "#!/bin/sh\nprintf 'private host serial and stack trace' >&2\nexit 1\n"
            .write(to: adb, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: adb.path)
        state.adbPath = adb.path

        state.refreshDevices()
        try await self.waitUntil { !state.isRefreshing }

        #expect(state.deviceError == "刷新失败，请检查 ADB 连接")
        #expect(state.sharingError == nil)
        await state.shutdown()
    }

    @Test func `startup failure stays concise and refresh dismisses it`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/usr/bin/true"
        let device = ADBDevice(serial: "test-device", name: "Test", state: .device)

        state.startSharing(with: device)
        try await self.waitUntil { !state.isSharing }

        #expect(state.sharingError == "共享失败，请检查连接与录制权限")
        #expect(!state.isStopping)
        #expect(state.sharingStatus.isEmpty)
        state.refreshDevices()
        #expect(state.sharingError == nil)
        await state.shutdown()
    }

    @Test func `user cancellation is not reported as an abnormal disconnect`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/usr/bin/true"
        state.startSharing(with: ADBDevice(serial: "test-device", name: "Test", state: .device))

        state.stopSharing()
        try await self.waitUntil { !state.isSharing }

        #expect(state.sharingError == nil)
        #expect(state.sharingStatus == "已停止共享")
        #expect(!state.isStopping)
        await state.shutdown()
    }

    @Test func `unavailable ADB reports only actionable setup message`() throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/missing/adb"

        state.startSharing(with: ADBDevice(serial: "test-device", name: "Test", state: .device))

        #expect(state.sharingError == "未找到 ADB，请在设置中选择 adb")
        #expect(!state.isSharing)
    }

    @Test func `only one device can start and stopping still blocks another start`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/usr/bin/true"
        let first = ADBDevice(serial: "first", name: "First", state: .device)
        let second = ADBDevice(serial: "second", name: "Second", state: .device)

        state.startSharing(with: first)
        state.startSharing(with: second)
        #expect(state.activeDeviceID == "first")
        state.stopSharing()
        state.startSharing(with: second)
        #expect(state.activeDeviceID == "first")
        #expect(state.isStopping)
        try await self.waitUntil { !state.isSharing }

        state.startSharing(with: second)
        #expect(state.activeDeviceID == "second")
        state.stopSharing()
        await state.shutdown()
    }

    @Test func `active device item survives list refresh until session ends`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/usr/bin/true"
        let first = ADBDevice(serial: "first", name: "First", state: .device)
        let second = ADBDevice(serial: "second", name: "Second", state: .device)
        state.devices = [first, second]
        state.startSharing(with: first)
        #expect(state.displayedDevices == [first, second])

        state.devices = [second]
        #expect(state.displayedDevices == [second, first])
        state.devices = []
        #expect(state.displayedDevices == [first])
        state.stopSharing()
        try await self.waitUntil { !state.isSharing }
        #expect(state.displayedDevices.isEmpty)
        await state.shutdown()
    }

    @Test func `polling updates device list without dismissing disconnect notice and stops on shutdown`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state)
        defer { try? FileManager.default.removeItem(at: directory) }
        let listing = directory.appendingPathComponent("devices")
        try "List of devices attached\nfirst device model:First\n"
            .write(to: listing, atomically: true, encoding: .utf8)
        state.sharingError = "连接意外断开，请重新连接"

        state.startDeviceMonitoring(interval: .milliseconds(30))
        try await self.waitUntil { state.devices.map(\.id) == ["first"] }
        try "List of devices attached\nsecond device model:Second\n"
            .write(to: listing, atomically: true, encoding: .utf8)
        try await self.waitUntil { state.devices.map(\.id) == ["second"] }
        #expect(state.sharingError == "连接意外断开，请重新连接")

        await state.shutdown()
        try "List of devices attached\n".write(to: listing, atomically: true, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(100))
        #expect(state.devices.map(\.id) == ["second"])
    }

    @Test func `failure refresh preserves notice while manual refresh dismisses it`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state)
        defer { try? FileManager.default.removeItem(at: directory) }
        state.sharingError = "连接意外断开，请重新连接"

        state.refreshDevices(source: .connectionFailure)
        try await self.waitUntil { !state.isRefreshing }
        #expect(state.devices.isEmpty)
        #expect(state.sharingError == "连接意外断开，请重新连接")
        state.refreshDevices()
        #expect(state.sharingError == nil)
        await state.shutdown()
    }

    @Test func `failure during refresh queues one followup and polling does not queue more`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state, delayed: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let calls = directory.appendingPathComponent("calls")

        state.refreshDevices(source: .polling)
        try await self.waitUntil { FileManager.default.fileExists(atPath: calls.path) }
        state.refreshDevices(source: .connectionFailure)
        state.refreshDevices(source: .connectionFailure)
        state.refreshDevices(source: .polling)
        try await self.waitUntil { !state.isRefreshing }

        #expect(try String(contentsOf: calls, encoding: .utf8) == "call\ncall\n")
        await state.shutdown()
    }

    @Test func `connection startup failure immediately refreshes devices`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state)
        defer { try? FileManager.default.removeItem(at: directory) }
        state.devices = [ADBDevice(serial: "gone", name: "Gone", state: .device)]

        state.startSharing(with: state.devices[0])
        try await self.waitUntil { !state.isSharing && !state.isRefreshing }

        #expect(state.devices.isEmpty)
        #expect(state.sharingError == "共享失败，请检查连接与录制权限")
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("calls").path))
        await state.shutdown()
    }

    private func makeListingADB(for state: AppState, delayed: Bool = false) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let listing = directory.appendingPathComponent("devices")
        try "List of devices attached\n".write(to: listing, atomically: true, encoding: .utf8)
        let executable = directory.appendingPathComponent("adb")
        let delay = delayed ? "/bin/sleep 0.1\n" : ""
        let script = "#!/bin/sh\nprintf 'call\\n' >> '\(directory.path)/calls'\n"
            + delay + "exec /bin/cat '\(listing.path)'\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        state.adbPath = executable.path
        return directory
    }

    private func makeState() throws -> (AppState, String) {
        let suite = "AudioShare.Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (AppState(defaults: defaults), suite)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SharingError("状态更新超时") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
