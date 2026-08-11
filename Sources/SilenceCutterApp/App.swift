import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Single-window utility: closing the window quits.
        true
    }
}

@main
struct SilenceCutterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        // Running via `swift run` there is no app bundle, so promote the
        // process to a regular foreground app or no window appears.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("SilenceCutter") {
            ContentView()
        }
        .defaultSize(width: 1240, height: 700)
    }
}
