import XCTest
@testable import KysonaCore

private func bytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).map {
        let start = hex.index(hex.startIndex, offsetBy: $0)
        return UInt8(hex[start ..< hex.index(start, offsetBy: 2)], radix: 16)!
    }
}

private func hex(_ data: [UInt8]) -> String { data.map { String(format: "%02x", $0) }.joined() }

/// Frames captured from a real KYSONA M600 receiver (on Linux and on this Mac).
private let versionResponse = bytes("0812000000020115000000000000000023")
private let batteryResponse = bytes("08040000000264001020000000000000b3")
private let flashResponse = bytes("08080000000a084d025301540055005592")
private let identifyResponse = bytes("08010000000825080d11220100000000d6")

final class ProtocolTests: XCTestCase {
    func testRequestMatchesVendorDllLayout() {
        XCTAssertEqual(hex(Packet(.readVersion).encode()), "081200000000000000000000000000003b")
    }

    func testReadFlashRequest() {
        let frame = Packets.readFlash(address: 0x60, length: 10)[0].encode()
        XCTAssertEqual(Array(frame[0 ..< 6]), [0x08, 0x08, 0x00, 0x00, 0x60, 0x0A])
        XCTAssertEqual(frame[16], checksum(frame[0 ..< 16]))
    }

    func testDecodesCapturedResponses() throws {
        let version = try XCTUnwrap(Packet.decode(versionResponse))
        XCTAssertEqual(version.data, [0x01, 0x15])
        XCTAssertEqual(formatVersion(0x0115), "v1.15")
        let battery = try XCTUnwrap(Packet.decode(batteryResponse))
        XCTAssertEqual(battery.data[0], 100)
        XCTAssertEqual((Int(battery.payload[2]) << 8) | Int(battery.payload[3]), 4128)
        let identify = try XCTUnwrap(Packet.decode(identifyResponse))
        XCTAssertEqual(Array(identify.data[4 ..< 7]), [0x22, 0x01, 0x00])
    }

    func testRejectsCorruptedFrame() {
        var corrupted = versionResponse
        corrupted[7] ^= 0xFF
        XCTAssertNil(Packet.decode(corrupted))
    }

    func testWriteFlashSplitsInTenByteChunks() {
        let packets = Packets.writeFlash(address: 0x300, data: Array(0 ..< 23))
        XCTAssertEqual(packets.map(\.address), [0x300, 0x30A, 0x314])
        XCTAssertEqual(packets.last?.declaredLength, 3)
    }

    func testMaintenanceCommandLayouts() {
        XCTAssertEqual(Array(Packets.enterPairOnlyCID(0x22).encode()[0 ..< 9]), [0x08, 0x05, 0, 0, 0, 0x02, 0, 0, 0x22])
        XCTAssertEqual(Array(Packets.setLongRange(true).encode()[0 ..< 7]), [0x08, 0x16, 0, 0, 0, 0x0A, 0x01])
        XCTAssertEqual(Array(Packets.setCurrentConfig(2).encode()[0 ..< 7]), [0x08, 0x0F, 0, 0, 0, 0x01, 0x02])
        XCTAssertEqual(Array(Packet(.clearSetting).encode()[0 ..< 6]), [0x08, 0x09, 0, 0, 0, 0])
        XCTAssertEqual(Array(Packets.pcDriverStatus(active: true).encode()[0 ..< 7]), [0x08, 0x02, 0, 0, 0, 0x01, 0x01])
    }
}

final class FlashMapTests: XCTestCase {
    func testParsesCapturedConfigHead() throws {
        let response = try XCTUnwrap(Packet.decode(flashResponse))
        var image = [UInt8](repeating: 0, count: FlashLayout.size)
        image.replaceSubrange(0 ..< 10, with: response.data)
        let flash = FlashCodec.decode(image)
        XCTAssertEqual(flash.config.reportRate, 8)
        XCTAssertEqual(flash.config.stageCount, 2)
        XCTAssertEqual(flash.config.currentStage, 1)
    }

