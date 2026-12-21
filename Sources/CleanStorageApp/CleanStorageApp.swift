import CleanStorageUI
import SwiftUI

@main
struct CleanStorageApp: App {
    var body: some Scene {
        WindowGroup("CleanStorage") {
            ContentView()
        }
        .defaultSize(width: 1100, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
