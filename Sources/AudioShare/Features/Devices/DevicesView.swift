import SwiftUI

struct DevicesView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(self.appState.isSharing ? self.appState.sharingStatus : "Android 设备")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if self.appState.isSharing {
                    Button(self.appState.isStreaming ? "停止" : "取消") { self.appState.stopSharing() }
                        .disabled(self.appState.isStopping)
                        .font(.caption)
                }
                Button { self.appState.refreshDevices() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(self.appState.isRefreshing)
                .help("刷新设备")
                .accessibilityLabel("刷新设备")
            }
            if self.appState.isRefreshing, self.appState.devices.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        if let error = self.appState.deviceError {
                            self.errorMessage(error)
                        }
                        if let error = self.appState.sharingError {
                            self.errorMessage(error)
                        }
                        if self.appState.devices.isEmpty, self.appState.deviceError == nil {
                            VStack(spacing: 10) {
                                Image(systemName: "iphone.and.arrow.forward")
                                    .font(.system(size: 28))
                                    .accessibilityHidden(true)
                                Text("暂无设备").font(.headline)
                                Text("连接 Android 并允许 USB 调试，或使用已连接的无线 ADB 设备。")
                                    .font(.caption)
                                    .multilineTextAlignment(.center)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                        }
                        ForEach(self.appState.devices) { device in
                            self.deviceRow(device)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityIdentifier("devicesPage")
    }

    private func deviceRow(_ device: ADBDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "iphone")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).font(.subheadline).lineLimit(1)
                Text(device.serial).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if !device.isAvailable {
                    Text(device.statusTitle).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            if self.appState.activeDeviceID == device.id {
                Button(self.appState.isStreaming ? "停止" : "取消") { self.appState.stopSharing() }
                    .disabled(self.appState.isStopping)
            } else {
                Button("共享") { self.appState.startSharing(with: device) }
                    .disabled(!device.isAvailable || self.appState.isSharing)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func errorMessage(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}
