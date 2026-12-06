import SwiftUI

struct DevicesView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("暂无设备")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("devicesPlaceholder")
    }
}
