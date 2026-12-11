import Foundation
import KysonaCore

/// Hardware test of every configurable feature against a real mouse.
///
/// Usage:
///   kysona-hwtest --read                 read-only report (no writes)
///   kysona-hwtest --full <backup dir>    back up, write/verify every feature, restore, verify restore
///   kysona-hwtest --restore <file.bin>   write a previous backup back to the current profile
///   kysona-hwtest --controller           app's asynchronous path: apply/refresh and live events from the mouse
///   kysona-hwtest --dump <addr> <len>    hex dump of a flash range (hex arguments)

struct HardwareTestFailure: Error, CustomStringConvertible {
    let description: String
}

final class Report {
    private(set) var passed = 0
    private(set) var failures: [String] = []

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
            print("  ✓ \(name)")
        } else {
            failures.append(name)
            print("  ✗ \(name) \(detail())")
        }
    }
}

final class HardwareSuite {
    let session: DeviceSession
    let device: DeviceProfile
    let language: Language
    let report = Report()

    init(session: DeviceSession, language: Language) {
        self.session = session
        self.device = session.status.device!
        self.language = language
    }

    // MARK: Resilience: the wireless mouse may doze off between steps

    /// The receiver answers ONLINE by itself, so the mouse only counts as awake when a request it forwards is answered.
    func isAwake() throws -> Bool {
        try session.isOnline(attempts: 1) && session.request(Packet(.readVersion), attempts: 1) != nil
    }

