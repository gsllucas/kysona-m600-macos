import Foundation

public struct KeyLayout: Equatable {
    public let x: Int
    public let y: Int
    public let type: Int
    public let param1: Int
    public let param2: Int
}

public struct DpiRange: Equatable {
    public let minimum: Int
    public let maximum: Int
    public let step: Int
}

public struct SensorSpec: Equatable {
    public let model: String
    public let ranges: [DpiRange]
    public let extensionFlag: Int
    public let discreteTable: [Int: Int]
    public let capabilities: Set<String>

    public var minimum: Int { ranges.first?.minimum ?? 50 }
    public var maximum: Int { ranges.last?.maximum ?? 50 }

    public func supports(_ capability: String) -> Bool {
        capabilities.contains(capability)
    }
}

public struct DeviceProfile: Equatable {
    public let modelID: Int
    public let name: String
    public let imageIndex: Int
    public let visibleKeys: Int
    public let sideKeysVisible: Bool
    public let defaultStage: Int
    public let maxStages: Int
    public let sensor: SensorSpec
    public let defaultDpi: [Int]
    public let defaultColors: [RGB]
    public let defaultDebounce: Int
    public let keyLayout: [KeyLayout]
    public let sensorDefaults: [Int]
    public let lightDefaults: [Int]
    public let hasLightBar: Bool
    public let advanced: [Int]
    public let batteryCurve: [Int]

    public var supportsLongRange: Bool { (advanced.first ?? -1) >= 0 }
    public var defaultLongRange: Bool { supportsLongRange && advanced[0] > 0 }
    public var supportsDongleLed: Bool { advanced.count > 1 && advanced[1] >= 0 }

    public static let sideKeyIndices = [14, 15]

    public var visibleKeyIndices: [Int] {
        Array(0 ..< visibleKeys) + (sideKeysVisible ? Self.sideKeyIndices : [])
    }
}

public struct DriverCatalog {
    public let brand: String
    public let version: String
    public let vendorID: Int
    public let wiredProductIDs: [Int]
    public let dongleProductIDs: [Int]
    public let companyID: Int
    public let devices: [DeviceProfile]

    public var productIDs: [Int] { dongleProductIDs + wiredProductIDs }

    public func device(modelID: Int) -> DeviceProfile? {
        devices.first { $0.modelID == modelID }
    }
}

public enum ReceiverType {
    public static let names = [0: "Wireless1K", 1: "Wireless4K", 2: "Wired1K", 3: "Wired8K", 4: "Wireless2K"]

    public static func name(_ receiverType: Int) -> String {
        names[receiverType] ?? "Wireless1K"
    }

    public static func isWired(_ receiverType: Int) -> Bool {
        !name(receiverType).contains("Wireless")
    }
}

public enum ReportRate {
    /// Polling rate in Hz to the byte stored in flash.
    public static let encoded: [Int: Int] = [125: 8, 250: 4, 500: 2, 1000: 1, 2000: 16, 4000: 32, 8000: 64]
    public static let highSpeedEncoded: Set<Int> = [16, 32, 64]

    public static func hertz(forEncoded value: Int) -> Int? {
        encoded.first { $0.value == value }?.key
    }

    /// Polling rates offered by the vendor UI for this receiver, as in `_3In1.UpdateUI`.
    public static func options(device: DeviceProfile, receiverType: Int) -> [Int] {
        let name = ReceiverType.name(receiverType)
        let rateSlots = device.sensorDefaults.first ?? 4
        var rates = [125, 250, 500, 1000]
        if ["2K", "4K", "8K"].contains(where: name.contains), rateSlots > 4 { rates.append(2000) }
        if ["4K", "8K"].contains(where: name.contains), rateSlots > 5 { rates.append(4000) }
        if name.contains("8K"), rateSlots > 6 { rates.append(8000) }
        return rates
    }
}

public enum CatalogError: Error {
    case missingKey(String)
    case invalidValue(String)
}

public enum CatalogLoader {
    public static func load() throws -> DriverCatalog {
        let ini = IniFile(try VendorResources.text("Config.ini"))
        let header = try VendorResources.text("driver_sensor.h")
        let option = try ini.section("Option")
        let brand = try option.value("Company")
        let deviceSections = ini.sectionNames
            .filter { $0.hasPrefix("Device") }
            .sorted { (Int($0.dropFirst(6)) ?? 0) < (Int($1.dropFirst(6)) ?? 0) }
        return DriverCatalog(
            brand: brand,
            version: try option.value("Version"),
            vendorID: try hex(decodeSecret(option.value("VID"), prefix: brand)),
            wiredProductIDs: try decodeSecret(option.value("M_PID"), prefix: brand).split(separator: ",").map { try hex(String($0)) },
            dongleProductIDs: try decodeSecret(option.value("D_PID"), prefix: brand).split(separator: ",").map { try hex(String($0)) },
            companyID: try integer(decodeSecret(option.value("CID"), prefix: option.value("DriveName"))),
            devices: try deviceSections.map { try device(ini.section($0), header: header) }
        )
    }

