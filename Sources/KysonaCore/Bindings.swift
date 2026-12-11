import Foundation

public struct MacroDefinition: Equatable {
    public var name: String
    public var actions: [Action]
    public var cycle: Int

    public init(name: String, actions: [Action], cycle: Int = 1) {
        self.name = name
        self.actions = actions
        self.cycle = cycle
    }
}

public enum BindingError: Error, Equatable {
    case invalidComboLength
}

/// Button function assignment rules, as implemented by the vendor key editor.
public enum Bindings {
    public static let maxComboKeys = 3
    public static let fireIntervalRange = 10 ... 255
    public static let fireTimesRange = 0 ... 3

    public static let cycleUntilThisKeyPressed = 253
    public static let cycleUntilReleased = 254
    public static let cycleUntilAnyKeyPressed = 255
    public static let maxCycleCount = 250

    public static let leftClick = KeyFunction(KeyType.mouse, 0x01, 0x00)

    public static func isLeftClick(_ function: KeyFunction) -> Bool { function == leftClick }

    public static func wouldRemoveLastLeftClick(_ flash: FlashMap, index: Int, visibleKeys: Int) -> Bool {
        guard isLeftClick(flash.keys[index]) else { return false }
        return !(0 ..< visibleKeys).contains { $0 != index && isLeftClick(flash.keys[$0]) }
    }

    public static func assignSimple(_ flash: inout FlashMap, index: Int, type: Int, param1: Int, param2: Int) {
        flash.keys[index] = KeyFunction(type, param1, param2)
    }

    public static func assignFire(_ flash: inout FlashMap, index: Int, intervalMs: Int, times: Int) {
        let interval = intervalMs.clamped(to: fireIntervalRange)
        let repeats = times.clamped(to: fireTimesRange)
        flash.keys[index] = KeyFunction(KeyType.fire, interval, repeats)
    }

    public static func assignMedia(_ flash: inout FlashMap, index: Int, usage: Int) {
        let value = (UInt8(usage & 0xFF), UInt8((usage >> 8) & 0xFF))
        flash.keys[index] = KeyFunction(KeyType.shortcut, Int(value.0), Int(value.1))
        flash.shortcuts[index] = Shortcut([Action(.down, ActionType.media, value), Action(.up, ActionType.media, value)])
    }

    public static func assignCombo(_ flash: inout FlashMap, index: Int, keys: [KeyCode]) throws {
        guard (1 ... maxComboKeys).contains(keys.count) else { throw BindingError.invalidComboLength }
        let presses = keys.map { Action(.down, $0.type, $0.value) }
        let releases = keys.reversed().map { Action(.up, $0.type, $0.value) }
        flash.keys[index] = KeyFunction(KeyType.shortcut, 0, 0)
        flash.shortcuts[index] = Shortcut(presses + releases)
    }

    public static func assignMacro(_ flash: inout FlashMap, index: Int, macro: MacroDefinition) {
        flash.keys[index] = KeyFunction(KeyType.macro, index, macro.cycle & 0xFF)
        flash.macros[index] = Macro(name: macro.name, actions: macro.actions)
    }

    public static func assignDpiLock(_ flash: inout FlashMap, index: Int, sensor: SensorSpec, dpi: Int) {
        let raw = sensor.discreteTable.isEmpty ? DPI.dpiToLockValue(dpi) : sensor.discreteTable[dpi] ?? 0
        flash.keys[index] = KeyFunction(KeyType.dpiLock, raw, 0)
    }

    public static func comboKeyNames(_ shortcut: Shortcut) -> [String] {
        shortcut.actions.filter { $0.state == .down }.map { KeyCodes.describe(type: $0.type, value: $0.value) }
    }

    public static func cycleDescription(_ language: Language, _ cycle: Int) -> String {
        switch cycle {
        case cycleUntilThisKeyPressed: return language.text("label_UntilThisKeyPressed", "Cycle until this key pressed")
        case cycleUntilReleased: return language.text("label_UntilKeyReleased", "Cycle until key released")
        case cycleUntilAnyKeyPressed: return language.text("label_UntilKeyPressed", "Cycle until key pressed")
        default: return "×\(max(1, cycle))"
        }
    }

    public static func describe(_ flash: FlashMap, index: Int, language: Language, sensor: SensorSpec) -> String {
        let function = flash.keys[index]
        let name = topLevelName(language, function)
        switch function.type {
        case KeyType.shortcut:
            if function.param1 == 0, function.param2 == 0 {
                let keys = comboKeyNames(flash.shortcuts[index])
                return keys.isEmpty ? (name ?? "Combo Key") : keys.joined(separator: " + ")
            }
            let media = language.subKeyFunctions[KeyType.shortcut]?.first {
                $0.param1 == function.param1 && $0.param2 == function.param2
            }
            return media?.name ?? KeyCodes.describe(type: ActionType.media, value: (UInt8(function.param1), UInt8(function.param2)))
        case KeyType.fire:
            return "\(name ?? "Fire key") (\(function.param1) ms, ×\(function.param2))"
        case KeyType.macro:
            let macro = flash.macros[index]
            let title = macro.name.isEmpty ? language.text("Macro", "Macro") : macro.name
            return "\(submenuParent(language, KeyType.macro)): \(title) (\(cycleDescription(language, function.param2)))"
        case KeyType.dpiLock:
            let value = sensor.discreteTable.isEmpty
                ? DPI.lockValueToDpi(function.param1)
                : sensor.discreteTable.first { $0.value == function.param1 }?.key ?? 0
            return "\(submenuParent(language, KeyType.dpiLock))-\(value)"
        default:
            if let name { return name }
            if let entry = language.subKeyFunctions[function.type]?.first(where: {
                $0.param1 == function.param1 && $0.param2 == function.param2
            }) {
                return entry.name
            }
            return String(format: "0x%02X/%02X/%02X", function.type, function.param1, function.param2)
        }
    }

    private static func topLevelName(_ language: Language, _ function: KeyFunction) -> String? {
        language.keyFunctions.first {
            $0.type == function.type && !$0.hasSubmenu && $0.param1 == function.param1 && $0.param2 == function.param2
        }?.name
    }

    private static func submenuParent(_ language: Language, _ keyType: Int) -> String {
        language.keyFunctions.first { $0.type == keyType && $0.hasSubmenu }?.name ?? ""
    }
}

public extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
