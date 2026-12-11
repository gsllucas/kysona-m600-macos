import AppKit
import KysonaCore
import SwiftUI

/// Captures key presses and releases inside the app while active. Local monitors need
/// no Input Monitoring permission, and captured events are swallowed so they do not type.
@MainActor
final class KeyEventMonitor {
    private var monitor: Any?

    func start(_ handler: @escaping (KeyCode, KeyState) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            guard let key = KeyCodes.fromVirtualKeyCode(event.keyCode) else { return nil }
            switch event.type {
            case .keyDown:
                if !event.isARepeat { handler(key, .down) }
            case .keyUp:
                handler(key, .up)
            case .flagsChanged where key.name == "CapsLock":
                handler(key, .down)
                handler(key, .up)
            case .flagsChanged:
                if let pressed = KeyCodes.modifierIsPressed(virtualKeyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue) {
                    handler(key, pressed ? .down : .up)
                }
            default:
                break
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    var isActive: Bool { monitor != nil }
}

/// A pad that turns mouse button presses and releases made over it into firmware button masks.
struct ClickCapturePad: NSViewRepresentable {
    let onButton: (Int, KeyState) -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onButton = onButton
        return view
    }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.onButton = onButton
    }

    final class CaptureView: NSView {
        var onButton: ((Int, KeyState) -> Void)?

        override func mouseDown(with event: NSEvent) { send(event, .down) }
        override func mouseUp(with event: NSEvent) { send(event, .up) }
        override func rightMouseDown(with event: NSEvent) { send(event, .down) }
        override func rightMouseUp(with event: NSEvent) { send(event, .up) }
        override func otherMouseDown(with event: NSEvent) { send(event, .down) }
        override func otherMouseUp(with event: NSEvent) { send(event, .up) }
        override func menu(for event: NSEvent) -> NSMenu? { nil }

        private func send(_ event: NSEvent, _ state: KeyState) {
            if let mask = KeyCodes.mouseMask(buttonNumber: event.buttonNumber) {
                onButton?(mask, state)
            }
        }
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }
}

extension RGB {
    init(_ color: Color) {
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func channel(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(channel(resolved.redComponent), channel(resolved.greenComponent), channel(resolved.blueComponent))
    }
}

/// A picker over vendor combo items that tolerates a stored value missing from the list.
struct ComboPicker: View {
    let title: String
    let items: [ComboItem]
    let selection: Int
    let onSelect: (Int) -> Void

    var body: some View {
        Picker(title, selection: Binding(get: { items.contains { $0.value == selection } ? selection : (items.first?.value ?? 0) },
                                         set: onSelect)) {
            ForEach(items, id: \.value) { Text($0.text).tag($0.value) }
        }
    }
}
