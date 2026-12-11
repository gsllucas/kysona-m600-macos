import Foundation

public struct KeyFunctionEntry: Equatable, Hashable {
    public let name: String
    public let type: Int
    public let value: Int
    public let hasSubmenu: Bool

    public var param1: Int { value & 0xFF }
    public var param2: Int { (value >> 8) & 0xFF }
}

public struct ComboItem: Equatable, Hashable {
    public let value: Int
    public let text: String
}

/// Vendor language file (Language/*.xml) exposed as a lookup table.
public struct Language {
    public let fileName: String
    public let displayName: String
    public var texts: [String: String] = [:]
    public var comboBoxes: [String: [ComboItem]] = [:]
    public var keyFunctions: [KeyFunctionEntry] = []
    public var subKeyFunctions: [Int: [KeyFunctionEntry]] = [:]
    public var debounceTimes: [ComboItem] = []

    public func text(_ key: String, _ fallback: String? = nil) -> String {
        texts[key] ?? fallback ?? key
    }

    public func combo(_ name: String) -> [ComboItem] {
        comboBoxes[name] ?? []
    }
}

public enum LanguageLoader {
    static let directory = "Language"
    private static let textSections = ["Control", "ToolStripMenuItem", "Setting", "Dialog", "App"]
    private static let localeDisplayNames = ["pt": "Português (Brasil)", "ko": "한국어", "zh": "简体中文"]

    public static func availableLanguages() -> [String] {
        VendorResources.list(directory).filter { $0.hasSuffix(".xml") }
    }

    public static func displayName(_ fileName: String) -> String {
        let stem = fileName.hasSuffix(".xml") ? String(fileName.dropLast(4)) : fileName
        guard let separator = stem.firstIndex(of: "-") else { return stem }
        return String(stem[stem.index(after: separator)...])
    }

    /// Language file matching a locale identifier such as pt_BR, falling back to the first one (English).
    public static func language(forLocale locale: String?) -> String {
        let languages = availableLanguages()
        let code = (locale ?? "").split(whereSeparator: { "_-.".contains($0) }).first.map { $0.lowercased() } ?? ""
        let wanted = localeDisplayNames[code]
        return languages.first { displayName($0) == wanted } ?? languages.first ?? "0-English.xml"
    }

    public static func load(_ fileName: String) throws -> Language {
        let data = try Data(contentsOf: VendorResources.url("\(directory)/\(fileName)"))
        let root = try XMLTree.parse(data)
        var language = Language(fileName: fileName, displayName: displayName(fileName))
        for section in textSections {
            for child in root.child(section)?.children ?? [] {
                language.texts[child.name] = child.text
            }
        }
        language.comboBoxes = comboBoxes(root.child("ComboBox"))
        language.keyFunctions = keyFunctions(root.child("KeyFunction"))
        for entry in keyFunctions(root.child("SubKeyFunction")) {
            language.subKeyFunctions[entry.type, default: []].append(entry)
        }
        language.debounceTimes = (root.child("DebounceTime")?.children ?? []).map {
            ComboItem(value: Int($0.attributes["value"] ?? "0", radix: 16) ?? 0, text: $0.text)
        }
        return language
    }

    private static func comboBoxes(_ node: XMLTree.Node?) -> [String: [ComboItem]] {
        var boxes: [String: [ComboItem]] = [:]
        var current = ""
        for child in node?.children ?? [] {
            if child.name == "ComboBoxName" {
                current = child.text
                boxes[current, default: []] = boxes[current] ?? []
            } else if child.name == "Item" {
                boxes[current, default: []].append(ComboItem(value: comboValue(child.attributes["value"] ?? "0"), text: child.text))
            }
        }
        return boxes
    }

    private static func comboValue(_ raw: String) -> Int {
        raw.lowercased().hasPrefix("0x") ? Int(raw.dropFirst(2), radix: 16) ?? 0 : Int(raw) ?? 0
    }

    private static func keyFunctions(_ node: XMLTree.Node?) -> [KeyFunctionEntry] {
        (node?.children ?? []).map { child in
            KeyFunctionEntry(
                name: child.text,
                type: Int(child.attributes["type"] ?? "0", radix: 16) ?? 0,
                value: Int(child.attributes["value"] ?? "0", radix: 16) ?? 0,
                hasSubmenu: (Int(child.attributes["pull"] ?? "0", radix: 16) ?? 0) > 0
            )
        }
    }
}

enum XMLTree {
    final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var rawText = ""

        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        var text: String { rawText.trimmingCharacters(in: .whitespacesAndNewlines) }

        func child(_ name: String) -> Node? { children.first { $0.name == name } }
    }

    enum ParseError: Error {
        case malformed(String)
    }

    static func parse(_ data: Data) throws -> Node {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw ParseError.malformed(parser.parserError?.localizedDescription ?? "empty document")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: Node?
        private var stack: [Node] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let node = Node(name: elementName, attributes: attributes)
            stack.last?.children.append(node)
            if root == nil { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.rawText += string
        }
    }
}
