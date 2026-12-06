import Foundation
import Observation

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
    var adbPath = UserDefaults.standard.string(forKey: "adbPath") ?? "" {
        didSet { UserDefaults.standard.set(self.adbPath, forKey: "adbPath") }
    }

    @ObservationIgnored private var session: SharingSession?
    @ObservationIgnored private var sharingTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var shuttingDown = false

    var isSharing: Bool {
        self.activeDeviceID != nil
    }

    var resolvedADBPath: String? {
        ADBClient.resolveExecutable(configuredPath: self.adbPath)?.path
    }

    var appearance: Appearance {
        didSet {
            UserDefaults.standard.set(self.appearance.rawValue, forKey: "appearance")
        }
    }

    func refreshDevices() {
        guard !self.isRefreshing, !self.shuttingDown else { return }
        self.isRefreshing = true
        self.deviceError = nil
        self.refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isRefreshing = false }
            do {
                guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
                    throw SharingError("未找到 ADB，请在设置中选择已安装的 adb 可执行文件")
                }
                let devices = try await ADBClient(executable: executable).devices()
                try Task.checkCancellation()
                self.devices = devices
            } catch is CancellationError {
                return
            } catch {
                self.deviceError = error.localizedDescription
            }
        }
    }

    func startSharing(with device: ADBDevice) {
        guard self.session == nil, device.isAvailable, !self.shuttingDown else { return }
        self.sharingError = nil
        guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
            self.sharingError = "未找到 ADB，请在设置中选择 adb"
            return
        }
        let session = SharingSession(device: device, adb: ADBClient(executable: executable)) { [weak self] message in
            guard let self else { return }
            self.sharingError = message
            self.stopSharing()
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
                if !(error is CancellationError), self.sharingError == nil {
                    self.sharingError = error.localizedDescription
                }
                await self.finishSession(session)
            }
        }
    }

    func stopSharing() {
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
        if !errors.isEmpty {
            let cleanup = "部分清理未完成：\n" + errors.joined(separator: "\n")
            self.sharingError = [self.sharingError, cleanup].compactMap(\.self).joined(separator: "\n")
        }
        self.session = nil
        self.activeDeviceID = nil
        self.isStopping = false
        self.isStreaming = false
        self.sharingStatus = ""
        self.sharingTask = nil
    }

    func shutdown() async {
        self.shuttingDown = true
        self.refreshTask?.cancel()
        self.sharingTask?.cancel()
        await self.sharingTask?.value
        if let session = self.session {
            await self.finishSession(session)
        }
    }

    init() {
        self.appearance = UserDefaults.standard.string(forKey: "appearance")
            .flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
