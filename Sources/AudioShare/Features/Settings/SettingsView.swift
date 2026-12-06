import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = self.appState

        VStack(alignment: .leading, spacing: 16) {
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

            GroupBox("关于") {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("版本", value: "0.1.0 · 原生重写预览")
                    LabeledContent("许可证", value: "LGPL-3.0-or-later")
                    Text("旧版代码保留在 legacy，仅作实现参考，不随此应用打包。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 4)
    }
}
