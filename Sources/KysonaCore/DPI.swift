import Foundation

/// Conversion between DPI values and the sensor registers stored per DPI stage.
public enum DPI {
    private static let baseStep = 50
    private static let doubleResolution = 0x22
    private static let doubleMultiplier = 0x11
    private static let quadRange = 0x33
    private static let highBitsSensor = "3395"

    public static func stepValues(_ spec: SensorSpec) -> [Int] {
        spec.ranges.flatMap { Array(stride(from: $0.minimum, through: $0.maximum, by: $0.step)) }
    }

    public static func snap(_ spec: SensorSpec, _ dpi: Int) -> Int {
        stepValues(spec).min { lhs, rhs in
            (abs(lhs - dpi), lhs) < (abs(rhs - dpi), rhs)
        } ?? dpi
    }

    private static func extensionFor(_ spec: SensorSpec, _ dpi: Int) -> (flags: Int, multiplier: Int) {
        if spec.extensionFlag == quadRange {
            let rangeIndex = spec.ranges.indices.last { dpi >= spec.ranges[$0].minimum } ?? 0
            switch rangeIndex {
            case 3: return (quadRange, 4)
            case 2: return (doubleMultiplier, 2)
            case 1: return (doubleResolution, 2)
            default: return (0, 1)
            }
        }
        if [doubleResolution, doubleMultiplier].contains(spec.extensionFlag), let first = spec.ranges.first, dpi > first.maximum {
            return (spec.extensionFlag, 2)
        }
        return (0, 1)
    }

    /// Register value and extension flags for a DPI value.
    public static func encode(_ spec: SensorSpec, _ dpi: Int) -> (raw: UInt8, extension_: UInt8) {
        let snapped = snap(spec, dpi)
        var (flags, multiplier) = extensionFor(spec, snapped)
        if !spec.discreteTable.isEmpty {
            return (UInt8(clamping: spec.discreteTable[snapped / multiplier] ?? 0), UInt8(flags))
        }
        let raw = snapped / (baseStep * multiplier) - 1
        if spec.model == highBitsSensor {
            let high = raw >> 8
            flags |= (high << 2) | (high << 6)
        }
        return (UInt8(raw & 0xFF), UInt8(flags & 0xFF))
    }

    public static func decode(_ spec: SensorSpec, raw: UInt8, extension_: UInt8) -> Int {
        let flags = Int(extension_)
        var dpi: Int
        if !spec.discreteTable.isEmpty {
            dpi = spec.discreteTable.first { $0.value == Int(raw) }?.key ?? 0
            if flags & doubleResolution != 0 { dpi *= 2 }
        } else {
            var value = Int(raw)
            if spec.model == highBitsSensor {
                value |= (flags >> 6) << 8
            }
            let unit = flags & doubleResolution != 0 ? baseStep * 2 : baseStep
            dpi = (value + 1) * unit
        }
        if flags & doubleMultiplier != 0 { dpi *= 2 }
        return dpi
    }

    public static func lockValueToDpi(_ param: Int) -> Int { (param + 1) * baseStep }

    public static func dpiToLockValue(_ dpi: Int) -> Int { max(0, min(0xFF, dpi / baseStep - 1)) }
}
