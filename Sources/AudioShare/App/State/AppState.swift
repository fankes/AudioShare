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
            case .devices: "设备"
            case .settings: "设置"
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
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
    }

    var page = Page.devices
    var devices: [ADBDevice] = []
    var isRefreshing = false
    var deviceError: String?
    var sharingError: String?
    var activeDeviceID: String?
    var sharingStatus = ""
    var isStopping = false
    var isStreaming = false
    var adbPath: String {
        didSet { self.defaults.set(self.adbPath, forKey: "adbPath") }
    }

    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored private var session: SharingSession?
    @ObservationIgnored private var sharingTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var deviceMonitorTask: Task<Void, Never>?
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var shuttingDown = false
    @ObservationIgnored private var stoppedByUser = false
    private static let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Sharing")

    var isSharing: Bool {
        self.activeDeviceID != nil
    }

    var displayedDevices: [ADBDevice] {
        guard let activeID = self.activeDeviceID,
              !self.devices.contains(where: { $0.id == activeID }),
              let device = self.session?.device
        else { return self.devices }
        return self.devices + [device]
    }

    var resolvedADBPath: String? {
        ADBClient.resolveExecutable(configuredPath: self.adbPath)?.path
    }

    var appearance: Appearance {
        didSet {
            self.defaults.set(self.appearance.rawValue, forKey: "appearance")
        }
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
            self.deviceError = nil
            self.sharingError = nil
            if !self.isSharing {
                self.sharingStatus = ""
            }
        }
        guard !self.isRefreshing else {
            if source != .polling {
                self.refreshPending = true
            }
            return
        }
        self.isRefreshing = true
        self.refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRefreshing = false
                if self.refreshPending {
                    self.refreshPending = false
                    self.refreshDevices(source: .connectionFailure)
                }
            }
            do {
                guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
                    self.deviceError = "未找到 ADB，请在设置中选择"
                    return
                }
                let devices = try await ADBClient(executable: executable).devices()
                try Task.checkCancellation()
                self.updateDevices(devices)
            } catch is CancellationError {
                return
            } catch {
                Self.logger.error("刷新设备失败：\(error.localizedDescription, privacy: .private)")
                self.deviceError = "刷新失败，请检查 ADB 连接"
            }
        }
    }

    private func updateDevices(_ devices: [ADBDevice]) {
        self.devices = devices
        self.deviceError = nil
        guard let activeID = self.activeDeviceID, !self.isStopping else { return }
        let isConnected = devices.contains { $0.id == activeID && $0.isAvailable }
        if !isConnected {
            self.sharingError = "连接意外断开，请重新连接"
            self.beginStopping()
        }
    }

    func startSharing(with device: ADBDevice) {
        guard self.session == nil, device.isAvailable, !self.shuttingDown else { return }
        self.sharingError = nil
        self.stoppedByUser = false
        guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
            self.sharingError = "未找到 ADB，请在设置中选择 adb"
            return
        }
        let session = SharingSession(device: device, adb: ADBClient(executable: executable)) { [weak self] message in
            guard let self, !self.isStopping else { return }
            Self.logger.error("共享异常：\(message, privacy: .private)")
            self.sharingError = self.isStreaming ? "连接意外断开，请重新连接" : "连接失败，请重试"
            self.beginStopping()
            self.refreshDevices(source: .connectionFailure)
        }
        self.session = session
        self.activeDeviceID = device.id
        self.isStreaming = false
        self.sharingTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await session.start { self.sharingStatus = $0 }
                try Task.checkCancellation()
                guard self.session?.id == session.id else { return }
                self.isStreaming = true
                self.sharingStatus = "正在共享系统音频"
            } catch {
                if !(error is CancellationError), !Task.isCancelled, !self.isStopping, self.sharingError == nil {
                    Self.logger.error("启动共享失败：\(error.localizedDescription, privacy: .private)")
                    self.sharingError = "共享失败，请检查连接与录制权限"
                    self.refreshDevices(source: .connectionFailure)
                }
                await self.finishSession(session)
            }
        }
    }

    func stopSharing() {
        guard self.session != nil, !self.isStopping else { return }
        self.stoppedByUser = true
        self.sharingError = nil
        self.beginStopping()
    }

    private func beginStopping() {
        guard let session = self.session, !self.isStopping else { return }
        self.isStopping = true
        self.sharingStatus = "正在停止…"
        self.sharingTask?.cancel()
        let startup = self.sharingTask
        Task { [weak self] in
            await startup?.value
            await self?.finishSession(session)
        }
    }

    private func finishSession(_ session: SharingSession) async {
        guard self.session?.id == session.id else { return }
        self.isStopping = true
        let errors = await session.stop()
        guard self.session?.id == session.id else { return }
        for error in errors {
            Self.logger.error("会话清理失败：\(error, privacy: .private)")
        }
        self.session = nil
        self.activeDeviceID = nil
        self.isStopping = false
        self.isStreaming = false
        self.sharingStatus = self.stoppedByUser ? "已停止共享" : ""
        self.sharingTask = nil
    }

    func shutdown() async {
        self.shuttingDown = true
        self.deviceMonitorTask?.cancel()
        self.deviceMonitorTask = nil
        self.refreshPending = false
        self.refreshTask?.cancel()
        await self.refreshTask?.value
        self.sharingTask?.cancel()
        await self.sharingTask?.value
        if let session = self.session {
            await self.finishSession(session)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.adbPath = defaults.string(forKey: "adbPath") ?? ""
        self.appearance = defaults.string(forKey: "appearance")
            .flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
