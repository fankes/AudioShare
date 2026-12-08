import AppKit
import SwiftUI

struct MenuBarRootView: View {
    @Environment(AppState.self) private var appState
    @State private var isQuitHovered = false

    var body: some View {
        @Bindable var appState = self.appState

        VStack(spacing: 12) {
            self.header

            PageTabControl(selection: $appState.page)
                .frame(height: 24)

            Group {
                switch self.appState.page {
                case .devices:
                    DevicesView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .scrollIndicators(.hidden)

            Divider()
            self.footer
        }
        .padding(16)
        .frame(width: 360, height: 400)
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
                Text(L10n.string("Bring Mac audio to Android"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var footer: some View {
        HStack {
            Text("0.1.0")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(
                        self.isQuitHovered ? Color(nsColor: .systemRed) : Color(nsColor: .secondaryLabelColor),
                    )
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .onHover { self.isQuitHovered = $0 }
            .help(L10n.string("Quit"))
            .keyboardShortcut("q")
            .accessibilityLabel(L10n.string("Quit"))
            .accessibilityIdentifier("quitButton")
        }
    }
}
