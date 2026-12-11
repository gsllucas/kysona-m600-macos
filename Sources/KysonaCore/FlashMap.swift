import Foundation

/// Model of the mouse configuration flash (6912 bytes).
///
/// Every stored field is followed by a checksum byte. Decoding mirrors the vendor
/// parser: a field with a bad checksum falls back to the firmware default. Encoding
/// produces one entry per field, keyed by flash address, so only changed fields are written.
public enum FlashLayout {
    public static let size = 0x1B00
    public static let configRegionSize = 0xC0
    public static let keyCount = 16
    public static let dpiStageCount = 8
    public static let maxShortcutActions = 6
    public static let maxMacroActions = 70
    public static let minMacroActions = 2
    public static let maxMacroName = 30
    public static let maxMacroDelayMs = 0xFFFF

    public static let reportRate = 0x00
    public static let currentDpi = 0x04
    public static let dpiStages = 0x0C
    public static let dpiColors = 0x2C
    public static let dpiLed = 0x4C
    public static let dpiLedSize = 8
    public static let keys = 0x60
    public static let ledBar = 0xA0
    public static let ledBarSize = 9
    public static let shortcuts = 0x100
    public static let shortcutSlotSize = 0x20
    public static let macros = 0x300
    public static let macroSlotSize = 0x180
    public static let macroActionsOffset = 0x20
    public static let macroCountOffset = 0x1F

    public static func shortcutAddress(_ index: Int) -> Int { shortcuts + index * shortcutSlotSize }
    public static func macroAddress(_ index: Int) -> Int { macros + index * macroSlotSize }
    public static func keyAddress(_ index: Int) -> Int { keys + index * 4 }
    public static var keyRegion: Range<Int> { keys ..< keys + keyCount * 4 }
}

public enum KeyState: Int, Codable {
    case down = 0
    case up = 1
    case none = 2

    init(encoded: UInt8) {
        switch encoded & 0xC0 {
        case 0x80: self = .down
        case 0x40: self = .up
        default: self = .none
        }
    }

    var encoded: UInt8 {
        switch self {
        case .down: return 0x80
        case .up: return 0x40
        case .none: return 0x00
        }
    }
}

public enum KeyType {
    public static let disabled = 0x00
    public static let mouse = 0x01
    public static let dpi = 0x02
    public static let horizontalScroll = 0x03
    public static let fire = 0x04
    public static let shortcut = 0x05
    public static let macro = 0x06
    public static let reportRate = 0x07
    public static let light = 0x08
    public static let profile = 0x09
    public static let dpiLock = 0x0A
    public static let verticalScroll = 0x0B

    public static let all: Set<Int> = Set(0x00 ... 0x0B)
}

public enum ActionType {
    public static let modifier = 0
    public static let keyboard = 1
    public static let media = 2
    public static let power = 3
    public static let mouse = 4
    public static let moveXY = 5

    public static let all: Set<Int> = Set(0 ... 5)
}

public struct RGB: Equatable, Hashable, Codable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = RGB(0xFF, 0xFF, 0xFF)
    var bytes: [UInt8] { [red, green, blue] }
}

public struct MouseConfig: Equatable {
    public var reportRate = 1
    public var stageCount = 6
    public var currentStage = 2
    public var xSpindown = 0
    public var ySpindown = 0
    public var liftOffDistance = 0
    public var debounceMs = 8
    public var motionSync = true
    public var ledOffTime = 6
    public var angleSnapping = false
    public var rippleControl = false
    public var ledOffWhenMoving = false
    public var peakPerformance = false
    public var peakPerformanceTime = 6
    public var sensorMode = 0

    public init() {}
}

public struct DpiStage: Equatable {
    public var raw: UInt8 = 0xFF
    public var rawY: UInt8 = 0xFF
    public var extension_: UInt8 = 0
    public var color: RGB = .white

    public init(raw: UInt8 = 0xFF, rawY: UInt8 = 0xFF, extension_: UInt8 = 0, color: RGB = .white) {
        self.raw = raw
        self.rawY = rawY
        self.extension_ = extension_
        self.color = color
    }
}

public struct DpiLed: Equatable {
    public var mode = 2
    public var brightness = 0x80
    public var speed = 3
    public var enabled = 1

    public init() {}
}

public struct LedBar: Equatable {
    public var mode: UInt8 = 1
    public var color: RGB = .white
    public var speed: UInt8 = 8
    public var brightness: UInt8 = 9
    public var enabled: UInt8 = 1

    public init() {}
}