    func waitUntilOnline() throws {
        if try isAwake() { return }
        print("  … mouse dormindo: mova o mouse para acordá-lo")
        for _ in 0 ..< 120 {
            if try isAwake() { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw HardwareTestFailure(description: "mouse stayed offline")
    }

    @discardableResult
    func resilient<T>(_ body: () throws -> T) throws -> T {
        for attempt in 1 ... 5 {
            do {
                return try body()
            } catch is DeviceOffline where attempt < 5 {
                try waitUntilOnline()
            }
        }
        throw DeviceOffline()
    }

    // MARK: Write and verify through the app's own read path

    var current: FlashMap { session.deviceFlash! }

    func readBackMatches(_ expected: FlashMap) throws -> (Bool, String) {
        let actual = try resilient { try session.readFlashMap() }
        var differences: [String] = []
        if actual.config != expected.config { differences.append("config \(actual.config) != \(expected.config)") }
        if actual.dpiStages != expected.dpiStages { differences.append("dpiStages") }
        if actual.dpiLed != expected.dpiLed { differences.append("dpiLed \(actual.dpiLed) != \(expected.dpiLed)") }
        if actual.ledBar != expected.ledBar { differences.append("ledBar") }
        if actual.keys != expected.keys { differences.append("keys \(actual.keys) != \(expected.keys)") }
        for index in 0 ..< FlashLayout.keyCount {
            let type = expected.keys[index].type
            if type == KeyType.shortcut, actual.shortcuts[index] != expected.shortcuts[index] {
                differences.append("shortcut[\(index)]")
            }
            if type == KeyType.macro, actual.macros[index] != expected.macros[index] {
                differences.append("macro[\(index)]")
            }
        }
        return (differences.isEmpty, differences.joined(separator: "; "))
    }

    func writeAndVerify(_ name: String, _ mutate: (inout FlashMap) throws -> Void) throws {
        var flash = current
        try mutate(&flash)
        try resilient { try session.write(flash) }
        let (matches, detail) = try readBackMatches(flash)
        report.check(name, matches, detail)
    }

    // MARK: Feature groups

    func testPollingRate() throws {
        print("Polling rate")
        for hertz in ReportRate.options(device: device, receiverType: session.status.receiverType) {
            try writeAndVerify("\(hertz) Hz") { $0.config.reportRate = ReportRate.encoded[hertz]! }
        }
    }

    func testDebounce() throws {
        print("Debounce")
        for item in language.debounceTimes {
            try writeAndVerify("debounce \(item.text)") { $0.config.debounceMs = item.value }
        }
    }

    func testDpi() throws {
        print("DPI")
        let sensor = device.sensor
        let values = [50, 400, 1250, 3200, 12800, 26000, 26100, 32000]
        try writeAndVerify("6 estágios com valores \(values.prefix(6))") { flash in
            flash.config.stageCount = device.maxStages
            for (index, value) in values.prefix(device.maxStages).enumerated() {
                let encoded = DPI.encode(sensor, value)
                flash.dpiStages[index].raw = encoded.raw
                flash.dpiStages[index].rawY = encoded.raw
                flash.dpiStages[index].extension_ = encoded.extension_
            }
        }
        let decoded = current.dpiStages.prefix(device.maxStages).map {
            DPI.decode(sensor, raw: $0.raw, extension_: $0.extension_)
        }
        report.check("DPI decodificado após releitura = \(decoded)", Array(decoded) == Array(values.prefix(device.maxStages)))
        for value in [26100, 32000, 800] {
            try writeAndVerify("estágio 1 = \(value) DPI") { flash in
                let encoded = DPI.encode(sensor, value)
                flash.dpiStages[0] = DpiStage(raw: encoded.raw, rawY: encoded.raw, extension_: encoded.extension_, color: flash.dpiStages[0].color)
            }
        }
        for count in 1 ... device.maxStages {
            try writeAndVerify("quantidade de estágios = \(count)") { flash in
                flash.config.stageCount = count
                flash.config.currentStage = min(flash.config.currentStage, count - 1)
            }
        }
        for stage in 0 ..< device.maxStages {
            try writeAndVerify("estágio ativo = \(stage + 1)") { $0.config.currentStage = stage }
        }
        try writeAndVerify("cores dos estágios") { flash in
            for index in 0 ..< FlashLayout.dpiStageCount {
                flash.dpiStages[index].color = RGB(UInt8(index * 30), UInt8(255 - index * 30), 0x42)
            }
        }
    }

    func testSensor() throws {
        print("Sensor")
        for item in language.combo("customComboBox_LOD") {
            try writeAndVerify("LOD \(item.text)") { $0.config.liftOffDistance = item.value }
        }
        for item in language.combo("customComboBox_ModeSelect") where item.value != 10 {
            try writeAndVerify("modo do sensor \(item.text)") { $0.config.sensorMode = item.value }
        }
        for enabled in [true, false] {
            try writeAndVerify("motion sync \(enabled)") { $0.config.motionSync = enabled }
            try writeAndVerify("angle snapping \(enabled)") { $0.config.angleSnapping = enabled }
            try writeAndVerify("ripple control \(enabled)") { $0.config.rippleControl = enabled }
            try writeAndVerify("peak performance \(enabled)") { $0.config.peakPerformance = enabled }
        }
        for item in language.combo("customComboBox_FullPerformance") {
            try writeAndVerify("tempo de peak performance \(item.text)") { $0.config.peakPerformanceTime = item.value }
        }
    }

    func testLights() throws {
        print("Luz de DPI e economia de energia")
        for (index, item) in language.combo("customComboBox_DPIEffect").enumerated() {
            try writeAndVerify("efeito de DPI \(item.text)") { flash in
                flash.dpiLed.enabled = index > 0 ? 1 : 0
                if index > 0 { flash.dpiLed.mode = index }
            }
        }
        for brightness in [16, 30, 60, 90, 128, 150, 180, 210, 230, 255] {
            try writeAndVerify("brilho \(brightness)") { $0.dpiLed.brightness = brightness }
        }
        for speed in 1 ... 5 {
            try writeAndVerify("velocidade \(speed)") { $0.dpiLed.speed = speed }
        }
        for item in language.combo("customComboBox_PowerSaveTime") {
            try writeAndVerify("desligar luz após \(item.text)") { $0.config.ledOffTime = item.value }
        }
        for enabled in [true, false] {
            try writeAndVerify("apagar luz ao mover \(enabled)") { $0.config.ledOffWhenMoving = enabled }
        }
        try writeAndVerify("barra de LED (campos da flash)") { flash in
            flash.ledBar.mode = 2
            flash.ledBar.color = RGB(1, 2, 3)
            flash.ledBar.speed = 4
            flash.ledBar.brightness = 5
            flash.ledBar.enabled = 1
        }
    }

    func testButtons() throws {
        print("Botões (o botão 1/clique esquerdo nunca é alterado)")
        let target = 4
        for entry in language.keyFunctions where !entry.hasSubmenu && entry.type != KeyType.shortcut && entry.type != KeyType.fire {
            try writeAndVerify("botão \(target + 1) = \(entry.name)") {
                Bindings.assignSimple(&$0, index: target, type: entry.type, param1: entry.param1, param2: entry.param2)
            }
        }
        for entry in language.keyFunctions where entry.hasSubmenu && entry.type != KeyType.macro {
            for sub in language.subKeyFunctions[entry.type] ?? [] {
                try writeAndVerify("botão \(target + 1) = \(entry.name) → \(sub.name)") { flash in
                    if entry.type == KeyType.shortcut {
                        Bindings.assignMedia(&flash, index: target, usage: sub.value)
                    } else {
                        Bindings.assignSimple(&flash, index: target, type: sub.type, param1: sub.param1, param2: sub.param2)
                    }
                }
            }
        }
        try writeAndVerify("botão \(target + 1) = tecla de disparo 50 ms ×2") {
            Bindings.assignFire(&$0, index: target, intervalMs: 50, times: 2)
        }
        for keys in [["LCtrl", "C"], ["LCtrl", "LShift", "Esc"], ["F5"]] {
            try writeAndVerify("botão \(target + 1) = combo \(keys.joined(separator: "+"))") {
                try Bindings.assignCombo(&$0, index: target, keys: keys.compactMap(KeyCodes.named))
            }
        }
        for dpi in [400, 800, 1600] {
            try writeAndVerify("botão \(target + 1) = DPI lock \(dpi)") {
                Bindings.assignDpiLock(&$0, index: target, sensor: device.sensor, dpi: dpi)
            }
        }
        try writeAndVerify("botão 2 = clique do meio e botão 3 = clique direito") { flash in
            Bindings.assignSimple(&flash, index: 1, type: KeyType.mouse, param1: 0x04, param2: 0)
            Bindings.assignSimple(&flash, index: 2, type: KeyType.mouse, param1: 0x02, param2: 0)
        }
        var protected = current
        protected.keys[0] = Bindings.leftClick
        report.check("proteção do último clique esquerdo",
                     Bindings.wouldRemoveLastLeftClick(protected, index: 0, visibleKeys: device.visibleKeys))
    }

    func testMacros() throws {
        print("Macros")
        let target = 3
        let typing = MacroDefinition(name: "Teste ação", actions: [
            Action(.down, ActionType.keyboard, (0x0B, 0), delayMs: 30),
            Action(.up, ActionType.keyboard, (0x0B, 0), delayMs: 30),
            Action(.down, ActionType.mouse, (0x01, 0), delayMs: 20),
            Action(.up, ActionType.mouse, (0x01, 0), delayMs: 1000),
        ], cycle: 3)
        for cycle in [3, Bindings.cycleUntilThisKeyPressed, Bindings.cycleUntilReleased, Bindings.cycleUntilAnyKeyPressed] {
            var macro = typing
            macro.cycle = cycle
            try writeAndVerify("macro de 4 ações, ciclo \(Bindings.cycleDescription(language, cycle))") {
                Bindings.assignMacro(&$0, index: target, macro: macro)
            }
        }
        let actions: [Action] = (0 ..< FlashLayout.maxMacroActions).map { position in
            let state: KeyState = position % 2 == 0 ? .down : .up
            let usage = UInt8(0x04 + (position / 2) % 26)
            return Action(state, ActionType.keyboard, (usage, 0), delayMs: position * 900)
        }
        let longest = MacroDefinition(name: String(repeating: "M", count: FlashLayout.maxMacroName), actions: actions)
        try writeAndVerify("macro máximo: 70 ações, nome de 30 bytes, atrasos até 62 s") {
            Bindings.assignMacro(&$0, index: target, macro: longest)
        }
    }

    // MARK: Read-only facts

    func testReads() throws {
        print("Leituras")
        report.check("online", try session.isOnline())
        try session.readVersionsAndModes()
        try session.refreshBattery()
        let status = session.status
        report.check("modelo identificado: \(device.name)", device.modelID == 1)
        report.check("receptor: \(ReceiverType.name(status.receiverType))", ReceiverType.names[status.receiverType] != nil)
        report.check("firmware do mouse: \(status.mouseVersion)", !status.mouseVersion.isEmpty)
        report.check("firmware do receptor: \(status.receiverVersion)", !status.receiverVersion.isEmpty)
        report.check("bateria: \(status.batteryLevel.map(String.init) ?? "?")% \(status.voltageMv.map { "\($0) mV" } ?? "")",
                     (status.batteryLevel ?? -1) >= 0)
        report.check("perfil atual: \(status.profileIndex.map { String($0 + 1) } ?? "?")", status.profileIndex != nil)
        report.check("long range lido: \(status.longRange.map(String.init) ?? "n/d")", status.longRange != nil || status.wired)
    }

    func testProfiles(originalProfile: Int) throws {
        print("Perfis")
        let profiles = language.combo("customComboBox_Config").map(\.value)
        for profile in profiles + [originalProfile] {
            try resilient { try session.switchProfile(profile) }
            Thread.sleep(forTimeInterval: 0.3)
            report.check("trocar para perfil \(profile + 1)", try resilient { try session.readCurrentProfile() } == profile)
            _ = try resilient { try session.readFlashMap() }
        }
    }
}

// MARK: Entry point

func connect() throws -> (DeviceSession, Language) {
    let catalog = try CatalogLoader.load()
    guard let session = try DeviceSession.connect(catalog: catalog) else {
        throw HardwareTestFailure(description: "nenhum receptor Kysona encontrado")
    }
    print("Conectado: \(session.status.node!.name) (\(String(format: "%04x:%04x", session.status.node!.vendorID, session.status.node!.productID))) — \(session.status.device!.name), \(ReceiverType.name(session.status.receiverType))")
    return (session, try LanguageLoader.load("3-Português (Brasil).xml"))
}

func timestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter.string(from: Date())
}

func restore(_ session: DeviceSession, suite: HardwareSuite, original: [UInt8]) throws -> Bool {
    print("Restaurando a configuração original…")
    let originalFlash = FlashCodec.decode(original)
    try suite.resilient { try session.write(originalFlash) }
    var after = try suite.resilient { try session.readFullImage() }
    suite.report.check("configuração restaurada (decodificada) idêntica ao backup", FlashCodec.decode(after) == originalFlash)

    let leftovers = differingRanges(after, original)
    if !leftovers.isEmpty {
        let total = leftovers.reduce(0) { $0 + $1.count }
        print("  regravando \(total) bytes brutos fora dos campos (sobras de testes) em \(leftovers.count) faixas")
        for range in leftovers {
            for packet in Packets.writeFlash(address: range.lowerBound, data: Array(original[range])) {
                try suite.resilient { try session.require(packet) }
            }
        }
        after = try suite.resilient { try session.readFullImage() }
    }
    let remaining = differingRanges(after, original)
    let unusedSlots = unusedSlotRanges(originalFlash)
    let outsideUnusedSlots = remaining.filter { range in !unusedSlots.contains { $0.contains(range.lowerBound) && $0.contains(range.upperBound - 1) } }
    suite.report.check("flash idêntica ao backup byte a byte (fora de slots de macro/atalho sem uso)",
                       outsideUnusedSlots.isEmpty, "faixas \(outsideUnusedSlots.prefix(10))")
    for range in remaining where !outsideUnusedSlots.contains(range) {
        print(String(format: "  ℹ︎ resíduo de %d bytes em 0x%04x–0x%04x: slot sem uso por nenhum botão; o firmware não aceita regravá-lo para 0xFF",
                     range.count, range.lowerBound, range.upperBound - 1))
    }
    return outsideUnusedSlots.isEmpty
}

/// Shortcut and macro slots no button points to: the firmware never reads them.
func unusedSlotRanges(_ flash: FlashMap) -> [ClosedRange<Int>] {
    (0 ..< FlashLayout.keyCount).flatMap { index -> [ClosedRange<Int>] in
        var ranges: [ClosedRange<Int>] = []
        if flash.keys[index].type != KeyType.shortcut {
            let start = FlashLayout.shortcutAddress(index)
            ranges.append(start ... start + FlashLayout.shortcutSlotSize - 1)
        }
        if flash.keys[index].type != KeyType.macro {
            let start = FlashLayout.macroAddress(index)
            ranges.append(start ... start + FlashLayout.macroSlotSize - 1)
        }
        return ranges
    }
}

func differingRanges(_ lhs: [UInt8], _ rhs: [UInt8]) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var start: Int?
    for offset in 0 ... lhs.count {
        let differs = offset < lhs.count && lhs[offset] != rhs[offset]
        if differs, start == nil { start = offset }
        if !differs, let first = start {
            ranges.append(first ..< offset)
            start = nil
        }
    }
    return ranges
}

