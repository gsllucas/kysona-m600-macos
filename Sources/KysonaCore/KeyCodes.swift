import Foundation

/// Keyboard/media codes understood by the mouse firmware: modifiers as a bit mask (type 0),
/// keyboard-page usages (type 1) and consumer-page usages split in two bytes (type 2).
public struct KeyCode: Equatable, Hashable {
    public let name: String
    public let type: Int
    public let code: Int

    public var value: (UInt8, UInt8) { (UInt8(code & 0xFF), UInt8((code >> 8) & 0xFF)) }
}

public enum KeyCodes {
    private static func key(_ name: String, _ code: Int) -> KeyCode { KeyCode(name: name, type: ActionType.keyboard, code: code) }
    private static func modifier(_ name: String, _ mask: Int) -> KeyCode { KeyCode(name: name, type: ActionType.modifier, code: mask) }
    private static func media(_ name: String, _ usage: Int) -> KeyCode { KeyCode(name: name, type: ActionType.media, code: usage) }

    public static let all: [KeyCode] = {
        let letters = (0 ..< 26).map { key(String(UnicodeScalar(UInt8(65 + $0))), 0x04 + $0) }
        let digits = (0 ..< 10).map { key(String(($0 + 1) % 10), 0x1E + $0) }
        let functionKeys = (1 ... 12).map { key("F\($0)", 0x3A + $0 - 1) }
        let keypadDigits = (0 ..< 10).map { key("Num\(($0 + 1) % 10)", 0x59 + $0) }
        return [key("Esc", 0x29)] + functionKeys + [key("`", 0x35)] + digits + [
            key("-", 0x2D), key("=", 0x2E), key("Backspace", 0x2A), key("Tab", 0x2B),
        ] + letters + [
            key("[", 0x2F), key("]", 0x30), key("\\", 0x31), key("CapsLock", 0x39), key(";", 0x33),
            key("'", 0x34), key("Enter", 0x28), key(",", 0x36), key(".", 0x37), key("/", 0x38),
            key("Space", 0x2C), key("Apps", 0x65), key("PrintScreen", 0x46), key("ScrollLock", 0x47),
            key("Pause", 0x48), key("Insert", 0x49), key("Home", 0x4A), key("PageUp", 0x4B),
            key("Del", 0x4C), key("End", 0x4D), key("PageDn", 0x4E), key("→", 0x4F), key("←", 0x50),
            key("↓", 0x51), key("↑", 0x52), key("NumLock", 0x53), key("Num/", 0x54), key("Num*", 0x55),
            key("Num-", 0x56), key("Num+", 0x57), key("NumEnter", 0x58),
        ] + keypadDigits + [
            key("Num.", 0x63), key("Num=", 0x67), key("K45 (<>)", 0x64), key("K42 (#)", 0x32),
            key("K107", 0x85), key("K56 (ろ)", 0x87), key("Kana", 0x88), key("Yen", 0x89),
            key("Henkan", 0x8A), key("Muhenkan", 0x8B), key("Hangul", 0x90), key("Hanja", 0x91),
            modifier("LCtrl", 0x01), modifier("LShift", 0x02), modifier("LAlt", 0x04), modifier("LWin", 0x08),
            modifier("RCtrl", 0x10), modifier("RShift", 0x20), modifier("RAlt", 0x40), modifier("RWin", 0x80),
            media("BrowserHome", 0x223), media("BrowserSearch", 0x221), media("Calc", 0x192),
            media("Email", 0x18A), media("Media", 0x183), media("Computer", 0x194), media("Favorite", 0x22A),
            media("BrowserBack", 0x224), media("BrowserForward", 0x225), media("BrowserRefresh", 0x227),
            media("BrowserStop", 0x226), media("Mute", 0xE2), media("Vol-", 0xEA), media("Vol+", 0xE9),
            media("Stop", 0xB7), media("Play", 0xCD), media("Prev", 0xB6), media("Next", 0xB5),
        ]
    }()

