import AppKit
import SwiftUI

struct MenuBarRootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = self.appState

        VStack(spacing: 12) {
            self.header

            Picker("页面", selection: $appState.page) {
                ForEach(AppState.Page.allCases) { page in
                    Text(page.title).tag(page)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("pagePicker")

            Group {
                switch self.appState.page {
                case .devices:
                    DevicesView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            self.footer
        }
        .padding(16)
        .frame(width: 360, height: 400)
        .background(.background)
        .preferredColorScheme(self.appState.appearance.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "hifispeaker.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text("AudioShare")
                    .font(.headline)
                Text("将 Mac 的声音带到 Android")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("开发中")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.quaternary, in: Capsule())
        }
    }

    private var footer: some View {
        HStack {
            Text("原生 macOS · 预览版")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("退出") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .keyboardShortcut("q")
            .accessibilityIdentifier("quitButton")
        }
    }
}
