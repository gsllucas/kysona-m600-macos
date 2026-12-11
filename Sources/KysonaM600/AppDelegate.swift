import AppKit
import KysonaCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let minimizedFlag = "--minimized"

    let model: AppModel?
    private let startupError: Error?
    private var window: NSWindow?
    private var startsInMenuBarOnly = false

    override init() {
        do {
            model = try AppModel()
            startupError = nil
        } catch {
            model = nil
            startupError = error
        }
        super.init()
    }

    static let autostartFlags = ["--enable-autostart": true, "--disable-autostart": false]

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let enabled = CommandLine.arguments.lazy.compactMap({ Self.autostartFlags[$0] }).first {
            exit(Self.configureAutostart(enabled))
        }
        startsInMenuBarOnly = LaunchContext.isLoginLaunch || CommandLine.arguments.contains(Self.minimizedFlag)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model else {
            NSAlert(error: startupError ?? CocoaError(.fileReadCorruptFile)).runModal()
            NSApp.terminate(nil)
            return
        }
        model.start()
        if startsInMenuBarOnly {
            NSApp.setActivationPolicy(.accessory)
        } else {
            showMainWindow()
        }
    }

    private static func configureAutostart(_ enabled: Bool) -> Int32 {
        do {
            try LoginItem.setEnabled(enabled)
            print("login item: \(LoginItem.state)")
            return 0
        } catch {
            FileHandle.standardError.write(Data("login item: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }

    func showMainWindow() {
        guard let model else { return }
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let hosting = NSHostingController(rootView: MainView().environment(model))
            let created = NSWindow(contentViewController: hosting)
            created.title = "Kysona M600"
            created.setContentSize(NSSize(width: 1040, height: 720))
            created.styleMask.insert([.resizable, .miniaturizable, .closable, .titled])
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.setFrameAutosaveName("KysonaMainWindow")
            created.center()
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

enum LaunchContext {
    /// Login items are opened with an 'oapp' Apple event whose keyAEPropData is keyAELaunchedAsLogInItem.
    static var isLoginLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