    func testRoundTrip() {
        var flash = FlashMap()
        flash.config.reportRate = 2
        flash.config.debounceMs = 4
        flash.config.angleSnapping = true
        flash.dpiStages[3] = DpiStage(raw: 31, rawY: 31, extension_: 0, color: RGB(1, 2, 3))
        flash.keys[4] = KeyFunction(KeyType.macro, 4, Bindings.cycleUntilReleased)
        flash.macros[4] = Macro(name: "Test", actions: [
            Action(.down, ActionType.keyboard, (0x04, 0), delayMs: 25),
            Action(.up, ActionType.keyboard, (0x04, 0), delayMs: 300),
        ])
        flash.shortcuts[2] = Shortcut([Action(.down, ActionType.media, (0xE9, 0)), Action(.up, ActionType.media, (0xE9, 0))])
        flash.ledBar.color = RGB(10, 20, 30)
        XCTAssertEqual(FlashCodec.decode(FlashCodec.encodeImage(flash)), flash)
    }

    func testOnlyChangedFieldsAreWritten() {
        let before = FlashMap()
        var after = before
        after.config.motionSync = false
        let changes = FlashCodec.changedFields(from: before, to: after)
        XCTAssertEqual(changes.map(\.address), [0xAB])
        XCTAssertEqual(changes.first?.data, [0, 0x55])
    }

    func testKeysAreWrittenAfterTheirSlots() {
        let before = FlashMap()
        var after = before
        Bindings.assignMedia(&after, index: 3, usage: 0xE2)
        XCTAssertEqual(FlashCodec.changedFields(from: before, to: after).map(\.address),
                       [FlashLayout.shortcutAddress(3), FlashLayout.keys + 12])
    }

    func testBadChecksumFallsBackToDefaults() {
        let flash = FlashCodec.decode([UInt8](repeating: 0, count: FlashLayout.size))
        XCTAssertEqual(flash.config.debounceMs, 8)
        XCTAssertTrue(flash.config.motionSync)
    }

    func testMacroNameIsCutOnCharacterBoundary() {
        XCTAssertEqual(fitMacroName(String(repeating: "é", count: 20)).utf8.count, 30)
        XCTAssertEqual(fitMacroName("a" + String(repeating: "é", count: 20)).utf8.count, 29)
    }
}

final class DpiTests: XCTestCase {
    private var sensor: SensorSpec!

    override func setUpWithError() throws {
        sensor = try XCTUnwrap(CatalogLoader.load().device(modelID: 1)).sensor
    }

    func testRoundTripOverWholeRange() {
        for value in DPI.stepValues(sensor) {
            let encoded = DPI.encode(sensor, value)
            XCTAssertEqual(DPI.decode(sensor, raw: encoded.raw, extension_: encoded.extension_), value, "\(value)")
        }
    }

    func testHighRangeUsesMultiplier() {
        XCTAssertNotEqual(DPI.encode(sensor, 32000).extension_ & 0x11, 0)
    }

    func testSnap() {
        XCTAssertEqual(DPI.snap(sensor, 26040), 26000)
        XCTAssertEqual(DPI.snap(sensor, 26140), 26100)
        XCTAssertEqual(DPI.snap(sensor, 10), 50)
        XCTAssertEqual(DPI.snap(sensor, 1234), 1250)
    }
}

final class CatalogTests: XCTestCase {
    func testM600Profile() throws {
        let catalog = try CatalogLoader.load()
        XCTAssertEqual(catalog.vendorID, 0x3554)
        XCTAssertTrue(catalog.dongleProductIDs.contains(0xF57C))
        XCTAssertEqual(catalog.companyID, 0x22)
        let device = try XCTUnwrap(catalog.device(modelID: 1))
        XCTAssertEqual(device.name, "M600")
        XCTAssertEqual(device.visibleKeys, 6)
        XCTAssertEqual(device.sensor.model, "3395")
        XCTAssertTrue(device.sensor.supports("MOTION_SYNC"))
        XCTAssertTrue(device.supportsLongRange)
        XCTAssertFalse(device.supportsDongleLed)
        XCTAssertFalse(device.hasLightBar)
        XCTAssertEqual(ReportRate.options(device: device, receiverType: 0), [125, 250, 500, 1000])
        XCTAssertEqual(catalog.devices.count, 4)
    }

