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
            self.sharingError = L10n.string("ADB not found. Choose adb in Settings.")
            return
        }
        self.request = SharingRequest(device: device, adb: ADBClient(executable: executable))
        self.requestedDevice = device
        self.ensureTransitionRunner()
    }

    func cancelSharingRequest() {
        self.clearSharingRequest()
        if self.session == nil, !self.isStopping {
            self.sharingStatus = L10n.string("Sharing stopped")
        }
        self.wakeTransition()
    }

    func stopSharing() {
        self.clearSharingRequest()
        self.stoppedByUser = true
        self.sharingError = nil
        if self.session == nil, !self.isStopping {
            self.sharingStatus = L10n.string("Sharing stopped")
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
                self.sharingError = L10n
                    .string("Device unavailable. Check the connection and USB debugging authorization.")
                self.clearSharingRequest()
                return nil
            }
            return device
        } catch {
            guard self.request?.id == request.id, !task.isCancelled, !self.shuttingDown else { return nil }
            Self.logger.error("检查设备失败：\(error.localizedDescription, privacy: .private)")
            self.sharingError = L10n.string("Device check failed. Check the ADB connection.")
            self.clearSharingRequest()
            return nil
        }
    }

    private func installSession(device: ADBDevice, adb: ADBClient) {
        // The callback token is installed before startup; a late callback cannot target its replacement.
        let token = UUID()
        self.sessionCallbackID = token
        self.sharingPlaybackBufferMilliseconds = self.playbackBufferMilliseconds
        let session = self.sessionFactory(
            device, adb, self.requestedPlaybackBufferMilliseconds, self.boostSchedulingPriority,
        ) { [weak self] message in
            guard let self, self.sessionCallbackID == token else { return }
            self.sessionFailed(id: self.session?.id, message: message)
        }
        self.session = session
        self.stoppedByUser = false
        self.listQueryVersion += 1
        self.activeDeviceID = device.id
        self.isStreaming = false
        self.sharingStatus = L10n.string("Connecting…")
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
                self.sharingStatus = L10n.string("Sharing system audio")
            } catch {
                guard self.session?.id == session.id, !Task.isCancelled, !self.isStopping else { return }
                Self.logger.error("启动共享失败：\(error.localizedDescription, privacy: .private)")
                self.sharingError = L10n.string("Sharing failed. Check the connection and recording permission.")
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
        self.sharingError = self.isStreaming ? L10n.string("Connection lost. Reconnect to continue.") : L10n
            .string("Connection failed. Try again.")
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
        self.sharingStatus = L10n.string("Stopping…")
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
        self.sharingStatus = self.stoppedByUser ? L10n.string("Sharing stopped") : ""
        if !errors.isEmpty {
            self.clearSharingRequest()
            if self.stoppedByUser {
                self.sharingError = L10n.string("Could not stop sharing. Check the device connection and try again.")
            } else if switchingDevice, self.sharingError == nil {
                self.sharingError = L10n.string("Could not switch devices. Check the connection and try again.")
            }
        }
    }
}
