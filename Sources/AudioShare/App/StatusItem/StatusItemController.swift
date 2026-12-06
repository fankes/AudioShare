import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()

    init(appState: AppState) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        self.popover.behavior = .transient
        self.popover.contentSize = NSSize(width: 360, height: 400)
        self.popover.contentViewController = NSHostingController(
            rootView: MenuBarRootView().environment(appState),
        )

        if let button = self.statusItem.button {
            button.image = NSImage(
                systemSymbolName: "hifispeaker.fill",
                accessibilityDescription: "AudioShare",
            )
            button.image?.isTemplate = true
            button.toolTip = "AudioShare · macOS 音频共享"
            button.target = self
            button.action = #selector(self.togglePopover)
        }
    }

    @objc private func togglePopover() {
        guard let button = self.statusItem.button else { return }
        if self.popover.isShown {
            self.popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            self.popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            self.popover.contentViewController?.view.window?.makeKey()
        }
    }

    func shutdown() {
        self.popover.close()
        NSStatusBar.system.removeStatusItem(self.statusItem)
    }
}