public struct KeyFunction: Equatable, Hashable {
    public var type: Int
    public var param1: Int
    public var param2: Int

    public init(_ type: Int = KeyType.disabled, _ param1: Int = 0, _ param2: Int = 0) {
        self.type = type
        self.param1 = param1
        self.param2 = param2
    }
}

public struct Action: Equatable, Hashable {
    public var state: KeyState
    public var type: Int
    public var value: (UInt8, UInt8)
    public var delayMs: Int

    public init(_ state: KeyState, _ type: Int, _ value: (UInt8, UInt8), delayMs: Int = 0) {
        self.state = state
        self.type = type
        self.value = value
        self.delayMs = delayMs
    }

    public static func == (lhs: Action, rhs: Action) -> Bool {
        lhs.state == rhs.state && lhs.type == rhs.type && lhs.value == rhs.value && lhs.delayMs == rhs.delayMs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(state)
        hasher.combine(type)
        hasher.combine(value.0)
        hasher.combine(value.1)
        hasher.combine(delayMs)
    }
}

public struct Shortcut: Equatable {
    public var actions: [Action]
    public init(_ actions: [Action] = []) { self.actions = actions }
}

public struct Macro: Equatable {
    public var name: String
    public var actions: [Action]
    public init(name: String = "", actions: [Action] = []) {
        self.name = name
        self.actions = actions
    }
}

public struct FlashMap: Equatable {
    public var config = MouseConfig()
    public var dpiStages = Array(repeating: DpiStage(), count: FlashLayout.dpiStageCount)
    public var dpiLed = DpiLed()
    public var ledBar = LedBar()
    public var keys = Array(repeating: KeyFunction(), count: FlashLayout.keyCount)
    public var shortcuts = Array(repeating: Shortcut(), count: FlashLayout.keyCount)
    public var macros = Array(repeating: Macro(), count: FlashLayout.keyCount)

    public init() {}
}

private struct IntField<Root> {
    let path: WritableKeyPath<Root, Int>
    let address: Int
    let fallback: Int
}

private struct BoolField {
    let path: WritableKeyPath<MouseConfig, Bool>
    let address: Int
    let fallback: Bool
}

private let mouseConfigIntFields: [IntField<MouseConfig>] = [
    .init(path: \.reportRate, address: 0x00, fallback: 1),
    .init(path: \.stageCount, address: 0x02, fallback: 6),
    .init(path: \.currentStage, address: 0x04, fallback: 2),
    .init(path: \.xSpindown, address: 0x06, fallback: 0),
    .init(path: \.ySpindown, address: 0x08, fallback: 0),
    .init(path: \.liftOffDistance, address: 0x0A, fallback: 0),
    .init(path: \.debounceMs, address: 0xA9, fallback: 8),
    .init(path: \.ledOffTime, address: 0xAD, fallback: 6),
    .init(path: \.peakPerformanceTime, address: 0xB7, fallback: 6),
    .init(path: \.sensorMode, address: 0xB9, fallback: 0),
]

private let mouseConfigBoolFields: [BoolField] = [
    .init(path: \.motionSync, address: 0xAB, fallback: true),
    .init(path: \.angleSnapping, address: 0xAF, fallback: false),
    .init(path: \.rippleControl, address: 0xB1, fallback: false),
    .init(path: \.ledOffWhenMoving, address: 0xB3, fallback: false),
    .init(path: \.peakPerformance, address: 0xB5, fallback: false),
]

private let dpiLedFields: [IntField<DpiLed>] = [
    .init(path: \.mode, address: 0x4C, fallback: 2),
    .init(path: \.brightness, address: 0x4E, fallback: 0x80),
    .init(path: \.speed, address: 0x50, fallback: 3),
    .init(path: \.enabled, address: 0x52, fallback: 1),
]

public enum FlashCodec {
    // MARK: Decoding

    public static func decode(_ bytes: [UInt8]) -> FlashMap {
        var image = bytes
        if image.count < FlashLayout.size {
            image += [UInt8](repeating: 0, count: FlashLayout.size - image.count)
        }
        var flash = FlashMap()
        flash.config = decodeMouseConfig(image)
        flash.dpiStages = (0 ..< FlashLayout.dpiStageCount).map { decodeDpiStage(image, $0) }
        flash.dpiLed = decodeDpiLed(image)
        flash.ledBar = decodeLedBar(image)
        flash.keys = (0 ..< FlashLayout.keyCount).map { decodeKey(image, $0) }
        flash.shortcuts = (0 ..< FlashLayout.keyCount).map { index in
            let start = FlashLayout.shortcutAddress(index)
            return decodeShortcut(Array(image[start ..< start + FlashLayout.shortcutSlotSize]))
        }
        flash.macros = (0 ..< FlashLayout.keyCount).map { index in
            let start = FlashLayout.macroAddress(index)
            return decodeMacro(Array(image[start ..< start + FlashLayout.macroSlotSize]))
        }
        return flash
    }

