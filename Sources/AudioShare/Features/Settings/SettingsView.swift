import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var playbackBufferDraft: Double?

    var body: some View {
        @Bindable var appState = self.appState
        let displayedBuffer = self.playbackBufferDraft ?? Double(self.appState.playbackBufferMilliseconds)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox {
                    Picker(selection: $appState.appearance) {
                        ForEach(AppState.Appearance.allCases) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    } label: {
                        Label(L10n.string("Appearance"), systemImage: "circle.lefthalf.filled")
                    }
                    .accessibilityIdentifier("appearancePicker")
                    .padding(8)
                }

                GroupBox(L10n.string("Playback Buffer")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(Int(displayedBuffer)) ms")
                                .monospacedDigit()
                            Spacer()
                            if self.appState.playbackBufferMilliseconds != PlaybackBuffer.defaultMilliseconds {
                                Button(L10n.string("Restore Default")) { self.appState.restorePlaybackBuffer() }
                                    .buttonStyle(.link)
                                    .accessibilityIdentifier("restorePlaybackBufferButton")
                            }
                        }
                        Slider(
                            value: Binding(
                                get: { self.playbackBufferDraft ?? Double(self.appState.playbackBufferMilliseconds) },
                                set: { value in
                                    if self.playbackBufferDraft != nil {
                                        self.playbackBufferDraft = value
                                    } else {
                                        self.appState.playbackBufferMilliseconds = Int(value)
                                    }
                                },
                            ),
                            in: Double(PlaybackBuffer.range.lowerBound) ... Double(PlaybackBuffer.range.upperBound),
                            step: Double(PlaybackBuffer.step),
                            onEditingChanged: { editing in
                                if editing {
                                    self.playbackBufferDraft = Double(self.appState.playbackBufferMilliseconds)
                                } else if let value = self.playbackBufferDraft {
                                    self.appState.playbackBufferMilliseconds = Int(value)
                                    self.playbackBufferDraft = nil
                                }
                            },
                        )
                        .accessibilityLabel(L10n.string("Playback buffer in milliseconds"))
                        .accessibilityIdentifier("playbackBufferSlider")
                        if self.appState.hasPendingPlaybackBufferChange {
                            Text(L10n.string("Changes take effect the next time you share."))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("pendingPlaybackBufferNotice")
                        }
                    }
                    .font(.caption)
                    .padding(4)
                }

                GroupBox(L10n.string("Advanced")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            L10n.string("Boost Scheduling Priority (Root Required)"),
                            isOn: $appState.boostSchedulingPriority,
                        )
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("boostSchedulingPriorityToggle")
                        Text(L10n.string("""
                        Attempts to move the Android receiver into a high-priority CPU scheduling group \
                        without changing CPU affinity (may be incompatible with installed third-party schedulers). \
                        Silently falls back to normal mode on failure. \
                        Changes take effect the next time you share.
                        """))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                    .padding(4)
                }

                GroupBox("ADB") {
                    HStack {
                        Text(self.appState.resolvedADBPath ?? L10n.string("adb not found"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(self.appState.resolvedADBPath ?? self.appState.adbPath)
                        Spacer(minLength: 4)
                        Button(L10n.string("Choose…")) { self.chooseADB() }
                            .disabled(self.appState.isSharing)
                    }
                    .font(.caption)
                    .padding(4)
                }

                Button(L10n.string("Screen & System Audio Recording Permission…")) {
                    let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                    if let url = URL(string: address) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .font(.caption)
                .buttonStyle(.link)

                GroupBox(L10n.string("About")) {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent(L10n.string("Version"), value: "0.1.0")
                        LabeledContent(L10n.string("License"), value: "LGPL-3.0-or-later")
                    }
                    .font(.caption)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 4)
        }
    }

    private func chooseADB() {
        let panel = NSOpenPanel()
        panel.title = L10n.string("Choose the adb executable")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            self.appState.adbPath = url.path
            self.appState.refreshDevices()
        }
    }
}
