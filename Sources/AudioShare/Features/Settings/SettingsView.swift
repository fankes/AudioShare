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
                        Label("外观", systemImage: "circle.lefthalf.filled")
                    }
                    .accessibilityIdentifier("appearancePicker")
                    .padding(8)
                }

                GroupBox("播放缓冲") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(Int(displayedBuffer)) ms")
                                .monospacedDigit()
                            Spacer()
                            if self.appState.playbackBufferMilliseconds != PlaybackBuffer.defaultMilliseconds {
                                Button("恢复默认") { self.appState.restorePlaybackBuffer() }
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
                        .accessibilityLabel("播放缓冲毫秒")
                        .accessibilityIdentifier("playbackBufferSlider")
                        if self.appState.hasPendingPlaybackBufferChange {
                            Text("调整将在下一次共享时生效。")
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("pendingPlaybackBufferNotice")
                        }
                    }
                    .font(.caption)
                    .padding(4)
                }

                GroupBox("高级选项") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("提升调度优先级 (需 Root)", isOn: $appState.boostSchedulingPriority)
                            .toggleStyle(.checkbox)
                            .accessibilityIdentifier("boostSchedulingPriorityToggle")
                        Text("尝试将 Android 接收端加入 CPU 高优先级调度组，不改变绑核范围（可能和已安装的第三方调度不兼容）。失败时静默使用普通模式，调整将在下一次共享时生效。")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                    .padding(4)
                }

                GroupBox("ADB") {
                    HStack {
                        Text(self.appState.resolvedADBPath ?? "未找到 adb")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(self.appState.resolvedADBPath ?? self.appState.adbPath)
                        Spacer(minLength: 4)
                        Button("选择…") { self.chooseADB() }
                            .disabled(self.appState.isSharing)
                    }
                    .font(.caption)
                    .padding(4)
                }

                Button("屏幕与系统音频录制权限…") {
                    let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                    if let url = URL(string: address) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .font(.caption)
                .buttonStyle(.link)

                GroupBox("关于") {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("版本", value: "0.1.0")
                        LabeledContent("许可证", value: "LGPL-3.0-or-later")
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
        panel.title = "选择 adb 可执行文件"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            self.appState.adbPath = url.path
            self.appState.refreshDevices()
        }
    }
}
