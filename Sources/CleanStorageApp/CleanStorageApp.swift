import AppKit
import CleanStorageUI
import SwiftUI

@main
struct CleanStorageApp: App {
    init() {
        applyAppIconIfAvailable()
    }

    var body: some Scene {
        WindowGroup("CleanStorage") {
            ContentView()
        }
        .defaultSize(width: 1100, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }

    private func applyAppIconIfAvailable() {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
            return
        }
        let devPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Packaging/AppIcon.icns")
        if let icon = NSImage(contentsOf: devPath) {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}
