import AppKit
import SwiftUI

@main
struct SilenceCutterApp: App {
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
        .defaultSize(width: 900, height: 560)
    }
}