func runFull(backupDirectory: URL) throws -> Int32 {
    let (session, language) = try connect()
    defer { session.close() }
    let suite = HardwareSuite(session: session, language: language)
    try suite.waitUntilOnline()

    let originalProfile = try suite.resilient { try session.readCurrentProfile() } ?? 0
    print("Lendo a flash completa para backup (perfil \(originalProfile + 1))…")
    let started = Date()
    let original = try suite.resilient { try session.readFullImage() }
    try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    let backupURL = backupDirectory.appendingPathComponent("m600-profile\(originalProfile + 1)-\(timestamp()).bin")
    try Data(original).write(to: backupURL)
    print(String(format: "Backup salvo em %@ (%d bytes, %.1f s)", backupURL.path, original.count, Date().timeIntervalSince(started)))

    var restored = false
    do {
        try suite.testReads()
        try suite.testPollingRate()
        try suite.testDebounce()
        try suite.testDpi()
        try suite.testSensor()
        try suite.testLights()
        try suite.testButtons()
        try suite.testMacros()
        restored = try restore(session, suite: suite, original: original)
        try suite.testProfiles(originalProfile: originalProfile)
        let afterProfiles = FlashCodec.decode(try suite.resilient { try session.readFullImage() })
        suite.report.check("configuração do perfil original intacta após trocar perfis", afterProfiles == FlashCodec.decode(original))
    } catch {
        print("ERRO: \(error) — restaurando backup")
        if !restored { _ = try? restore(session, suite: suite, original: original) }
        throw error
    }

    print("\n\(suite.report.passed) verificações OK, \(suite.report.failures.count) falhas")
    suite.report.failures.forEach { print("  falhou: \($0)") }
    return suite.report.failures.isEmpty ? 0 : 1
}

