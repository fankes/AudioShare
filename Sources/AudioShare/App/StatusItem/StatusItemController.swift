import AppKit
import Observation
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let appState: AppState
    private var isShutdown = false

    init(appState: AppState) {
        self.appState = appState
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
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .regular))
            button.image?.isTemplate = true
            button.toolTip = L10n.string("AudioShare · macOS Audio Sharing")
            button.target = self
            button.action = #selector(self.togglePopover)
        }
        self.observeAppearance()
    }

    private func observeAppearance() {
        guard !self.isShutdown else { return }
        let mode = withObservationTracking {
            self.appState.appearance
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeAppearance()
            }
        }

        let appearance: NSAppearance? = switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = appearance
        self.synchronizePopoverAppearance()
    }

    private func synchronizePopoverAppearance() {
        // Popover controls need vibrant appearances rather than the application's Aqua appearance.
        let appearance: NSAppearance? = switch self.appState.appearance {
        case .system: nil
        case .light: NSAppearance(named: .vibrantLight)
        case .dark: NSAppearance(named: .vibrantDark)
        }
        self.popover.appearance = appearance
        self.popover.contentViewController?.view.appearance = appearance
        self.popover.contentViewController?.view.window?.appearance = appearance
    }

    @objc private func togglePopover() {
        guard let button = self.statusItem.button else { return }
        if self.popover.isShown {
            self.popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            self.synchronizePopoverAppearance()
            self.popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            self.synchronizePopoverAppearance()
            self.popover.contentViewController?.view.window?.makeKey()
        }
    }

    func shutdown() {
        self.isShutdown = true
        self.popover.close()
        NSStatusBar.system.removeStatusItem(self.statusItem)
    }
}
