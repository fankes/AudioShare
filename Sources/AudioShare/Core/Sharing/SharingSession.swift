import Foundation
import OSLog

@MainActor
protocol SharingSessionProtocol: AnyObject {
    var id: UUID { get }
    var device: ADBDevice { get }
    func start(onStage: (String) -> Void) async throws
    func stop() async -> [String]
}

@MainActor
final class SharingSession: SharingSessionProtocol {
    let id = UUID()
    let device: ADBDevice
    private let adb: ADBClient
    private let playbackBufferMilliseconds: Int?
    private let boostSchedulingPriority: Bool
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private var socketName: String {
        "audioshare_\(self.token)"
    }

    private var remotePath: String {
        "/data/local/tmp/audioshare_\(self.token).jar"
    }

    private var transport: PCMTransport?
    private var capture: SystemAudioCapture?
    private var receiver: RunningProcess?
    private var receiverMonitor: Task<Void, Never>?
    private var schedulingTask: Task<Void, Never>?
    private var remoteFileAttempted = false
    private var reverseAttempted = false
    private var cleanupTask: Task<[String], Never>?
    private var stopping = false
    private let onFailure: @MainActor @Sendable (String) -> Void

    init(
        device: ADBDevice, adb: ADBClient, playbackBufferMilliseconds: Int? = nil,
        boostSchedulingPriority: Bool = false,
        onFailure: @escaping @MainActor @Sendable (String) -> Void,
    ) {
        self.device = device
        self.adb = adb
        self.playbackBufferMilliseconds = playbackBufferMilliseconds
        self.boostSchedulingPriority = boostSchedulingPriority
        self.onFailure = onFailure
    }

    func start(onStage: (String) -> Void) async throws {
        guard let jar = Bundle.main.url(forResource: "receiver", withExtension: "jar") else {
            throw SharingError(L10n.string("The Android receiver is missing. Rebuild using Scripts/build.sh."))
        }
        let failure: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self, !self.stopping else { return }
                self.onFailure(message)
            }
        }
        onStage(L10n.string("Waiting for system audio recording permission…"))
        let capture = SystemAudioCapture(onFailure: failure)
        self.capture = capture
        let filter = try await capture.prepare()
        try Task.checkCancellation()

        onStage(L10n.string("Establishing audio connection…"))
        let transport = PCMTransport(onFailure: failure)
        self.transport = transport
        let port = try await transport.start()
        try Task.checkCancellation()

        onStage(L10n.string("Sending Android receiver…"))
        self.remoteFileAttempted = true
        _ = try await self.adb.run(serial: self.device.serial, arguments: ["push", jar.path, self.remotePath])
        try Task.checkCancellation()
        self.reverseAttempted = true
        _ = try await self.adb.run(
            serial: self.device.serial,
            arguments: ["reverse", "localabstract:\(self.socketName)", "tcp:\(port)"],
        )
        try Task.checkCancellation()

        onStage(L10n.string("Starting Android player…"))
        let receiver = try self.adb.launchReceiver(
            serial: self.device.serial, remotePath: self.remotePath, socketName: self.socketName, token: self.token,
            playbackBufferMilliseconds: self.playbackBufferMilliseconds,
        )
        self.receiver = receiver
        self.monitorReceiver(receiver)
        try await transport.authenticate(token: self.token)
        try Task.checkCancellation()
        self.boostSchedulingIfEnabled(receiver)
        onStage(L10n.string("Starting system audio capture…"))
        try await capture.start(filter: filter, transport: transport)
        try Task.checkCancellation()
    }

    func stop() async -> [String] {
        if let task = self.cleanupTask {
            return await task.value
        }
        self.stopping = true
        self.schedulingTask?.cancel()
        self.transport?.close()
        self.transport = nil
        let task = Task { @MainActor in
            var errors: [String] = []
            await self.capture?.stop()
            await self.schedulingTask?.value
            self.capture = nil
            if let receiver = self.receiver {
                // EOF normally ends the remote receiver; the identity-checked kill is a fallback.
                let output = receiver.outputSnapshot()
                if let pid = Self.receiverPID(from: output) {
                    let command = "if [ -r /proc/\(pid)/cmdline ] && "
                        + "tr '\\000' ' ' < /proc/\(pid)/cmdline | grep -F -q -- '\(self.remotePath)'; "
                        + "then kill \(pid); fi"
                    do {
                        _ = try await self.adb.run(
                            serial: self.device.serial,
                            arguments: ["shell", command],
                            timeout: 3,
                        )
                    } catch { errors.append(L10n.string("Stop receiver: \(error.localizedDescription)")) }
                }
                await receiver.stop()
            }
            self.receiver = nil
            self.receiverMonitor?.cancel()
            self.receiverMonitor = nil
            if self.reverseAttempted {
                do {
                    _ = try await self.adb.run(
                        serial: self.device.serial,
                        arguments: ["reverse", "--remove", "localabstract:\(self.socketName)"], timeout: 3,
                    )
                } catch { errors.append(L10n.string("Remove audio tunnel: \(error.localizedDescription)")) }
            }
            if self.remoteFileAttempted {
                do {
                    _ = try await self.adb.run(
                        serial: self.device.serial, arguments: ["shell", "rm", "-f", self.remotePath], timeout: 3,
                    )
                } catch { errors.append(L10n.string("Remove receiver file: \(error.localizedDescription)")) }
            }
            return errors
        }
        self.cleanupTask = task
        return await task.value
    }

    private func boostSchedulingIfEnabled(_ receiver: RunningProcess) {
        guard self.boostSchedulingPriority, let pid = Self.receiverPID(from: receiver.outputSnapshot()) else { return }
        self.schedulingTask = Task {
            await self.adb.boostReceiverScheduling(
                serial: self.device.serial, pid: pid, remotePath: self.remotePath,
            )
        }
    }

    private func monitorReceiver(_ receiver: RunningProcess) {
        self.receiverMonitor = Task { [weak self] in
            do {
                let result = try await receiver.wait()
                guard let self, !self.stopping else { return }
                let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Latency")
                logger.error("receiverExitStatus=\(result.status)")
                self.onFailure(L10n.string("The Android player has exited"))
            } catch {
                guard let self, !self.stopping else { return }
                let logger = Logger(subsystem: "io.github.fankes.AudioShare", category: "Latency")
                logger.error("receiverWaitFailureCode=\((error as NSError).code)")
                self.onFailure(L10n.string("Android player exited: \(error.localizedDescription)"))
            }
        }
    }

    private static func receiverPID(from output: String) -> Int32? {
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("AUDIOSHARE_PID:"),
                  let pid = Int32(line.dropFirst("AUDIOSHARE_PID:".count)), pid > 1
            else { continue }
            return pid
        }
        return nil
    }
}
