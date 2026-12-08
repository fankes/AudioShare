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
        state.sharingStatus = L10n.string("Sharing stopped")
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

        #expect(state.deviceError == L10n.string("Refresh failed. Check the ADB connection."))
        #expect(state.sharingError == nil)
        await state.shutdown()
    }

    @Test func `unavailable ADB reports only actionable setup message`() throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/missing/adb"

        state.startSharing(with: ADBDevice(serial: "test-device", name: "Test", state: .device))

        #expect(state.sharingError == L10n.string("ADB not found. Choose adb in Settings."))
        #expect(!state.isSharing)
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

    @Test func `fresh target check updates devices and reports missing target`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state)
        defer { try? FileManager.default.removeItem(at: directory) }
        state.devices = [ADBDevice(serial: "gone", name: "Gone", state: .device)]

        state.startSharing(with: state.devices[0])
        try await self.waitUntil { !state.isSharing && !state.isRefreshing }

        #expect(state.devices.isEmpty)
        #expect(state.sharingError == L10n
            .string("Device unavailable. Check the connection and USB debugging authorization."))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("calls").path))
        await state.shutdown()
    }

    @Test func `background refreshes do not show manual loading feedback`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state, delayed: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for source in [AppState.DeviceRefreshSource.polling, .connectionFailure] {
            state.refreshDevices(source: source)

            #expect(state.isRefreshing)
            #expect(!state.isManualRefreshing)
            try await self.waitUntil { !state.isRefreshing }
            #expect(!state.isManualRefreshing)
            #expect(state.devices.isEmpty)
        }
        await state.shutdown()
    }

    @Test func `manual refresh shows loading feedback until completion`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state, delayed: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        state.refreshDevices()

        #expect(state.isRefreshing)
        #expect(state.isManualRefreshing)
        try await self.waitUntil { !state.isRefreshing }
        #expect(!state.isManualRefreshing)
        await state.shutdown()
    }

    @Test func `manual refresh during polling keeps feedback through queued query`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let directory = try self.makeListingADB(for: state, delayed: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let calls = directory.appendingPathComponent("calls")
        state.refreshDevices(source: .polling)
        try await self.waitUntil { FileManager.default.fileExists(atPath: calls.path) }

        state.refreshDevices()
        #expect(state.isManualRefreshing)
        try await self.waitUntil { (try? String(contentsOf: calls, encoding: .utf8)) == "call\ncall\n" }
        #expect(state.isRefreshing)
        #expect(state.isManualRefreshing)
        try await self.waitUntil { !state.isRefreshing }

        #expect(!state.isManualRefreshing)
        await state.shutdown()
    }

    @Test func `failed manual refresh clears loading feedback`() async throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        state.adbPath = "/missing/adb"

        state.refreshDevices()
        #expect(state.isManualRefreshing)
        try await self.waitUntil { !state.isRefreshing }

        #expect(!state.isManualRefreshing)
        #expect(state.deviceError == L10n.string("ADB not found. Choose it in Settings."))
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

    @Test func `playback buffer values persist and restoring default resets the slider`() throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        #expect(state.requestedPlaybackBufferMilliseconds == 160)
        state.playbackBufferMilliseconds = 95
        #expect(state.requestedPlaybackBufferMilliseconds == 90)

        let defaults = try #require(UserDefaults(suiteName: suite))
        let restored = AppState(defaults: defaults)
        #expect(restored.playbackBufferMilliseconds == 90)
        restored.playbackBufferMilliseconds = Int.max
        #expect(restored.requestedPlaybackBufferMilliseconds == 500)
        restored.playbackBufferMilliseconds = Int.min
        #expect(restored.requestedPlaybackBufferMilliseconds == 40)
        restored.restorePlaybackBuffer()
        #expect(restored.playbackBufferMilliseconds == 160)
        #expect(restored.requestedPlaybackBufferMilliseconds == 160)
        #expect(AppState(defaults: defaults).playbackBufferMilliseconds == 160)
    }

    @Test func `scheduling boost defaults off and persists changes`() throws {
        let (state, suite) = try self.makeState()
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        #expect(!state.boostSchedulingPriority)
        state.boostSchedulingPriority = true
        #expect(AppState(defaults: defaults).boostSchedulingPriority)
        state.boostSchedulingPriority = false
        #expect(!AppState(defaults: defaults).boostSchedulingPriority)
    }

    @Test func `invalid saved playback buffer is bounded on load`() throws {
        let suite = "AudioShare.BufferTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(-100, forKey: "playbackBufferMilliseconds")
        let state = AppState(defaults: defaults)
        #expect(state.requestedPlaybackBufferMilliseconds == 40)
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