    public static func decodeShortcut(_ slot: [UInt8]) -> Shortcut {
        let count = Int(slot[0])
        guard count <= FlashLayout.maxShortcutActions, isValid(slot, 0, 1 + 3 * count) else { return Shortcut() }
        let actions = (0 ..< count).map { position -> Action in
            let start = 1 + 3 * position
            let encoded = slot[start]
            return Action(KeyState(encoded: encoded), Int(encoded & 0x0F), (slot[start + 1], slot[start + 2]))
        }
        return Shortcut(actions)
    }

    public static func decodeMacro(_ slot: [UInt8]) -> Macro {
        let nameLength = Int(slot[0])
        var name = ""
        if nameLength <= FlashLayout.maxMacroName {
            name = String(decoding: slot[1 ..< 1 + nameLength], as: UTF8.self)
        }
        let count = Int(slot[FlashLayout.macroCountOffset])
        guard (FlashLayout.minMacroActions ... FlashLayout.maxMacroActions).contains(count) else {
            return Macro(name: name)
        }
        let end = FlashLayout.macroActionsOffset + 5 * count
        guard isValid(slot, FlashLayout.macroCountOffset, end) else { return Macro(name: name) }
        let actions = (0 ..< count).map { position -> Action in
            let start = FlashLayout.macroActionsOffset + 5 * position
            let encoded = slot[start]
            let delay = (Int(slot[start + 3]) << 8) | Int(slot[start + 4])
            return Action(KeyState(encoded: encoded), Int(encoded & 0x0F), (slot[start + 1], slot[start + 2]), delayMs: delay)
        }
        return Macro(name: name, actions: actions)
    }

    private static func isValid(_ image: [UInt8], _ start: Int, _ end: Int) -> Bool {
        end < image.count && image[end] == checksum(image[start ..< end])
    }

    private static func readByte(_ image: [UInt8], _ address: Int) -> Int? {
        isValid(image, address, address + 1) ? Int(image[address]) : nil
    }

    private static func decodeMouseConfig(_ image: [UInt8]) -> MouseConfig {
        var config = MouseConfig()
        for field in mouseConfigIntFields {
            config[keyPath: field.path] = readByte(image, field.address) ?? field.fallback
        }
        for field in mouseConfigBoolFields {
            config[keyPath: field.path] = readByte(image, field.address).map { $0 > 0 } ?? field.fallback
        }
        if config.currentStage >= config.stageCount {
            config.currentStage = 2
        }
        return config
    }

    private static func decodeDpiStage(_ image: [UInt8], _ index: Int) -> DpiStage {
        var stage = DpiStage()
        let values = FlashLayout.dpiStages + index * 4
        if isValid(image, values, values + 3) {
            stage.raw = image[values]
            stage.rawY = image[values + 1]
            stage.extension_ = image[values + 2]
        }
        let colors = FlashLayout.dpiColors + index * 4
        if isValid(image, colors, colors + 3) {
            stage.color = RGB(image[colors], image[colors + 1], image[colors + 2])
        }
        return stage
    }

    private static func decodeDpiLed(_ image: [UInt8]) -> DpiLed {
        var led = DpiLed()
        for field in dpiLedFields {
            led[keyPath: field.path] = readByte(image, field.address) ?? field.fallback
        }
        return led
    }

    private static func decodeLedBar(_ image: [UInt8]) -> LedBar {
        var bar = LedBar()
        let start = FlashLayout.ledBar
        if isValid(image, start, start + 6) {
            bar.mode = image[start]
            bar.color = RGB(image[start + 1], image[start + 2], image[start + 3])
            bar.speed = image[start + 4]
            bar.brightness = image[start + 5]
        }
        if isValid(image, start + 7, start + 8) {
            bar.enabled = image[start + 7]
        }
        return bar
    }

    private static func decodeKey(_ image: [UInt8], _ index: Int) -> KeyFunction {
        let start = FlashLayout.keyAddress(index)
        guard isValid(image, start, start + 3) else { return KeyFunction() }
        return KeyFunction(Int(image[start]), Int(image[start + 1]), Int(image[start + 2]))
    }

    // MARK: Encoding

