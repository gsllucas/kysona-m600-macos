import Foundation

/// Vendor data files. Inside the .app the SwiftPM resource bundle lives in Contents/Resources,
/// where the generated `Bundle.module` accessor does not look, so that location is checked first.
public enum VendorResources {
    private static let bundleName = "KysonaM600_KysonaCore.bundle"

    public static let root: URL = {
        if let embedded = Bundle.main.resourceURL?.appendingPathComponent(bundleName),
           let bundle = Bundle(url: embedded),
           let url = bundle.url(forResource: "Resources", withExtension: nil) {
            return url
        }
        return Bundle.module.url(forResource: "Resources", withExtension: nil)!
    }()

    public static func url(_ relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    public static func text(_ relativePath: String) throws -> String {
        var data = try Data(contentsOf: url(relativePath))
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            data.removeFirst(3)
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func list(_ relativePath: String) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: url(relativePath).path)) ?? []
        return entries.sorted()
    }
}
