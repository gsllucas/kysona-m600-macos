import Foundation

public struct Preferences: Equatable {
    public var languageFile: String = ""
    public var macros: [MacroDefinition] = []

    public init(languageFile: String = "", macros: [MacroDefinition] = []) {
        self.languageFile = languageFile
        self.macros = macros
    }
}

public enum ConfigFileError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case unrecognized
    case otherDevice
    case noLeftClick

    public var errorDescription: String? {
        switch self {
        case .unreadable(let reason): return reason
        case .unrecognized: return "unrecognized configuration file"
        case .otherDevice: return "configuration belongs to another device"
        case .noLeftClick: return "configuration has no left click button"
        }
    }
}

public enum MacroFileError: Error, Equatable {
    case invalid
}

/// User data on disk: preferences and macro library (JSON compatible with the Linux port),
/// and configuration files (same `kysona-linux-config` format, so files move between ports).
public struct Storage {
    public static let configFileFormat = "kysona-linux-config"
    public static let configFileVersion = 1
    static let maxCycleValue = 255

    public let directory: URL

    public init(directory: URL = Storage.defaultDirectory) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KysonaM600", isDirectory: true)
    }

    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }

    // MARK: Preferences

    public func loadPreferences() -> Preferences {
        guard let data = try? Data(contentsOf: settingsURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Preferences()
        }
        let macros = (object["macros"] as? [Any] ?? []).compactMap { try? Self.macro(from: $0) }
        return Preferences(languageFile: object["language_file"] as? String ?? "", macros: macros)
    }

    public func save(_ preferences: Preferences) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let object: [String: Any] = [
            "language_file": preferences.languageFile,
            "macros": preferences.macros.map(Self.dictionary),
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsURL, options: .atomic)
    }

    // MARK: Macro files

    public static func exportMacro(_ macro: MacroDefinition, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: dictionary(macro), options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    public static func importMacro(from url: URL) throws -> MacroDefinition {
        try macro(from: JSONSerialization.jsonObject(with: Data(contentsOf: url)))
    }

    static func dictionary(_ macro: MacroDefinition) -> [String: Any] {
        [
            "name": macro.name,
            "cycle": macro.cycle,
            "actions": macro.actions.map { action -> [String: Any] in
                ["state": action.state.rawValue, "type": action.type, "value": [Int(action.value.0), Int(action.value.1)], "delay": action.delayMs]
            },
        ]
    }

    static func macro(from object: Any) throws -> MacroDefinition {
        guard let data = object as? [String: Any] else { throw MacroFileError.invalid }
        let items = data["actions"] as? [Any] ?? []
        guard items.count <= FlashLayout.maxMacroActions else { throw MacroFileError.invalid }
        let cycle = (data["cycle"] as? Int ?? 1).clamped(to: 1 ... maxCycleValue)
        return MacroDefinition(
            name: fitMacroName(String(describing: data["name"] ?? "")),
            actions: try items.map(action),
            cycle: cycle
        )
    }

    private static func action(_ object: Any) throws -> Action {
        guard let item = object as? [String: Any],
              let rawState = item["state"] as? Int, let state = KeyState(rawValue: rawState),
              let type = item["type"] as? Int, ActionType.all.contains(type),
              let value = item["value"] as? [Int], value.count >= 2,
              let delay = item["delay"] as? Int else { throw MacroFileError.invalid }
        return Action(state, type, (UInt8(value[0] & 0xFF), UInt8(value[1] & 0xFF)),
                      delayMs: delay.clamped(to: 0 ... FlashLayout.maxMacroDelayMs))
    }

    // MARK: Configuration files

    public static func exportConfig(_ flash: FlashMap, device: DeviceProfile, to url: URL) throws {
        let payload: [String: Any] = [
            "format": configFileFormat,
            "version": configFileVersion,
            "model_id": device.modelID,
            "sensor": device.sensor.model,
            "flash": FlashCodec.encodeImage(flash).map { String(format: "%02x", $0) }.joined(),
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    public static func importConfig(from url: URL, device: DeviceProfile) throws -> FlashMap {
        let payload: [String: Any]
        do {
            payload = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        } catch {
            throw ConfigFileError.unreadable(error.localizedDescription)
        }
        guard payload["format"] as? String == configFileFormat,
              let hex = payload["flash"] as? String,
              let image = bytes(fromHex: hex), image.count == FlashLayout.size else {
            throw ConfigFileError.unrecognized
        }
        guard payload["sensor"] as? String == device.sensor.model, payload["model_id"] as? Int == device.modelID else {
            throw ConfigFileError.otherDevice
        }
        return try sanitized(FlashCodec.decode(image), device: device)
    }

    private static func sanitized(_ decoded: FlashMap, device: DeviceProfile) throws -> FlashMap {
        var flash = decoded
        flash.config.stageCount = flash.config.stageCount.clamped(to: 1 ... device.maxStages)
        flash.config.currentStage = flash.config.currentStage.clamped(to: 0 ... flash.config.stageCount - 1)
        for index in flash.keys.indices where !KeyType.all.contains(flash.keys[index].type) {
            flash.keys[index] = KeyFunction()
        }
        guard (0 ..< device.visibleKeys).contains(where: { Bindings.isLeftClick(flash.keys[$0]) }) else {
            throw ConfigFileError.noLeftClick
        }
        return flash
    }

    private static func bytes(fromHex hex: String) -> [UInt8]? {
        let characters = Array(hex.utf8)
        guard characters.count % 2 == 0 else { return nil }
        var result = [UInt8]()
        result.reserveCapacity(characters.count / 2)
        for index in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(decoding: characters[index ..< index + 2], as: UTF8.self), radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }
}
