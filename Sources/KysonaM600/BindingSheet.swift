import KysonaCore
import SwiftUI

enum CycleMode: Int, CaseIterable {
    case times
    case untilThisKeyPressed
    case untilAnyKeyPressed
    case untilReleased

    var storedValue: Int? {
        switch self {
        case .times: return nil
        case .untilThisKeyPressed: return Bindings.cycleUntilThisKeyPressed
        case .untilAnyKeyPressed: return Bindings.cycleUntilAnyKeyPressed
        case .untilReleased: return Bindings.cycleUntilReleased
        }
    }

    var labelKey: (String, String) {
        switch self {
        case .times: return ("label_CycleTimes", "Times of cycles")
        case .untilThisKeyPressed: return ("label_UntilThisKeyPressed", "Cycle until this key pressed")
        case .untilAnyKeyPressed: return ("label_UntilKeyPressed", "Cycle until key pressed")
        case .untilReleased: return ("label_UntilKeyReleased", "Cycle until key released")
        }
    }

    static func from(_ cycle: Int) -> (mode: CycleMode, count: Int) {
        let mode = allCases.first { $0.storedValue == cycle } ?? .times
        return (mode, mode == .times ? max(1, cycle) : 1)
    }

    func value(count: Int) -> Int { storedValue ?? count.clamped(to: 1 ... Bindings.maxCycleCount) }
}

struct CyclePicker: View {
    @Environment(AppModel.self) private var model
    @Binding var mode: CycleMode
    @Binding var count: Int

    var body: some View {
        Picker(model.label("label_CycleTimes", "Times of cycles"), selection: $mode) {
            ForEach(CycleMode.allCases, id: \.self) { mode in
                Text(model.t(mode.labelKey.0, mode.labelKey.1)).tag(mode)
            }
        }
        Stepper(value: $count, in: 1 ... Bindings.maxCycleCount) {
            Text(verbatim: "×\(count)")
        }
        .disabled(mode != .times)
    }
}

