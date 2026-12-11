import AppKit
import SwiftUI

@main
struct KysonaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            if let model = appDelegate.model {
                MenuBarContent(openWindow: appDelegate.showMainWindow)
                    .environment(model)
            }
        } label: {
            MenuBarLabel(model: appDelegate.model)
        }
    }
}
