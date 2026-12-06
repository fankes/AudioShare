import SwiftUI

struct DevicesView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("设备连接尚未接入")
                .font(.headline)

            Text("这是原生重写的第一版骨架。\n后续将在这里发现 Android 设备并共享系统音频。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Label("ADB 与音频服务尚未启用", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("devicesPlaceholder")
    }
}
