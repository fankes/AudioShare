@testable import AudioShare
import Foundation
import Testing

@MainActor
struct SharingSwitchTests {
    @Test func `scheduling edits apply only to subsequent sessions`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.state.boostSchedulingPriority = true
        #expect(fixture.schedulingRequests == [false])
        #expect(fixture.state.isStreaming)
        #expect(fixture.log == ["check", "start first"])
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "second" }
        #expect(fixture.schedulingRequests == [false, true])
        fixture.state.boostSchedulingPriority = false
        #expect(fixture.schedulingRequests == [false, true])
        fixture.state.stopSharing()
        try await self.waitUntil { !fixture.state.isSharing }
        try await fixture.startFirst()
        #expect(fixture.schedulingRequests == [false, true, false])
        await fixture.state.shutdown()
    }

    @Test func `buffer edits before sharing are saved without a pending notice`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 80
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        try await fixture.startFirst()
        #expect(fixture.bufferRequests == [80])
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        await fixture.state.shutdown()
    }

    @Test func `buffer edits leave playback unchanged and notice hides when sharing ends`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.state.playbackBufferMilliseconds = 160
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 80
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        #expect(fixture.bufferRequests == [160])
        #expect(fixture.state.isStreaming)
        #expect(fixture.log == ["check", "start first"])
        fixture.state.playbackBufferMilliseconds = 160
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 80
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.restorePlaybackBuffer()
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 120
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.stopSharing()
        try await self.waitUntil { !fixture.state.isSharing }
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        try await fixture.startFirst()
        #expect(fixture.bufferRequests == [160, 120])
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        await fixture.state.shutdown()
    }

    @Test func `buffer notice compares against the session value rather than the default`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        fixture.state.playbackBufferMilliseconds = 80
        try await fixture.startFirst()
        fixture.state.restorePlaybackBuffer()
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 80
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 89
        #expect(fixture.state.playbackBufferMilliseconds == 80)
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.stopSharing()
        try await self.waitUntil { !fixture.state.isSharing }
        fixture.state.playbackBufferMilliseconds = 120
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 80
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        #expect(fixture.bufferRequests == [80])
        await fixture.state.shutdown()
    }

    @Test func `buffer notice hides during cleanup and after connection loss`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.state.playbackBufferMilliseconds = 80
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.sessions[0].onFailure("connection lost")
        try await self.waitUntil { cleanup.isWaiting }
        #expect(fixture.state.isStopping)
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.playbackBufferMilliseconds = 120
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        await fixture.state.shutdown()
    }

    @Test func `buffer edits during startup wait for a replacement session`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        fixture.state.playbackBufferMilliseconds = 80
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        startup.open()
        try await self.waitUntil { fixture.state.isStreaming }
        #expect(fixture.bufferRequests == [160])
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "second" }
        #expect(fixture.bufferRequests == [160, 80])
        #expect(!fixture.state.hasPendingPlaybackBufferChange)
        fixture.state.restorePlaybackBuffer()
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        #expect(fixture.bufferRequests == [160, 80])
        await fixture.state.shutdown()
    }

    @Test func `failed preflight and selecting active device do not clear buffer notice`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.state.playbackBufferMilliseconds = 80
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { fixture.state.requestedDevice == nil }
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        fixture.listing = [fixture.first]
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.requestedDevice == nil }
        #expect(fixture.state.hasPendingPlaybackBufferChange)
        #expect(fixture.bufferRequests == [160])
        #expect(fixture.state.isStreaming)
        await fixture.state.shutdown()
    }

    @Test func `fresh check precedes complete cleanup and target startup`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup

        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { cleanup.isWaiting }
        #expect(fixture.log == ["check", "start first", "check", "stop first"])
        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.state.isStopping)
        cleanup.open()
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "second" }

        #expect(fixture.log == ["check", "start first", "check", "stop first", "stopped first", "start second"])
        #expect(fixture.state.page == .devices)
        await fixture.state.shutdown()
    }

    @Test(arguments: [ADBDevice.State.offline, .unauthorized])
    func `fresh unavailable target leaves original session streaming`(status: ADBDevice.State) async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.listing = [fixture.first, ADBDevice(serial: "second", name: "Second", state: status)]

        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.requestedDevice == nil }

        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.state.isStreaming)
        #expect(fixture.log == ["check", "start first", "check"])
        #expect(fixture.state.sharingError == L10n
            .string("Device unavailable. Check the connection and USB debugging authorization."))
        await fixture.state.shutdown()
    }

    @Test func `failed fresh query preserves original session and hides diagnostics`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.checkError = SharingError("private serial and trace")

        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.requestedDevice == nil }

        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.state.isStreaming)
        #expect(fixture.state.sharingError == L10n.string("Device check failed. Check the ADB connection."))
        await fixture.state.shutdown()
    }

    @Test func `cached offline target uses fresh available device`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let offline = ADBDevice(serial: "second", name: "Old", state: .offline)
        fixture.state.devices = [offline]

        fixture.state.startSharing(with: offline)
        #expect(fixture.state.requestedDevice == offline)
        #expect(fixture.state.isSharing)
        try await self.waitUntil { fixture.state.isStreaming }

        #expect(fixture.sessions[0].device == fixture.second)
        #expect(fixture.state.activeDeviceID == "second")
        await fixture.state.shutdown()
    }

    @Test func `cleanup errors abort switch clear newer request and show locally idle`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.sessions[0].stopErrors = ["private cleanup diagnostics"]
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { cleanup.isWaiting }
        fixture.state.startSharing(with: fixture.third)
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }

        #expect(fixture.sessions.count == 1)
        #expect(fixture.state.activeDeviceID == nil)
        #expect(!fixture.state.isStreaming)
        #expect(fixture.state.requestedDevice == nil)
        #expect(fixture.state.sharingError == L10n
            .string("Could not switch devices. Check the connection and try again."))
        await fixture.state.shutdown()
    }

    @Test func `connection loss keeps its notice when cleanup fails`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.sessions[0].stopErrors = ["private cleanup diagnostics"]

        fixture.sessions[0].onFailure("private connection diagnostics")
        try await self.waitUntil { !fixture.state.isSharing && !fixture.state.isRefreshing }

        #expect(fixture.state.sharingError == L10n.string("Connection lost. Reconnect to continue."))
        #expect(fixture.state.sharingStatus.isEmpty)
        await fixture.state.shutdown()
    }

    @Test(arguments: [AppState.DeviceRefreshSource.polling, .manual])
    func `missing device listing does not stop an active session`(source: AppState.DeviceRefreshSource) async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.listing = []

        fixture.state.refreshDevices(source: source)
        try await self.waitUntil { !fixture.state.isRefreshing }

        #expect(fixture.state.devices.isEmpty)
        #expect(fixture.state.isStreaming)
        #expect(fixture.state.activeDeviceID == fixture.first.id)
        #expect(fixture.state.displayedDevices == [fixture.first])
        #expect(fixture.state.sharingError == nil)
        #expect(fixture.log == ["check", "start first", "check"])
        await fixture.state.shutdown()
    }

    @Test func `manual stop failure retains its origin when another device is selected`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.sessions[0].stopErrors = ["private cleanup diagnostics"]

        fixture.state.stopSharing()
        try await self.waitUntil { cleanup.isWaiting }
        fixture.state.startSharing(with: fixture.second)
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }

        #expect(fixture.state.sharingError == L10n
            .string("Could not stop sharing. Check the device connection and try again."))
        #expect(fixture.state.sharingStatus == L10n.string("Sharing stopped"))
        #expect(fixture.sessions.count == 1)
        await fixture.state.shutdown()
    }

    @Test func `startup failure keeps its notice when cleanup fails`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.startErrorID = "first"
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        fixture.sessions[0].stopErrors = ["private cleanup diagnostics"]

        startup.open()
        try await self.waitUntil { !fixture.state.isSharing && !fixture.state.isRefreshing }

        #expect(fixture.state.sharingError == L10n
            .string("Sharing failed. Check the connection and recording permission."))
        #expect(fixture.state.sharingStatus.isEmpty)
        await fixture.state.shutdown()
    }

    @Test func `target start failure stays idle without rollback and refreshes list`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.startErrorID = "second"

        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { !fixture.state.isSharing && !fixture.state.isRefreshing }

        #expect(fixture.sessions.map(\.device.id) == ["first", "second"])
        #expect(fixture.log.contains("stopped second"))
        #expect(fixture.log.filter { $0 == "check" }.count == 3)
        #expect(fixture.state.sharingError == L10n
            .string("Sharing failed. Check the connection and recording permission."))
        #expect(fixture.state.sharingStatus.isEmpty)
        #expect(fixture.state.page == .devices)
        await fixture.state.shutdown()
    }

    @Test func `latest request during preflight wins even if cancelled query returns successfully`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }
        fixture.state.startSharing(with: fixture.third)
        check.open()
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "third" }

        #expect(fixture.sessions.map(\.device.id) == ["first", "third"])
        #expect(fixture.log == ["check", "start first", "check", "check", "stop first", "stopped first", "start third"])
        await fixture.state.shutdown()
    }

    @Test func `latest request during cleanup is checked only after old cleanup completes`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { cleanup.isWaiting }
        fixture.state.startSharing(with: fixture.third)
        #expect(fixture.log.filter { $0 == "check" }.count == 2)
        cleanup.open()
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "third" }

        #expect(fixture.sessions.map(\.device.id) == ["first", "third"])
        #expect(fixture.log == ["check", "start first", "check", "stop first", "stopped first", "check", "start third"])
        await fixture.state.shutdown()
    }

    @Test func `new target preflight does not cancel current startup until validated`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }
        #expect(!fixture.sessions[0].startupWasCancelled)
        fixture.state.startSharing(with: fixture.third)
        check.open()
        try await self.waitUntil { fixture.state.isStopping }
        #expect(fixture.sessions.count == 1)
        startup.open()
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "third" }

        #expect(fixture.sessions[0].startupWasCancelled)
        #expect(fixture.sessions.map(\.device.id) == ["first", "third"])
        await fixture.state.shutdown()
    }

    @Test func `stale failure and stage callbacks cannot change replacement`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let previous = fixture.sessions[0]
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "second" }

        previous.onFailure("late failure")

        #expect(fixture.state.activeDeviceID == "second")
        #expect(fixture.state.isStreaming)
        #expect(fixture.state.sharingStatus == L10n.string("Sharing system audio"))
        #expect(fixture.state.sharingError == nil)
        await fixture.state.shutdown()
    }

    @Test func `cancel preflight preserves active session and retained items disappear`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }
        fixture.state.devices = []
        #expect(fixture.state.displayedDevices == [fixture.first, fixture.second])

        fixture.state.cancelSharingRequest()
        check.open()
        try await self.waitUntil { fixture.state.transitionTask == nil }

        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.state.isStreaming)
        #expect(fixture.state.displayedDevices == [fixture.first])
        #expect(fixture.log == ["check", "start first", "check"])
        await fixture.state.shutdown()
        #expect(fixture.state.displayedDevices.isEmpty)
    }

    @Test func `stop clears pending request but waits for cleanup`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { cleanup.isWaiting }
        fixture.state.startSharing(with: fixture.third)

        fixture.state.stopSharing()
        #expect(fixture.state.requestedDevice == nil)
        #expect(fixture.state.isStopping)
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }

        #expect(fixture.sessions.count == 1)
        #expect(fixture.state.sharingStatus == L10n.string("Sharing stopped"))
        #expect(fixture.state.sharingError == nil)
        await fixture.state.shutdown()
    }

    @Test func `shutdown cancels startup clears pending and waits for cleanup`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }
        var finished = false
        let shutdown = Task {
            await fixture.state.shutdown()
            finished = true
        }
        try await waitUntil { fixture.state.requestedDevice == nil }
        check.open()
        try await self.waitUntil { fixture.state.isStopping }
        #expect(!finished)
        startup.open()
        try await self.waitUntil { cleanup.isWaiting }
        #expect(!finished)
        cleanup.open()
        await shutdown.value

        #expect(!fixture.state.isSharing)
        #expect(fixture.sessions.count == 1)
        fixture.state.startSharing(with: fixture.third)
        #expect(fixture.state.requestedDevice == nil)
    }

    @Test func `stale polling cannot overwrite fresh target list or stop replacement`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let poll = Gate()
        fixture.nextCheckGate = poll
        fixture.listing = []
        fixture.state.refreshDevices(source: .polling)
        try await self.waitUntil { poll.isWaiting }
        fixture.listing = [fixture.first, fixture.second, fixture.third]
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.isStreaming && fixture.state.activeDeviceID == "second" }
        poll.open()
        try await self.waitUntil { !fixture.state.isRefreshing }

        #expect(fixture.state.devices == [fixture.first, fixture.second, fixture.third])
        #expect(fixture.state.activeDeviceID == "second")
        #expect(fixture.state.sharingError == nil)
        await fixture.state.shutdown()
    }

    @Test func `newer polling result supersedes delayed target check before teardown`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }
        fixture.listing = [fixture.first]
        fixture.state.refreshDevices(source: .polling)
        try await self.waitUntil { !fixture.state.isRefreshing }

        check.open()
        try await self.waitUntil { fixture.state.requestedDevice == nil }

        #expect(fixture.sessions.count == 1)
        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.state.isStreaming)
        #expect(fixture.state.devices == [fixture.first])
        #expect(fixture.log == ["check", "start first", "check", "check", "check"])
        #expect(fixture.state.sharingError == L10n
            .string("Device unavailable. Check the connection and USB debugging authorization."))
        await fixture.state.shutdown()
    }

    @Test func `selecting already active session validates without restarting`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { fixture.state.requestedDevice == nil }

        #expect(fixture.sessions.count == 1)
        #expect(fixture.log == ["check", "start first", "check"])
        #expect(fixture.state.isStreaming)
        await fixture.state.shutdown()
    }

    @Test func `cancel during initial preflight never installs a session`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let check = Gate()
        fixture.nextCheckGate = check
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { check.isWaiting }

        fixture.state.cancelSharingRequest()
        check.open()
        try await self.waitUntil { fixture.state.transitionTask == nil }

        #expect(fixture.sessions.isEmpty)
        #expect(!fixture.state.isSharing)
        #expect(fixture.state.sharingError == nil)
        await fixture.state.shutdown()
    }

    @Test func `cancel during cleanup never interrupts cleanup or starts target`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        try await fixture.startFirst()
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup
        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { cleanup.isWaiting }

        fixture.state.cancelSharingRequest()
        #expect(fixture.state.isStopping)
        #expect(fixture.state.activeDeviceID == "first")
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }

        #expect(fixture.sessions.count == 1)
        #expect(fixture.log.last == "stopped first")
        await fixture.state.shutdown()
    }

    @Test func `stop cancels startup and ignores late progress while awaiting cleanup`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        let cleanup = Gate()
        fixture.sessions[0].stopGate = cleanup

        fixture.state.stopSharing()
        try await self.waitUntil { fixture.state.isStopping }
        startup.open()
        try await self.waitUntil { cleanup.isWaiting }
        #expect(fixture.state.sharingStatus == L10n.string("Stopping…"))
        #expect(!fixture.state.isStreaming)
        cleanup.open()
        try await self.waitUntil { !fixture.state.isSharing }

        #expect(fixture.sessions[0].startupWasCancelled)
        #expect(fixture.state.sharingStatus == L10n.string("Sharing stopped"))
        #expect(fixture.state.sharingError == nil)
        await fixture.state.shutdown()
    }

    @Test func `failed target during startup preserves original startup`() async throws {
        let fixture = Fixture()
        defer { fixture.removeDefaults() }
        let startup = Gate()
        fixture.nextStartGate = startup
        fixture.state.startSharing(with: fixture.first)
        try await self.waitUntil { startup.isWaiting }
        fixture.listing = [fixture.first]

        fixture.state.startSharing(with: fixture.second)
        try await self.waitUntil { fixture.state.requestedDevice == nil }
        #expect(!fixture.state.isStopping)
        startup.open()
        try await self.waitUntil { fixture.state.isStreaming }

        #expect(!fixture.sessions[0].startupWasCancelled)
        #expect(fixture.state.activeDeviceID == "first")
        #expect(fixture.sessions.count == 1)
        #expect(fixture.state.sharingError == L10n
            .string("Device unavailable. Check the connection and USB debugging authorization."))
        await fixture.state.shutdown()
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SharingError("状态更新超时") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @MainActor
    private final class Gate {
        var isWaiting = false
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation {
                self.continuation = $0
                self.isWaiting = true
            }
        }

        func open() {
            self.continuation?.resume()
            self.continuation = nil
        }
    }

    @MainActor
    private final class Session: SharingSessionProtocol {
        let id = UUID()
        let device: ADBDevice
        let onFailure: @MainActor @Sendable (String) -> Void
        let record: (String) -> Void
        var startGate: Gate?
        var stopGate: Gate?
        var startError = false
        var stopErrors: [String] = []
        var startupWasCancelled = false
        init(device: ADBDevice, onFailure: @escaping @MainActor @Sendable (String) -> Void,
             record: @escaping (String) -> Void)
        {
            self.device = device
            self.onFailure = onFailure
            self.record = record
        }

        func start(onStage: (String) -> Void) async throws {
            self.record("start \(self.device.id)")
            await self.startGate?.wait()
            onStage("startup stage \(self.device.id)")
            self.startupWasCancelled = Task.isCancelled
            try Task.checkCancellation()
            if self.startError {
                throw SharingError("private startup diagnostics")
            }
        }

        func stop() async -> [String] {
            self.record("stop \(self.device.id)")
            await self.stopGate?.wait()
            self.record("stopped \(self.device.id)")
            return self.stopErrors
        }
    }

    @MainActor
    private final class Fixture {
        let first = ADBDevice(serial: "first", name: "First", state: .device)
        let second = ADBDevice(serial: "second", name: "Second", state: .device)
        let third = ADBDevice(serial: "third", name: "Third", state: .device)
        let suite = "AudioShare.SharingTests.\(UUID().uuidString)"
        var log: [String] = []
        var sessions: [Session] = []
        var bufferRequests: [Int?] = []
        var schedulingRequests: [Bool] = []
        var listing: [ADBDevice] = []
        var checkError: SharingError?
        var nextCheckGate: Gate?
        var nextStartGate: Gate?
        var startErrorID: String?
        lazy var state = AppState(
            defaults: UserDefaults(suiteName: self.suite)!,
            deviceLoader: { [self] _ in
                self.log.append("check")
                let gate = self.nextCheckGate
                self.nextCheckGate = nil
                let result = self.listing
                let error = self.checkError
                await gate?.wait()
                if let error {
                    throw error
                }
                return result
            },
            sessionFactory: { [self] device, _, bufferMilliseconds, boostSchedulingPriority, onFailure in
                self.bufferRequests.append(bufferMilliseconds)
                self.schedulingRequests.append(boostSchedulingPriority)
                let session = Session(device: device, onFailure: onFailure) { self.log.append($0) }
                session.startGate = self.nextStartGate
                self.nextStartGate = nil
                session.startError = self.startErrorID == device.id
                self.sessions.append(session)
                return session
            },
        )

        init() {
            self.listing = [self.first, self.second, self.third]
            self.state.adbPath = "/usr/bin/true"
        }

        func startFirst() async throws {
            self.state.startSharing(with: self.first)
            let deadline = ContinuousClock.now + .seconds(3)
            while !self.state.isStreaming {
                guard ContinuousClock.now < deadline else { throw SharingError("启动超时") }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        func removeDefaults() {
            UserDefaults.standard.removePersistentDomain(forName: self.suite)
        }
    }
}