    func testPortugueseCoversEveryEnglishText() throws {
        let english = try LanguageLoader.load("0-English.xml")
        let portuguese = try LanguageLoader.load("3-Português (Brasil).xml")
        XCTAssertEqual(portuguese.displayName, "Português (Brasil)")
        XCTAssertEqual(Set(portuguese.texts.keys), Set(english.texts.keys))
        XCTAssertEqual(portuguese.comboBoxes.mapValues { $0.map(\.value) }, english.comboBoxes.mapValues { $0.map(\.value) })
        XCTAssertEqual(portuguese.keyFunctions.map { [$0.type, $0.value] }, english.keyFunctions.map { [$0.type, $0.value] })
        XCTAssertEqual(portuguese.debounceTimes.map(\.value), english.debounceTimes.map(\.value))
        XCTAssertEqual(portuguese.text("App_TabSettings"), "Configurações")
    }

    func testLanguageFollowsSystemLocale() {
        XCTAssertEqual(LanguageLoader.language(forLocale: "pt_BR"), "3-Português (Brasil).xml")
        XCTAssertEqual(LanguageLoader.language(forLocale: "pt-PT"), "3-Português (Brasil).xml")
        XCTAssertEqual(LanguageLoader.language(forLocale: "ko_KR"), "1-한국어.xml")
        XCTAssertEqual(LanguageLoader.language(forLocale: "en_US"), "0-English.xml")
        XCTAssertEqual(LanguageLoader.language(forLocale: nil), "0-English.xml")
    }

    func testLanguagesLoad() throws {
        XCTAssertEqual(LanguageLoader.availableLanguages().count, 4)
        for file in LanguageLoader.availableLanguages() {
            let language = try LanguageLoader.load(file)
            XCTAssertFalse(language.keyFunctions.isEmpty, file)
            XCTAssertNotNil(language.comboBoxes["customComboBox_LOD"], file)
            XCTAssertFalse(language.debounceTimes.isEmpty, file)
        }
    }

    func testComboValuesAreDecimalUnlessHex() throws {
        let english = try LanguageLoader.load("0-English.xml")
        XCTAssertEqual(english.combo("customComboBox_ModeSelect").map(\.value), [0, 1, 10])
        XCTAssertEqual(english.combo("customComboBox_InsertEvent").first?.value, 0x400000)
    }
}

final class BindingTests: XCTestCase {
    func testComboPressesThenReleasesInReverse() throws {
        var flash = FlashMap()
        try Bindings.assignCombo(&flash, index: 0, keys: [KeyCodes.named("LCtrl")!, KeyCodes.named("C")!])
        let states = flash.shortcuts[0].actions.map { [$0.state.rawValue, $0.type, Int($0.value.0)] }
        XCTAssertEqual(states, [[0, 0, 1], [0, 1, 6], [1, 1, 6], [1, 0, 1]])
    }

    func testComboRejectsTooManyKeys() {
        var flash = FlashMap()
        let keys = ["A", "B", "C", "D"].compactMap(KeyCodes.named)
        XCTAssertThrowsError(try Bindings.assignCombo(&flash, index: 0, keys: keys))
    }

    func testLastLeftClickIsProtected() {
        var flash = FlashMap()
        flash.keys[0] = Bindings.leftClick
        XCTAssertTrue(Bindings.wouldRemoveLastLeftClick(flash, index: 0, visibleKeys: 6))
        flash.keys[5] = Bindings.leftClick
        XCTAssertFalse(Bindings.wouldRemoveLastLeftClick(flash, index: 0, visibleKeys: 6))
    }

