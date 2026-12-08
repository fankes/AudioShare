import SwiftUI

struct DevicesView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let error = self.appState.sharingError ?? self.appState.deviceError
        let status = self.appState.sharingStatus.isEmpty ? L10n.string("Android Devices") : self.appState.sharingStatus

        VStack(spacing: 10) {
            HStack {
                Text(error ?? status)
                    .font(.caption)
                    .foregroundStyle(error == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
                Spacer()
                Button { self.appState.refreshDevices() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(self.appState.isManualRefreshing)
                .help(L10n.string("Refresh Devices"))
                .accessibilityLabel(L10n.string("Refresh Devices"))
            }
            if self.appState.isManualRefreshing, self.appState.displayedDevices.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if self.appState.displayedDevices.isEmpty, self.appState.deviceError == nil {
                self.emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(self.appState.displayedDevices) { device in
                            self.deviceRow(device)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollClipDisabled()
            }
        }
        .accessibilityIdentifier("devicesPage")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 28))
                .accessibilityHidden(true)
            Text(L10n.string("No Devices")).font(.headline)
            Text(L10n
                .string(
                    "Connect an Android device and allow USB debugging, or use an established wireless ADB connection.",
                ))
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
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
                Button(self.appState.isStreaming ? L10n.string("Stop") : L10n.string("Cancel")) {
                    self.appState.stopSharing()
                }
                .disabled(self.appState.isStopping)
            } else if self.appState.requestedDevice?.id == device.id {
                Button(L10n.string("Cancel")) { self.appState.cancelSharingRequest() }
            } else {
                Button(L10n.string("Share")) { self.appState.startSharing(with: device) }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if self.appState.activeDeviceID == device.id, self.appState.isStreaming, !self.appState.isStopping {
                DeviceSharingBorder()
            }
        }
    }
}