func runRead() throws -> Int32 {
    let (session, language) = try connect()
    defer { session.close() }
    let suite = HardwareSuite(session: session, language: language)
    try suite.waitUntilOnline()
    try suite.testReads()
    let flash = try session.readFlashMap()
    let sensor = suite.device.sensor
    print("Configuração atual:")
    let polling = ReportRate.hertz(forEncoded: flash.config.reportRate).map { "\($0) Hz" } ?? "?"
    print("  polling: \(polling)  debounce: \(flash.config.debounceMs) ms  LOD: \(flash.config.liftOffDistance)")
    let stageValues: [Int] = flash.dpiStages.prefix(flash.config.stageCount).map { DPI.decode(sensor, raw: $0.raw, extension_: $0.extension_) }
    print("  estágios: \(flash.config.stageCount), ativo: \(flash.config.currentStage + 1), DPI: \(stageValues)")
    for index in suite.device.visibleKeyIndices {
        print("  botão \(index + 1): \(Bindings.describe(flash, index: index, language: language, sensor: sensor))")
    }
    return 0
}

func runRestore(_ url: URL) throws -> Int32 {
    let (session, language) = try connect()
    defer { session.close() }
    let suite = HardwareSuite(session: session, language: language)
    try suite.waitUntilOnline()
    let original = [UInt8](try Data(contentsOf: url))
    guard original.count == FlashLayout.size else { throw HardwareTestFailure(description: "backup inválido") }
    _ = try suite.resilient { try session.readFullImage() }
    return try restore(session, suite: suite, original: original) ? 0 : 1
}