    private static let byCode: [Int: [Int: KeyCode]] = Dictionary(grouping: all, by: \.type)
        .mapValues { Dictionary($0.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first }) }
    private static let byName: [String: KeyCode] = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

    public static func named(_ name: String) -> KeyCode? { byName[name] }

    public static func code(type: Int, code: Int) -> KeyCode? { byCode[type]?[code] }

    // MARK: macOS virtual key codes (Carbon kVK_*)

    private static let virtualKeyNames: [UInt16: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0A: "K45 (<>)", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R",
        0x10: "Y", 0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5",
        0x18: "=", 0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O",
        0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P", 0x24: "Enter", 0x25: "L", 0x26: "J", 0x27: "'",
        0x28: "K", 0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".",
        0x30: "Tab", 0x31: "Space", 0x32: "`", 0x33: "Backspace", 0x35: "Esc",
        0x36: "RWin", 0x37: "LWin", 0x38: "LShift", 0x39: "CapsLock", 0x3A: "LAlt", 0x3B: "LCtrl",
        0x3C: "RShift", 0x3D: "RAlt", 0x3E: "RCtrl",
        0x41: "Num.", 0x43: "Num*", 0x45: "Num+", 0x47: "NumLock", 0x48: "Vol+", 0x49: "Vol-",
        0x4A: "Mute", 0x4B: "Num/", 0x4C: "NumEnter", 0x4E: "Num-", 0x51: "Num=",
        0x52: "Num0", 0x53: "Num1", 0x54: "Num2", 0x55: "Num3", 0x56: "Num4", 0x57: "Num5",
        0x58: "Num6", 0x59: "Num7", 0x5B: "Num8", 0x5C: "Num9", 0x5D: "Yen", 0x5E: "K56 (ろ)",
        0x60: "F5", 0x61: "F6", 0x62: "F7", 0x63: "F3", 0x64: "F8", 0x65: "F9", 0x66: "Muhenkan",
        0x67: "F11", 0x68: "Kana", 0x69: "PrintScreen", 0x6B: "ScrollLock", 0x6D: "F10",
        0x6E: "Apps", 0x6F: "F12", 0x71: "Pause", 0x72: "Insert", 0x73: "Home", 0x74: "PageUp",
        0x75: "Del", 0x76: "F4", 0x77: "End", 0x78: "F2", 0x79: "PageDn", 0x7A: "F1",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
    ]

    /// Device-dependent modifier bits of NSEvent.modifierFlags (IOLLEvent.h NX_DEVICE*KEYMASK).
    private static let modifierDeviceMasks: [UInt16: UInt] = [
        0x3B: 0x0001, 0x38: 0x0002, 0x3C: 0x0004, 0x37: 0x0008,
        0x36: 0x0010, 0x3A: 0x0020, 0x3D: 0x0040, 0x3E: 0x2000,
    ]

    public static func fromVirtualKeyCode(_ keyCode: UInt16) -> KeyCode? {
        virtualKeyNames[keyCode].flatMap(named)
    }

    /// Whether a flagsChanged event for this modifier key is a press (true) or a release (false).
    public static func modifierIsPressed(virtualKeyCode: UInt16, modifierFlags: UInt) -> Bool? {
        modifierDeviceMasks[virtualKeyCode].map { modifierFlags & $0 != 0 }
    }

    // MARK: Mouse buttons

    public static let mouseButtons: [(name: String, mask: Int)] = [
        ("Left", 0x01), ("Right", 0x02), ("Middle", 0x04), ("Back", 0x08), ("Forward", 0x10),
    ]

    /// NSEvent.buttonNumber to the firmware mouse button mask.
    public static func mouseMask(buttonNumber: Int) -> Int? {
        [0: 0x01, 1: 0x02, 2: 0x04, 3: 0x08, 4: 0x10][buttonNumber]
    }

    public static func mouseButtonName(_ mask: Int) -> String {
        mouseButtons.first { $0.mask == mask }?.name ?? String(format: "Mouse 0x%02X", mask)
    }

    public static func describe(type: Int, value: (UInt8, UInt8)) -> String {
        if type == ActionType.mouse {
            return mouseButtonName(Int(value.0))
        }
        if type == ActionType.moveXY {
            return "Move X:\(Int(Int8(bitPattern: value.0))) Y:\(Int(Int8(bitPattern: value.1)))"
        }
        let code = type == ActionType.media ? Int(value.0) | (Int(value.1) << 8) : Int(value.0)
        return self.code(type: type, code: code)?.name ?? String(format: "0x%02X", code)
    }
}