    private static func device(_ section: IniSection, header: String) throws -> DeviceProfile {
        let keys = try (1 ... 16).map { index -> KeyLayout in
            let values = try integers(section.value("KeyParam\(index)"))
            guard values.count >= 5 else { throw CatalogError.invalidValue("KeyParam\(index)") }
            return KeyLayout(x: values[0], y: values[1], type: values[2], param1: values[3], param2: values[4])
        }
        let keyNumber = try integer(section.value("KeyNumber"))
        let modelID = try integer(section.value("MID"))
        return DeviceProfile(
            modelID: modelID,
            name: try section.value("DeviceName"),
            imageIndex: modelID,
            visibleKeys: keyNumber / 10,
            sideKeysVisible: keyNumber % 10 == 1,
            defaultStage: try integer(section.value("DefaultDPI")) - 1,
            maxStages: try integer(section.value("DPIMaxGrade")),
            sensor: try sensor(section, header: header),
            defaultDpi: try integers(section.value("DPIGrade")),
            defaultColors: colors(try integers(section.value("DPIColor"))),
            defaultDebounce: try integer(section.value("KeyDebounceTime")),
            keyLayout: keys,
            sensorDefaults: try integers(section.value("SensorUI")),
            lightDefaults: try integers(section.value("LightUI")),
            hasLightBar: (Int(section.optional("DisplayLight") ?? "0") ?? 0) > 0,
            advanced: try integers(section.optional("Advanced") ?? "-1,-1"),
            batteryCurve: try integers(section.optional("BatteryParam") ?? "")
        )
    }

    private static func sensor(_ section: IniSection, header: String) throws -> SensorSpec {
        let model = try decodeSecret(section.value("Sensor"))
        let values = try section.value("DPIRange").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let ranges = try stride(from: 0, to: values.count - 2, by: 3).map { index in
            DpiRange(minimum: try integer(values[index]), maximum: try integer(values[index + 1]), step: try integer(values[index + 2]))
        }
        return SensorSpec(
            model: model,
            ranges: ranges,
            extensionFlag: try integer(values.last ?? "0"),
            discreteTable: discreteTable(header, model: model),
            capabilities: capabilities(header, model: model)
        )
    }

    static func capabilities(_ header: String, model: String) -> Set<String> {
        let pattern = try! NSRegularExpression(pattern: #"^#define\s+SUPPORT_(\w+)\s+([\d,\s]+)"#)
        var result = Set<String>()
        for line in header.components(separatedBy: .newlines) {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = pattern.firstMatch(in: line, range: range),
                  let name = Range(match.range(at: 1), in: line),
                  let models = Range(match.range(at: 2), in: line) else { continue }
            let listed = line[models].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if listed.contains(model) {
                result.insert(String(line[name]))
            }
        }
        return result
    }

    static func discreteTable(_ header: String, model: String) -> [Int: Int] {
        let pattern = try! NSRegularExpression(pattern: #"#define\s+SENSOR_(\w+?)_DPI_(\d+)\s+(0x[0-9A-Fa-f]+|\d+)"#)
        var table: [Int: Int] = [:]
        let range = NSRange(header.startIndex..., in: header)
        for match in pattern.matches(in: header, range: range) {
            guard let sensor = Range(match.range(at: 1), in: header), String(header[sensor]) == model,
                  let dpi = Range(match.range(at: 2), in: header),
                  let raw = Range(match.range(at: 3), in: header),
                  let dpiValue = Int(header[dpi]),
                  let rawValue = try? integer(String(header[raw])) else { continue }
            table[dpiValue] = rawValue
        }
        return table
    }

    private static func decodeSecret(_ value: String, prefix: String = "") throws -> String {
        guard let data = Data(base64Encoded: value), let text = String(data: data, encoding: .utf8) else {
            throw CatalogError.invalidValue(value)
        }
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    private static func integer(_ value: String) throws -> Int {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let parsed = trimmed.lowercased().hasPrefix("0x") ? Int(trimmed.dropFirst(2), radix: 16) : Int(trimmed)
        guard let parsed else { throw CatalogError.invalidValue(value) }
        return parsed
    }

    private static func hex(_ value: String) throws -> Int {
        guard let parsed = Int(value.trimmingCharacters(in: .whitespaces), radix: 16) else {
            throw CatalogError.invalidValue(value)
        }
        return parsed
    }

    private static func integers(_ value: String) throws -> [Int] {
        try value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map(integer)
    }

    private static func colors(_ channels: [Int]) -> [RGB] {
        stride(from: 0, to: channels.count - 2, by: 3).map {
            RGB(UInt8(clamping: channels[$0]), UInt8(clamping: channels[$0 + 1]), UInt8(clamping: channels[$0 + 2]))
        }
    }
}

struct IniSection {
    let values: [String: String]

    func value(_ key: String) throws -> String {
        guard let value = values[key] else { throw CatalogError.missingKey(key) }
        return value
    }

    func optional(_ key: String) -> String? { values[key] }
}

struct IniFile {
    private(set) var sectionNames: [String] = []
    private var sections: [String: [String: String]] = [:]

    init(_ text: String) {
        var current: String?
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast())
                if sections[name] == nil {
                    sectionNames.append(name)
                    sections[name] = [:]
                }
                current = name
            } else if let current, let separator = line.firstIndex(of: "=") {
                let key = line[..<separator].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                sections[current]?[key] = value
            }
        }
    }

    func section(_ name: String) throws -> IniSection {
        guard let values = sections[name] else { throw CatalogError.missingKey(name) }
        return IniSection(values: values)
    }
}