    public static func encodeShortcut(_ shortcut: Shortcut) -> [UInt8] {
        let actions = shortcut.actions.prefix(FlashLayout.maxShortcutActions)
        var body: [UInt8] = [UInt8(actions.count)]
        for action in actions {
            body += [action.state.encoded | UInt8(action.type & 0x0F), action.value.0, action.value.1]
        }
        return withChecksum(body)
    }

    public static func encodeMacro(_ macro: Macro) -> [UInt8] {
        let name = Array(fitMacroName(macro.name).utf8)
        var header = [UInt8](repeating: 0, count: FlashLayout.macroCountOffset)
        header[0] = UInt8(name.count)
        header.replaceSubrange(1 ..< 1 + name.count, with: name)
        let actions = macro.actions.prefix(FlashLayout.maxMacroActions)
        var covered: [UInt8] = [UInt8(actions.count)]
        for action in actions {
            let delay = max(0, min(FlashLayout.maxMacroDelayMs, action.delayMs))
            covered += [
                action.state.encoded | UInt8(action.type & 0x0F),
                action.value.0,
                action.value.1,
                UInt8(delay >> 8),
                UInt8(delay & 0xFF),
            ]
        }
        return header + withChecksum(covered)
    }

    /// Every flash field (value bytes followed by checksum), keyed by address.
    public static func encodeFields(_ flash: FlashMap) -> [Int: [UInt8]] {
        var fields: [Int: [UInt8]] = [:]
        for field in mouseConfigIntFields {
            fields[field.address] = withChecksum([UInt8(truncatingIfNeeded: flash.config[keyPath: field.path])])
        }
        for field in mouseConfigBoolFields {
            fields[field.address] = withChecksum([flash.config[keyPath: field.path] ? 1 : 0])
        }
        for (index, stage) in flash.dpiStages.enumerated() {
            fields[FlashLayout.dpiStages + index * 4] = withChecksum([stage.raw, stage.rawY, stage.extension_])
            fields[FlashLayout.dpiColors + index * 4] = withChecksum(stage.color.bytes)
        }
        for field in dpiLedFields {
            fields[field.address] = withChecksum([UInt8(truncatingIfNeeded: flash.dpiLed[keyPath: field.path])])
        }
        let bar = flash.ledBar
        fields[FlashLayout.ledBar] = withChecksum([bar.mode] + bar.color.bytes + [bar.speed, bar.brightness])
        fields[FlashLayout.ledBar + 7] = withChecksum([bar.enabled])
        for (index, shortcut) in flash.shortcuts.enumerated() {
            fields[FlashLayout.shortcutAddress(index)] = encodeShortcut(shortcut)
        }
        for (index, macro) in flash.macros.enumerated() {
            fields[FlashLayout.macroAddress(index)] = encodeMacro(macro)
        }
        for (index, key) in flash.keys.enumerated() {
            let bytes = [key.type, key.param1, key.param2].map { UInt8(truncatingIfNeeded: $0) }
            fields[FlashLayout.keyAddress(index)] = withChecksum(bytes)
        }
        return fields
    }

    /// Fields to write, ordered so key bindings land after the slots they reference.
    public static func changedFields(from previous: FlashMap?, to current: FlashMap) -> [(address: Int, data: [UInt8])] {
        let newFields = encodeFields(current)
        let oldFields = previous.map(encodeFields) ?? [:]
        let keyRegion = FlashLayout.keyRegion
        return newFields
            .filter { oldFields[$0.key] != $0.value }
            .map { (address: $0.key, data: $0.value) }
            .sorted { lhs, rhs in
                let lhsKey = keyRegion.contains(lhs.address), rhsKey = keyRegion.contains(rhs.address)
                return lhsKey == rhsKey ? lhs.address < rhs.address : !lhsKey
            }
    }

    public static func encodeImage(_ flash: FlashMap) -> [UInt8] {
        var image = [UInt8](repeating: 0, count: FlashLayout.size)
        for (address, data) in encodeFields(flash) {
            image.replaceSubrange(address ..< address + data.count, with: data)
        }
        return image
    }

    private static func withChecksum(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [checksum(bytes)]
    }
}

/// Cuts a name to `limit` UTF-8 bytes without splitting a character, as the device stores it.
public func fitMacroName(_ name: String, limit: Int = FlashLayout.maxMacroName) -> String {
    var result = ""
    var used = 0
    for character in name {
        let size = String(character).utf8.count
        if used + size > limit { break }
        result.append(character)
        used += size
    }
    return result
}
