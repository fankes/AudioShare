import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class AppState {
    enum Page: String, CaseIterable, Identifiable {
        case devices
        case settings

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .devices: L10n.string("Devices")
            case .settings: L10n.string("Settings")
            }
        }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system
        case light
        case dark

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .system: L10n.string("System")
            case .light: L10n.string("Light")
            case .dark: L10n.string("Dark")
            }
        }
    }

    typealias DeviceLoader = @MainActor @Sendable (ADBClient) async throws -> [ADBDevice]
    typealias SessionFactory = @MainActor (
        ADBDevice, ADBClient, Int?, Bool, @escaping @MainActor @Sendable (String) -> Void,
    ) -> any SharingSessionProtocol

    var page = Page.devices
    var devices: [ADBDevice] = []
    var isRefreshing = false
    var isManualRefreshing = false
    var deviceError: String?
    var sharingError: String?
    var activeDeviceID: String?
    var requestedDevice: ADBDevice?
    var sharingStatus = ""
    var isStopping = false
    var isStreaming = false
    var adbPath: String {
        didSet { self.defaults.set(self.adbPath, forKey: "adbPath") }
    }

    var boostSchedulingPriority: Bool {
        didSet { self.defaults.set(self.boostSchedulingPriority, forKey: "boostSchedulingPriority") }
    }

    var sharingPlaybackBufferMilliseconds: Int?

    var hasPendingPlaybackBufferChange: Bool {
        guard self.activeDeviceID != nil, !self.isStopping,
              let applied = self.sharingPlaybackBufferMilliseconds else { return false }
        return self.playbackBufferMilliseconds != applied
    }

    var playbackBufferMilliseconds: Int {
        didSet {
            let normalized = PlaybackBuffer.normalized(self.playbackBufferMilliseconds)
            if self.playbackBufferMilliseconds != normalized {
                self.playbackBufferMilliseconds = normalized
            }
            self.defaults.set(normalized, forKey: "playbackBufferMilliseconds")
        }
    }

    var requestedPlaybackBufferMilliseconds: Int? {
        self.playbackBufferMilliseconds
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let deviceLoader: DeviceLoader
    @ObservationIgnored let sessionFactory: SessionFactory
    @ObservationIgnored var session: (any SharingSessionProtocol)?
    @ObservationIgnored var sessionCallbackID: UUID?
    @ObservationIgnored var transitionTask: Task<Void, Never>?
    @ObservationIgnored var checkTask: Task<[ADBDevice], Error>?
    @ObservationIgnored var startupTask: Task<Void, Never>?
    @ObservationIgnored var transitionWake: CheckedContinuation<Void, Never>?
    @ObservationIgnored var request: SharingRequest?
    @ObservationIgnored var stopRequested = false
    @ObservationIgnored var stoppedByUser = false
    @ObservationIgnored var shuttingDown = false
    @ObservationIgnored var listQueryVersion = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var deviceMonitorTask: Task<Void, Never>?
    @ObservationIgnored private var refreshPending = false
    static let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Sharing")

    var isSharing: Bool {
        self.activeDeviceID != nil || self.requestedDevice != nil || self.isStopping
    }

    var displayedDevices: [ADBDevice] {
        var devices = self.devices
        let activeDevice = self.activeDeviceID == nil ? nil : self.session?.device
        let retained = [activeDevice, self.requestedDevice].compactMap(\.self)
        for device in retained where !devices.contains(where: { $0.id == device.id }) {
            devices.append(device)
        }
        return devices
    }

    var resolvedADBPath: String? {
        ADBClient.resolveExecutable(configuredPath: self.adbPath)?.path
    }

    var appearance: Appearance {
        didSet { self.defaults.set(self.appearance.rawValue, forKey: "appearance") }
    }

    enum DeviceRefreshSource {
        case manual
        case polling
        case connectionFailure
    }

    func startDeviceMonitoring(interval: Duration = .seconds(3)) {
        guard self.deviceMonitorTask == nil, !self.shuttingDown else { return }
        self.refreshDevices(source: .polling)
        self.deviceMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !self.shuttingDown else { return }
                self.refreshDevices(source: .polling)
            }
        }
    }

    func refreshDevices(source: DeviceRefreshSource = .manual) {
        guard !self.shuttingDown else { return }
        if source == .manual {
            self.clearRefreshNotices()
            self.isManualRefreshing = true
        }
        guard !self.isRefreshing else {
            if source != .polling {
                self.refreshPending = true
                self.listQueryVersion += 1
            }
            return
        }
        self.isRefreshing = true
        self.listQueryVersion += 1
        let version = self.listQueryVersion
        self.refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRefreshing = false
                if self.refreshPending {
                    self.refreshPending = false
                    self.refreshDevices(source: .connectionFailure)
                } else {
                    self.isManualRefreshing = false
                }
            }
            do {
                guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
                    self.deviceError = L10n.string("ADB not found. Choose it in Settings.")
                    return
                }
                let devices = try await self.deviceLoader(ADBClient(executable: executable))
                try Task.checkCancellation()
                self.publishDevices(devices, version: version)
            } catch is CancellationError {
                return
            } catch {
                guard self.listQueryVersion == version else { return }
                Self.logger.error("刷新设备失败：\(error.localizedDescription, privacy: .private)")
                self.deviceError = L10n.string("Refresh failed. Check the ADB connection.")
            }
        }
    }

    private func clearRefreshNotices() {
        self.deviceError = nil
        self.sharingError = nil
        if !self.isSharing {
            self.sharingStatus = ""
        }
    }

    @discardableResult
    func publishDevices(_ devices: [ADBDevice], version: Int) -> Bool {
        guard self.listQueryVersion == version, !self.shuttingDown else { return false }
        self.devices = devices
        self.deviceError = nil
        return true
    }

    func shutdown() async {
        self.shuttingDown = true
        self.deviceMonitorTask?.cancel()
        self.deviceMonitorTask = nil
        self.refreshPending = false
        self.refreshTask?.cancel()
        self.clearSharingRequest()
        self.startupTask?.cancel()
        self.stopRequested = true
        self.ensureTransitionRunner()
        await self.transitionTask?.value
        await self.refreshTask?.value
    }

    init(
        defaults: UserDefaults = .standard,
        deviceLoader: @escaping DeviceLoader = { try await $0.devices() },
        sessionFactory: @escaping SessionFactory = {
            SharingSession(
                device: $0, adb: $1, playbackBufferMilliseconds: $2,
                boostSchedulingPriority: $3, onFailure: $4,
            )
        },
    ) {
        self.defaults = defaults
        self.deviceLoader = deviceLoader
        self.sessionFactory = sessionFactory
        self.adbPath = defaults.string(forKey: "adbPath") ?? ""
        self.boostSchedulingPriority = defaults.bool(forKey: "boostSchedulingPriority")
        self.playbackBufferMilliseconds = PlaybackBuffer.normalized(
            defaults.object(forKey: "playbackBufferMilliseconds") as? Int ?? PlaybackBuffer.defaultMilliseconds,
        )
        self.appearance = defaults.string(forKey: "appearance")
            .flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
