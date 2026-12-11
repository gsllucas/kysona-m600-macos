import KysonaCore
import SwiftUI
import UniformTypeIdentifiers

struct MacrosPage: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Int?
    @State private var nameRequest: NameRequest?

    enum NameRequest: Identifiable {
        case create
        case rename(Int)
        var id: String { if case .rename(let index) = self { return "rename\(index)" } else { return "create" } }
    }

    var body: some View {
        HSplitView {
            library.frame(minWidth: 240, idealWidth: 280, maxWidth: 340)
            Group {
                if let selection, model.macros.indices.contains(selection) {
                    MacroEditor(macroIndex: selection).id(selection)
                } else {
                    Text(model.t("SelectMacro", "Please select a macro"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 520)
        }
        .sheet(item: $nameRequest) { request in
            MacroNameSheet(initialName: initialName(request)) { name in commitName(name, request) }
        }
    }

    // MARK: Library

    private var library: some View {
        VStack(alignment: .leading) {
            Text(model.label("label_MacroList", "Macros List")).font(.headline)
            List(selection: $selection) {
                ForEach(model.macros.indices, id: \.self) { index in
                    VStack(alignment: .leading) {
                        Text(model.macros[index].name)
                        Text(verbatim: "\(model.macros[index].actions.count) / \(FlashLayout.maxMacroActions)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(index)
                }
            }
            HStack {
                Button(model.label("customButton_NewMacro", "New")) { nameRequest = .create }
                Button(model.label("ToolStripMenuItem_Rename", "Rename")) { if let selection { nameRequest = .rename(selection) } }
                    .disabled(selection == nil)
                Button(model.label("customButton_DeleteMacro", "Delete"), role: .destructive, action: deleteSelected)
                    .disabled(selection == nil)
            }
            HStack {
                Button(model.label("ToolStripMenuItem_ImportMacro", "Import"), action: importMacro)
                Button(model.label("ToolStripMenuItem_ExportMacro", "Export"), action: exportSelected)
                    .disabled(selection == nil)
            }
        }
        .padding(.trailing, 8)
    }

    private func initialName(_ request: NameRequest) -> String {
        switch request {
        case .create: return "\(model.t("Macro", "Macro")) \(model.macros.count + 1)"
        case .rename(let index): return model.macros[index].name
        }
    }

    private func commitName(_ raw: String, _ request: NameRequest) {
        let name = fitMacroName(raw.trimmingCharacters(in: .whitespaces))
        guard !name.isEmpty else {
            model.inform(model.t("EditMacroName", "Please enter macro name"))
            return
        }
        let renamedIndex: Int? = { if case .rename(let index) = request { return index } else { return nil } }()
        let duplicate = model.macros.indices.contains { $0 != renamedIndex && model.macros[$0].name == name }
        guard !duplicate else {
            model.inform(model.t("SameMacro", "This macro name is already used"))
            return
        }
        if let renamedIndex {
            let oldName = model.macros[renamedIndex].name
            model.macros[renamedIndex].name = name
            MacroSync.updateAssignedKeys(model, storedName: oldName, macro: model.macros[renamedIndex])
        } else {
            model.macros.append(MacroDefinition(name: name, actions: [], cycle: 1))
            selection = model.macros.count - 1
        }
        model.saveMacros()
    }

    private func deleteSelected() {
        guard let index = selection else { return }
        let alert = NSAlert()
        alert.messageText = model.t("Delete", "Are you sure you want to delete?")
        alert.informativeText = model.macros[index].name
        alert.addButton(withTitle: model.label("OK", "OK")).hasDestructiveAction = true
        alert.addButton(withTitle: model.label("Cancel", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.macros.remove(at: index)
        selection = nil
        model.saveMacros()
    }

    private func importMacro() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var macro = try Storage.importMacro(from: url)
            macro.name = freeName(macro.name)
            model.macros.append(macro)
            selection = model.macros.count - 1
            model.saveMacros()
        } catch {
            model.inform(model.t("ErrorMacroFile", "Import File Is Error"))
        }
    }

    private func freeName(_ base: String) -> String {
        let taken = Set(model.macros.map(\.name))
        guard taken.contains(base) else { return base }
        var counter = 1
        while true {
            let suffix = "_\(counter)"
            let candidate = fitMacroName(base, limit: FlashLayout.maxMacroName - suffix.utf8.count) + suffix
            if !taken.contains(candidate) { return candidate }
            counter += 1
        }
    }

    private func exportSelected() {
        guard let index = selection else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(model.macros[index].name).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Storage.exportMacro(model.macros[index], to: url)
        } catch {
            model.inform(model.t("App_ExportMacroFailed", "Could not export the macro"), error.localizedDescription)
        }
    }
}

enum MacroSync {
    /// Buttons bound to a macro carry a copy of it on the device: edits and renames are pushed to them.
    @MainActor
    static func updateAssignedKeys(_ model: AppModel, storedName: String, macro: MacroDefinition) {
        guard macro.actions.count >= FlashLayout.minMacroActions else { return }
        model.update { flash in
            for index in 0 ..< FlashLayout.keyCount
            where flash.keys[index].type == KeyType.macro && flash.macros[index].name == fitMacroName(storedName) {
                var updated = macro
                updated.cycle = flash.keys[index].param2
                Bindings.assignMacro(&flash, index: index, macro: updated)
            }
        }
    }
}

struct MacroNameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var initialName: String
    let onCommit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("EditMacroName", "Please enter macro name")).font(.headline)
            TextField("", text: $initialName)
                .onChange(of: initialName) { initialName = fitMacroName(initialName) }
                .frame(width: 300)
            HStack {
                Spacer()
                Button(model.label("Cancel", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.label("OK", "OK")) {
                    dismiss()
                    onCommit(initialName)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
    }
}

// MARK: Editor

struct MacroEditor: View {
    static let defaultDelayMs = 50
    static let minDefaultDelayMs = 10
    static let insertDelayKind = 0xFF
    static let insertPressKind = 0x40

    @Environment(AppModel.self) private var model
    let macroIndex: Int

    @State private var draft: [Action] = []
    @State private var selectedAction: Int?
    @State private var recording = false
    @State private var autoDelay = true
    @State private var defaultDelay = MacroEditor.defaultDelayMs
    @State private var lastEventTime: Date?
    @State private var cycleMode = CycleMode.times
    @State private var cycleCount = 1
    @State private var keyMonitor = KeyEventMonitor()
    @State private var keyRequest: KeyRequest?
    @State private var editingDelay: Int?
    @State private var editingMove: Int?

    /// A single key asked for outside recording: inserting a press/release or replacing an action's key.
    enum KeyRequest {
        case insert(KeyState)
        case modify(Int)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            actionList
            if recording {
                ClickCapturePad { mask, state in record(Action(state, ActionType.mouse, (UInt8(mask), 0))) }
                    .frame(height: 60)
                    .overlay(Text(model.t("App_ClickToRecord", "Click here with any mouse button to record it")).foregroundStyle(.secondary).allowsHitTesting(false))
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary, style: StrokeStyle(dash: [4])))
            }
            editBar
            Form {
                CyclePicker(mode: $cycleMode, count: $cycleCount)
            }
            .formStyle(.grouped)
            .frame(height: 140)
            HStack {
                Spacer()
                Button(model.label("customButton_Save", "Save"), action: save).keyboardShortcut("s")
            }
        }
        .padding(.leading, 8)
        .onAppear(perform: load)
        .onDisappear {
            recording = false
            keyRequest = nil
            keyMonitor.stop()
        }
        .sheet(item: Binding(get: { editingDelay.map(IdentifiedIndex.init) }, set: { editingDelay = $0?.index })) { item in
            DelaySheet(initial: draft[item.index].delayMs) { draft[item.index].delayMs = $0 }
        }
        .sheet(item: Binding(get: { editingMove.map(IdentifiedIndex.init) }, set: { editingMove = $0?.index })) { item in
            MoveSheet(initial: draft[item.index].value) { draft[item.index].value = $0 }
        }
    }

    private var macro: MacroDefinition { model.macros[macroIndex] }

    private func load() {
        draft = macro.actions
        (cycleMode, cycleCount) = CycleMode.from(macro.cycle)
    }

    // MARK: Recording

    private var toolbar: some View {
        HStack {
            Toggle(isOn: Binding(get: { recording }, set: { $0 ? startRecording() : stopRecording() })) {
                Label(recording ? model.label("customRecordMacro1_stop", "Stop Recording") : model.label("customRecordMacro1_start", "Start Recording"),
                      systemImage: recording ? "stop.circle.fill" : "record.circle")
            }
            .toggleStyle(.button)
            .tint(recording ? .red : nil)
            Toggle(model.label("label_AutoDelay", "Automatic Insertion Delay"), isOn: $autoDelay)
            Spacer()
            Stepper(value: $defaultDelay, in: Self.minDefaultDelayMs ... FlashLayout.maxMacroDelayMs, step: 10) {
                Text(verbatim: "\(model.label("label_DefaultDelay", "Default Delay")): \(defaultDelay) ms")
            }
        }
    }

    private func startRecording() {
        recording = true
        lastEventTime = nil
        refreshKeyMonitor()
    }

    private func stopRecording() {
        recording = false
        refreshKeyMonitor()
    }

    private func refreshKeyMonitor() {
        if recording || keyRequest != nil {
            if !keyMonitor.isActive { keyMonitor.start(handleKey) }
        } else {
            keyMonitor.stop()
        }
    }

    private func handleKey(_ key: KeyCode, _ state: KeyState) {
        switch keyRequest {
        case .insert(let insertedState) where state == .down:
            keyRequest = nil
            insert([Action(insertedState, key.type, key.value, delayMs: defaultDelay)])
        case .modify(let index) where state == .down:
            keyRequest = nil
            if draft.indices.contains(index) {
                draft[index].type = key.type
                draft[index].value = key.value
            }
        case nil:
            record(Action(state, key.type, key.value))
        default:
            break
        }
        refreshKeyMonitor()
    }

    private func record(_ action: Action) {
        guard recording else { return }
        if action.state == .down, let last = draft.last, last.state == .down, last.type == action.type, last.value == action.value {
            return
        }
        guard draft.count < FlashLayout.maxMacroActions else {
            stopRecording()
            model.inform(model.t("MaxMacroKey", "Macro Key reached the Max limit"))
            return
        }
        let now = Date()
        if !draft.isEmpty {
            draft[draft.count - 1].delayMs = elapsedDelay(now)
        }
        lastEventTime = now
        var recorded = action
        recorded.delayMs = defaultDelay
        draft.append(recorded)
        selectedAction = draft.count - 1
    }

    private func elapsedDelay(_ now: Date) -> Int {
        guard autoDelay, let lastEventTime else { return defaultDelay }
        return Int(now.timeIntervalSince(lastEventTime) * 1000).clamped(to: 1 ... FlashLayout.maxMacroDelayMs)
    }

    // MARK: Action list and editing

    private var actionList: some View {
        List(selection: $selectedAction) {
            if draft.isEmpty {
                Text(model.label("label_KeyList", "Keys List")).foregroundStyle(.secondary)
            }
            ForEach(draft.indices, id: \.self) { index in
                let action = draft[index]
                HStack {
                    Text(symbol(action.state)).frame(width: 18)
                    Text(KeyCodes.describe(type: action.type, value: action.value))
                    Spacer()
                    Text(verbatim: "\(action.delayMs) ms").monospacedDigit().foregroundStyle(.secondary)
                }
                .tag(index)
            }
        }
        .frame(minHeight: 200)
    }

    private func symbol(_ state: KeyState) -> String {
        switch state {
        case .down: return "↓"
        case .up: return "↑"
        case .none: return "•"
        }
    }

    private var editBar: some View {
        HStack {
            Menu(model.label("label_InsertEvent", "Insert Action")) {
                ForEach(model.language.combo("customComboBox_InsertEvent"), id: \.value) { item in
                    Button(item.text) { insertEvent(item.value) }
                }
            }
            .fixedSize()
            Button(model.label("MoveUp", "Move Up")) { move(by: -1) }.disabled((selectedAction ?? 0) <= 0)
            Button(model.label("MoveDown", "Move Down")) { move(by: 1) }.disabled(selectedAction.map { $0 >= draft.count - 1 } ?? true)
            Button(model.label("customButton_ModifyButton", "Modify"), action: modifySelected).disabled(selectedAction == nil)
            Button(model.label("customButton_DeleteButton", "Delete"), role: .destructive) {
                guard let index = selectedAction else { return }
                draft.remove(at: index)
                selectedAction = draft.isEmpty ? nil : min(index, draft.count - 1)
            }
            .disabled(selectedAction == nil)
            if keyRequest != nil {
                Text(model.t("InsertKey", "Please enter a key")).foregroundStyle(.orange)
            }
        }
    }

    private func insertEvent(_ value: Int) {
        let kind = value >> 16
        switch kind {
        case Self.insertDelayKind:
            if let index = selectedAction { editingDelay = index }
        case ActionType.mouse:
            let mask = UInt8((value >> 8) & 0xFF)
            insert([Action(.down, ActionType.mouse, (mask, 0), delayMs: defaultDelay), Action(.up, ActionType.mouse, (mask, 0), delayMs: defaultDelay)])
        default:
            keyRequest = .insert(kind == Self.insertPressKind ? .down : .up)
            refreshKeyMonitor()
        }
    }

    private func insert(_ actions: [Action]) {
        guard draft.count + actions.count <= FlashLayout.maxMacroActions else {
            model.inform(model.t("MaxMacroKey", "Macro Key reached the Max limit"))
            return
        }
        let position = selectedAction.map { $0 + 1 } ?? draft.count
        draft.insert(contentsOf: actions, at: position)
        selectedAction = position + actions.count - 1
    }

    private func move(by offset: Int) {
        guard let index = selectedAction, draft.indices.contains(index + offset) else { return }
        draft.swapAt(index, index + offset)
        selectedAction = index + offset
    }

    private func modifySelected() {
        guard let index = selectedAction else { return }
        let action = draft[index]
        switch action.type {
        case ActionType.keyboard, ActionType.modifier, ActionType.media:
            keyRequest = .modify(index)
            refreshKeyMonitor()
        case ActionType.moveXY:
            editingMove = index
        default:
            editingDelay = index
        }
    }

    // MARK: Save

    private func save() {
        guard !recording else {
            model.inform(model.t("StopMacro", "Please first stop recording macro"))
            return
        }
        let storedName = macro.name
        model.macros[macroIndex].actions = draft
        model.macros[macroIndex].cycle = cycleMode.value(count: cycleCount)
        MacroSync.updateAssignedKeys(model, storedName: storedName, macro: model.macros[macroIndex])
        model.saveMacros()
        model.showToast("\(model.label("customButton_Save", "Save")) ✓")
    }
}

struct IdentifiedIndex: Identifiable {
    let index: Int
    var id: Int { index }
}

struct DelaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var initial: Int
    let onCommit: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("InsertDelay", "Please enter delay time (ms)")).font(.headline)
            TextField("", value: $initial, format: .number).frame(width: 160)
            HStack {
                Spacer()
                Button(model.label("Cancel", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.label("OK", "OK")) {
                    onCommit(initial.clamped(to: 0 ... FlashLayout.maxMacroDelayMs))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
    }
}

struct MoveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let initial: (UInt8, UInt8)
    let onCommit: ((UInt8, UInt8)) -> Void
    @State private var x = 0
    @State private var y = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("X / Y").font(.headline)
            Stepper("X: \(x)", value: $x, in: -128 ... 127)
            Stepper("Y: \(y)", value: $y, in: -128 ... 127)
            HStack {
                Spacer()
                Button(model.label("Cancel", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.label("OK", "OK")) {
                    onCommit((UInt8(bitPattern: Int8(x)), UInt8(bitPattern: Int8(y))))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 240)
        .onAppear {
            x = Int(Int8(bitPattern: initial.0))
            y = Int(Int8(bitPattern: initial.1))
        }
    }
}
