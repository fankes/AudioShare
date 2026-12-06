import AppKit
import SwiftUI

@main
struct AudioShareApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController?
    private var appState: AppState?
    private var terminating = false

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let appState = AppState()
        self.appState = appState
        self.statusItemController = StatusItemController(appState: appState)
        appState.startDeviceMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard !self.terminating else { return .terminateLater }
        self.terminating = true
        Task { @MainActor in
            await self.appState?.shutdown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_: Notification) {
        self.statusItemController?.shutdown()
    }
}