struct BindingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let keyIndex: Int

    @State private var entryIndex = 0
    @State private var subIndex = 0
    @State private var fireInterval = Bindings.fireIntervalRange.lowerBound
    @State private var fireTimes = 0
    @State private var comboKeys: [KeyCode] = []
    @State private var macroIndex = 0
    @State private var cycleMode = CycleMode.times
    @State private var cycleCount = 1
    @State private var keyMonitor = KeyEventMonitor()

    private var entries: [KeyFunctionEntry] { model.language.keyFunctions }
    private var entry: KeyFunctionEntry { entries[min(entryIndex, entries.count - 1)] }
    private var subEntries: [KeyFunctionEntry] { model.language.subKeyFunctions[entry.type] ?? [] }
    private var isCombo: Bool { entry.type == KeyType.shortcut && !entry.hasSubmenu }
    private var isMacro: Bool { entry.type == KeyType.macro }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("\(model.label("label_KeyList", "Keys List")) — \(keyIndex + 1)") {
                    Picker(model.t("App_Function", "Function"), selection: $entryIndex) {
                        ForEach(entries.indices, id: \.self) { Text(entries[$0].name).tag($0) }
                    }
                    if entry.hasSubmenu, !isMacro {
                        Picker(model.t("App_Option", "Option"), selection: $subIndex) {
                            ForEach(subEntries.indices, id: \.self) { Text(subEntries[$0].name).tag($0) }
                        }
                    }
                    if entry.type == KeyType.fire {
                        Stepper(value: $fireInterval, in: Bindings.fireIntervalRange) {
                            LabeledContent(model.t("FireKeyInterval", "Interval (10-255)"), value: "\(fireInterval) ms")
                        }
                        Stepper(value: $fireTimes, in: Bindings.fireTimesRange) {
                            LabeledContent(model.t("FireKeyTimes", "Times (0-3)"), value: "\(fireTimes)")
                        }
                        Text(model.t("FireKeyTips", "")).font(.caption).foregroundStyle(.secondary)
                    }
                    if isCombo {
                        LabeledContent(model.t("InputComboKey", "Please enter keystroke")) {
                            HStack {
                                Text(comboKeys.isEmpty ? "—" : comboKeys.map(\.name).joined(separator: " + "))
                                    .font(.body.monospaced())
                                Button(model.t("App_Clear", "Clear")) { comboKeys = [] }
                            }
                        }
                    }
                    if isMacro {
                        if model.macros.isEmpty {
                            Text(model.t("CreateMacro", "Please first create new macro")).foregroundStyle(.secondary)
                        } else {
                            Picker(model.label("label_MacroList", "Macros List"), selection: $macroIndex) {
                                ForEach(model.macros.indices, id: \.self) { Text(model.macros[$0].name).tag($0) }
                            }
                            CyclePicker(mode: $cycleMode, count: $cycleCount)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(model.label("Cancel", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(model.label("OK", "OK"), action: apply)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 480, height: 420)
        .onAppear(perform: preselect)
        .onChange(of: entryIndex) { subIndex = 0; updateKeyCapture() }
        .onDisappear { keyMonitor.stop() }
    }

    // MARK: Key capture for combinations

    private func updateKeyCapture() {
        guard isCombo else {
            keyMonitor.stop()
            return
        }
        keyMonitor.start { key, state in
            guard state == .down, !comboKeys.contains(key) else { return }
            guard comboKeys.count < Bindings.maxComboKeys else {
                model.inform(model.t("MaxComboKey", "A key combination can have a maximum of three keys"))
                return
            }
            comboKeys.append(key)
        }
    }

    // MARK: Current binding

    private func preselect() {
        guard let flash = model.flash else { return }
        let function = flash.keys[keyIndex]
        entryIndex = entryIndex(for: function)
        if entry.hasSubmenu {
            subIndex = subEntries.firstIndex { $0.param1 == function.param1 && $0.param2 == function.param2 } ?? 0
        }
        switch function.type {
        case KeyType.fire:
            fireInterval = max(function.param1, Bindings.fireIntervalRange.lowerBound)
            fireTimes = function.param2.clamped(to: Bindings.fireTimesRange)
        case KeyType.shortcut where isCombo:
            comboKeys = Bindings.comboKeyNames(flash.shortcuts[keyIndex]).compactMap(KeyCodes.named)
        case KeyType.macro:
            let stored = flash.macros[keyIndex].name
            macroIndex = model.macros.firstIndex { fitMacroName($0.name) == stored } ?? 0
            (cycleMode, cycleCount) = CycleMode.from(function.param2)
        default:
            break
        }
        updateKeyCapture()
    }

    private func entryIndex(for function: KeyFunction) -> Int {
        entries.firstIndex { candidate in
            guard candidate.type == function.type else { return false }
            if function.type == KeyType.shortcut {
                let isMedia = function.param1 != 0 || function.param2 != 0
                return isMedia == candidate.hasSubmenu
            }
            return candidate.hasSubmenu || (candidate.param1 == function.param1 && candidate.param2 == function.param2)
        } ?? 0
    }

    // MARK: Apply

    private func apply() {
        guard var flash = model.flash else { return }
        let chosenIsLeftClick = !entry.hasSubmenu && KeyFunction(entry.type, entry.param1, entry.param2) == Bindings.leftClick
        if Bindings.wouldRemoveLastLeftClick(flash, index: keyIndex, visibleKeys: model.device.visibleKeys), !chosenIsLeftClick {
            model.inform(model.t("ReserveLeftKey", "Must keep Left key"))
            return
        }
        guard assign(&flash) else { return }
        model.update { current in
            current.keys = flash.keys
            current.shortcuts = flash.shortcuts
            current.macros = flash.macros
        }
        dismiss()
    }

    private func assign(_ flash: inout FlashMap) -> Bool {
        if entry.type == KeyType.fire {
            Bindings.assignFire(&flash, index: keyIndex, intervalMs: fireInterval, times: fireTimes)
        } else if isCombo {
            guard (try? Bindings.assignCombo(&flash, index: keyIndex, keys: comboKeys)) != nil else {
                model.inform(model.t("InsertKey", "Please enter a key"))
                return false
            }
        } else if isMacro {
            guard model.macros.indices.contains(macroIndex) else {
                model.inform(model.t("CreateMacro", "Please first create new macro"))
                return false
            }
            var macro = model.macros[macroIndex]
            guard macro.actions.count >= FlashLayout.minMacroActions else {
                model.inform(model.t("SelectMacro", "Please select a macro"), model.t("App_MacroNeedsTwoActions", "The macro needs at least two actions."))
                return false
            }
            macro.cycle = cycleMode.value(count: cycleCount)
            Bindings.assignMacro(&flash, index: keyIndex, macro: macro)
        } else if entry.hasSubmenu {
            let sub = subEntries.indices.contains(subIndex) ? subEntries[subIndex] : entry
            if entry.type == KeyType.shortcut {
                Bindings.assignMedia(&flash, index: keyIndex, usage: sub.value)
            } else {
                Bindings.assignSimple(&flash, index: keyIndex, type: sub.type, param1: sub.param1, param2: sub.param2)
            }
        } else {
            Bindings.assignSimple(&flash, index: keyIndex, type: entry.type, param1: entry.param1, param2: entry.param2)
        }
        return true
    }
}
