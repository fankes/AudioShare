import AppKit
import SwiftUI

struct PageTabControl: NSViewRepresentable {
    @Binding var selection: AppState.Page

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: AppState.Page.allCases.map(\.title),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.selectPage(_:)),
        )
        control.segmentStyle = .rounded
        control.segmentDistribution = .fillEqually
        control.controlSize = .small
        control.setAccessibilityLabel(L10n.string("Pages"))
        control.setAccessibilityIdentifier("pagePicker")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = self.$selection
        control.selectedSegment = AppState.Page.allCases.firstIndex(of: self.selection) ?? -1
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSSegmentedControl,
        context _: Context,
    ) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: 24)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: self.$selection)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<AppState.Page>

        init(selection: Binding<AppState.Page>) {
            self.selection = selection
        }

        @objc func selectPage(_ control: NSSegmentedControl) {
            let pages = AppState.Page.allCases
            guard pages.indices.contains(control.selectedSegment) else { return }
            self.selection.wrappedValue = pages[control.selectedSegment]
        }
    }
}