    func testDescribeBindings() throws {
        let language = try LanguageLoader.load("0-English.xml")
        let sensor = try XCTUnwrap(CatalogLoader.load().device(modelID: 1)).sensor
        var flash = FlashMap()
        flash.keys[0] = Bindings.leftClick
        Bindings.assignMedia(&flash, index: 1, usage: 0xE9)
        Bindings.assignFire(&flash, index: 2, intervalMs: 5, times: 9)
        Bindings.assignDpiLock(&flash, index: 3, sensor: sensor, dpi: 800)
        try Bindings.assignCombo(&flash, index: 4, keys: [KeyCodes.named("LCtrl")!, KeyCodes.named("C")!])
        XCTAssertEqual(Bindings.describe(flash, index: 0, language: language, sensor: sensor), "Left Button")
        XCTAssertEqual(Bindings.describe(flash, index: 1, language: language, sensor: sensor), "Volume Up")
        XCTAssertEqual(Bindings.describe(flash, index: 2, language: language, sensor: sensor), "Fire key (10 ms, ×3)")
        XCTAssertEqual(Bindings.describe(flash, index: 3, language: language, sensor: sensor), "DPI Lock-800")
        XCTAssertEqual(Bindings.describe(flash, index: 4, language: language, sensor: sensor), "LCtrl + C")
    }

    func testMacVirtualKeyTranslation() {
        XCTAssertEqual(KeyCodes.fromVirtualKeyCode(0x00)?.name, "A")
        XCTAssertEqual(KeyCodes.fromVirtualKeyCode(0x00)?.code, 0x04)
        XCTAssertEqual(KeyCodes.fromVirtualKeyCode(0x37)?.type, ActionType.modifier)
        XCTAssertEqual(KeyCodes.fromVirtualKeyCode(0x7E)?.code, 0x52)
        XCTAssertEqual(KeyCodes.modifierIsPressed(virtualKeyCode: 0x38, modifierFlags: 0x20102), true)
        XCTAssertEqual(KeyCodes.modifierIsPressed(virtualKeyCode: 0x3C, modifierFlags: 0x20102), false)
    }
}

final class StorageTests: XCTestCase {
    private var directory: URL!
    private var device: DeviceProfile!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        device = try XCTUnwrap(CatalogLoader.load().device(modelID: 1))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testPreferencesRoundTrip() throws {
        let storage = Storage(directory: directory)
        let macro = MacroDefinition(name: "Copy", actions: [Action(.down, ActionType.keyboard, (6, 0), delayMs: 50)], cycle: 3)
        try storage.save(Preferences(languageFile: "0-English.xml", macros: [macro]))
        XCTAssertEqual(storage.loadPreferences(), Preferences(languageFile: "0-English.xml", macros: [macro]))
    }

    func testMissingPreferencesUseDefaults() {
        XCTAssertEqual(Storage(directory: directory).loadPreferences(), Preferences())
    }

    func testReadsLinuxMacroExport() throws {
        let url = directory.appendingPathComponent("macro.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try #"{"name": "Linux", "cycle": 254, "actions": [{"state": 0, "type": 4, "value": [1, 0], "delay": 12}, {"state": 1, "type": 4, "value": [1, 0], "delay": 70000}]}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let macro = try Storage.importMacro(from: url)
        XCTAssertEqual(macro.cycle, 254)
        XCTAssertEqual(macro.actions.last?.delayMs, FlashLayout.maxMacroDelayMs)
    }

    func testConfigExportImport() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("config.json")
        var flash = FlashMap()
        flash.keys[0] = Bindings.leftClick
        flash.config.debounceMs = 3
        try Storage.exportConfig(flash, device: device, to: url)
        XCTAssertEqual(try Storage.importConfig(from: url, device: device), flash)
    }

    func testConfigWithoutLeftClickIsRejected() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("config.json")
        try Storage.exportConfig(FlashMap(), device: device, to: url)
        XCTAssertThrowsError(try Storage.importConfig(from: url, device: device)) {
            XCTAssertEqual($0 as? ConfigFileError, .noLeftClick)
        }
    }

    func testConfigOfAnotherDeviceIsRejected() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("config.json")
        var flash = FlashMap()
        flash.keys[0] = Bindings.leftClick
        let other = try XCTUnwrap(CatalogLoader.load().device(modelID: 2))
        try Storage.exportConfig(flash, device: other, to: url)
        XCTAssertThrowsError(try Storage.importConfig(from: url, device: device)) {
            XCTAssertEqual($0 as? ConfigFileError, .otherDevice)
        }
    }
}
