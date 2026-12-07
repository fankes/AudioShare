import Foundation
import OSLog

extension AppState {
    struct SharingRequest {
        let id = UUID()
        let device: ADBDevice
        let adb: ADBClient
    }

    func startSharing(with device: ADBDevice) {
        guard !self.shuttingDown else { return }
        self.clearSharingRequest()
        self.sharingError = nil
        guard let executable = ADBClient.resolveExecutable(configuredPath: self.adbPath) else {
            self.sharingError = "未找到 ADB，请在设置中选择 adb"
            return
        }
        self.request = SharingRequest(device: device, adb: ADBClient(executable: executable))
        self.requestedDevice = device
        self.ensureTransitionRunner()
    }

    func cancelSharingRequest() {
        self.clearSharingRequest()
        if self.session == nil, !self.isStopping {
            self.sharingStatus = "已停止共享"
        }
        self.wakeTransition()
    }

    func stopSharing() {
        self.clearSharingRequest()
        self.stoppedByUser = true
        self.sharingError = nil
        if self.session == nil, !self.isStopping {
            self.sharingStatus = "已停止共享"
        }
        self.stopRequested = true
        self.startupTask?.cancel()
        self.ensureTransitionRunner()
    }

    func clearSharingRequest() {
        self.request = nil
        self.requestedDevice = nil
        self.checkTask?.cancel()
    }

    func wakeTransition() {
        self.transitionWake?.resume()
        self.transitionWake = nil
    }

    func ensureTransitionRunner() {
        self.wakeTransition()
        guard self.transitionTask == nil else { return }
        self.transitionTask = Task { await self.runTransitions() }
    }

    private func runTransitions() async {
        defer { self.transitionTask = nil }
        while true {
            if self.stopRequested {
                self.stopRequested = false
                await self.finishSession()
                continue
            }
            if let request = self.request, !self.shuttingDown {
                await self.performSharingRequest(request)
                continue
            }
            guard self.startupTask != nil else { return }
            await withCheckedContinuation { self.transitionWake = $0 }
        }
    }

    private func performSharingRequest(_ request: SharingRequest) async {
        guard let device = await self.checkTarget(request), self.request?.id == request.id else { return }
        if self.session?.device.id == device.id, !self.isStopping {
            self.clearSharingRequest()
            return
        }
        await self.finishSession()
        guard self.request?.id == request.id, !self.stopRequested, !self.shuttingDown else { return }
        self.clearSharingRequest()
        self.installSession(device: device, adb: request.adb)
    }

    private func checkTarget(_ request: SharingRequest) async -> ADBDevice? {
        self.listQueryVersion += 1
        let version = self.listQueryVersion
        let task = Task { try await self.deviceLoader(request.adb) }
        self.checkTask = task
        defer { self.checkTask = nil }
        do {
            let devices = try await task.value
            guard self.request?.id == request.id, !task.isCancelled, !self.shuttingDown, self.publishDevices(
                devices,
                version: version,
            ) else { return nil }
            guard let device = devices.first(where: { $0.id == request.device.id && $0.isAvailable }) else {
                self.sharingError = "设备不可用，请检查连接与 USB 调试授权"
                self.clearSharingRequest()
                return nil
            }
            return device
        } catch {
            guard self.request?.id == request.id, !task.isCancelled, !self.shuttingDown else { return nil }
            Self.logger.error("检查设备失败：\(error.localizedDescription, privacy: .private)")
            self.sharingError = "检查设备失败，请检查 ADB 连接"
            self.clearSharingRequest()
            return nil
        }
    }

    private func installSession(device: ADBDevice, adb: ADBClient) {
        // The callback token is installed before startup; a late callback cannot target its replacement.
        let token = UUID()
        self.sessionCallbackID = token
        let session = self
            .sessionFactory(device, adb, self.requestedPlaybackBufferMilliseconds) { [weak self] message in
                guard let self, self.sessionCallbackID == token else { return }
                self.sessionFailed(id: self.session?.id, message: message)
            }
        self.session = session
        self.stoppedByUser = false
        self.listQueryVersion += 1
        self.activeDeviceID = device.id
        self.isStreaming = false
        self.sharingStatus = "正在连接…"
        let startingBuffer = self.requestedPlaybackBufferMilliseconds
        self.startupTask = Task {
            defer {
                self.startupTask = nil
                self.wakeTransition()
            }
            do {
                try await session.start {
                    guard self.session?.id == session.id, !self.isStopping, !Task.isCancelled else { return }
                    self.sharingStatus = $0
                }
                try Task.checkCancellation()
                guard self.session?.id == session.id, !self.isStopping else { return }
                self.isStreaming = true
                self.sharingStatus = "正在共享系统音频"
                if self.requestedPlaybackBufferMilliseconds != startingBuffer {
                    self.applyPlaybackBuffer()
                }
            } catch {
                guard self.session?.id == session.id, !Task.isCancelled, !self.isStopping else { return }
                Self.logger.error("启动共享失败：\(error.localizedDescription, privacy: .private)")
                self.sharingError = "共享失败，请检查连接与录制权限"
                self.stopRequested = true
                self.refreshDevices(source: .connectionFailure)
            }
        }
    }

    func sessionFailed(id: UUID?, message: String) {
        guard let id, self.session?.id == id, !self.isStopping, !self.stopRequested, !self.shuttingDown else {
            return
        }
        Self.logger.error("共享异常：\(message, privacy: .private)")
        self.sharingError = self.isStreaming ? "连接丢失，请重新连接" : "连接失败，请重试"
        self.stopRequested = true
        self.startupTask?.cancel()
        self.checkTask?.cancel()
        self.ensureTransitionRunner()
        self.refreshDevices(source: .connectionFailure)
    }

    private func finishSession() async {
        guard let session = self.session else { return }
        let switchingDevice = self.request != nil
        self.listQueryVersion += 1
        self.isStopping = true
        self.bufferUpdateTask?.cancel()
        self.bufferUpdateTask = nil
        self.sharingStatus = "正在停止…"
        self.startupTask?.cancel()
        await self.startupTask?.value
        let errors = await session.stop()
        for error in errors {
            Self.logger.error("会话清理失败：\(error, privacy: .private)")
        }
        self.sessionCallbackID = nil
        self.session = nil
        self.activeDeviceID = nil
        self.isStopping = false
        self.isStreaming = false
        self.sharingStatus = self.stoppedByUser ? "已停止共享" : ""
        if !errors.isEmpty {
            self.clearSharingRequest()
            if self.stoppedByUser {
                self.sharingError = "停止共享失败，请检查设备连接后重试"
            } else if switchingDevice, self.sharingError == nil {
                self.sharingError = "切换设备失败，请检查设备连接后重试"
            }
        }
    }
}