func runDump(address: Int, length: Int) throws -> Int32 {
    let (session, language) = try connect()
    defer { session.close() }
    let suite = HardwareSuite(session: session, language: language)
    try suite.waitUntilOnline()
    let data = try suite.resilient { try session.readRange(address: address, length: length) }
    for row in stride(from: 0, to: data.count, by: 16) {
        let line = data[row ..< min(row + 16, data.count)].map { String(format: "%02x", $0) }.joined(separator: " ")
        print(String(format: "%04x  ", address + row) + line)
    }
    return 0
}

/// Exercises the asynchronous path the app uses: MouseController, its queue and the device events.
func runController() throws -> Int32 {
    let catalog = try CatalogLoader.load()
    let report = Report()
    var status = DeviceStatus()
    var flashes: [FlashMap] = []
    var errors: [String] = []
    let controller = MouseController(catalog: catalog, listener: ControllerListener(
        onStatus: { status = $0 }, onFlash: { flashes.append($0) }, onPairState: { _ in }, onError: { errors.append($0) }))

    func pump(until condition: () -> Bool, seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    controller.start()
    defer { controller.stop() }
    print("Controller (mova o mouse se ele estiver dormindo)")
    report.check("conecta e carrega a configuração", pump(until: { status.link == .ready && !flashes.isEmpty }, seconds: 60), "link=\(status.link)")
    guard let original = flashes.last else { return 1 }
    report.check("status publicado: \(status.device?.name ?? "?"), bateria \(status.batteryLevel ?? -1)%, firmware \(status.mouseVersion)",
                 status.device != nil && status.batteryLevel != nil)

    var changed = original
    changed.config.debounceMs = original.config.debounceMs == 4 ? 5 : 4
    changed.config.angleSnapping.toggle()
    controller.apply(changed)
    flashes.removeAll()
    controller.refresh()
    report.check("apply() grava e refresh() relê o valor novo", pump(until: { flashes.last == changed }, seconds: 30),
                 "\(flashes.last.map { "\($0.config.debounceMs) ms / \($0.config.angleSnapping)" } ?? "sem leitura")")

    controller.apply(original)
    flashes.removeAll()
    controller.refresh()
    report.check("configuração original restaurada pelo controller", pump(until: { flashes.last == original }, seconds: 30))

    print("Aperte o botão de DPI do mouse (botão 6) nos próximos 20 s para testar a sincronização ao vivo…")
    flashes.removeAll()
    let stageChanged = pump(until: { flashes.contains { $0.config.currentStage != original.config.currentStage } }, seconds: 20)
    if stageChanged {
        report.check("evento do mouse (troca de DPI pelo botão) refletido no app: estágio \(flashes.last!.config.currentStage + 1)", true)
        var back = flashes.last!
        back.config.currentStage = original.config.currentStage
        controller.apply(back)
        flashes.removeAll()
        controller.refresh()
        report.check("estágio de DPI original restaurado", pump(until: { flashes.last?.config.currentStage == original.config.currentStage }, seconds: 30))
    } else {
        print("  – sincronização ao vivo não testada (botão não pressionado)")
    }
    report.check("nenhum erro reportado pelo controller", errors.isEmpty, "\(errors)")
    print("\n\(report.passed) verificações OK, \(report.failures.count) falhas")
    return report.failures.isEmpty ? 0 : 1
}

let arguments = CommandLine.arguments
do {
    switch arguments.dropFirst().first {
    case "--read":
        exit(try runRead())
    case "--full" where arguments.count > 2:
        exit(try runFull(backupDirectory: URL(fileURLWithPath: arguments[2])))
    case "--controller":
        exit(try runController())
    case "--dump" where arguments.count > 3:
        exit(try runDump(address: Int(arguments[2], radix: 16) ?? 0, length: Int(arguments[3], radix: 16) ?? 0))
    case "--restore" where arguments.count > 2:
        exit(try runRestore(URL(fileURLWithPath: arguments[2])))
    default:
        print("uso: kysona-hwtest --read | --full <pasta de backup> | --restore <backup.bin> | --controller | --dump <endereço hex> <tamanho hex>")
        exit(2)
    }
} catch {
    print("ERRO: \(error)")
    exit(1)
}
