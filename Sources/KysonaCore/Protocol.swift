import Foundation

/// Compx vendor HID protocol: 17-byte output/input reports with ID 0x08.
///
///     [0] report id  [1] command  [2] status  [3..4] address (big endian)
///     [5] length     [6..15] payload (10 bytes)  [16] checksum
public enum Wire {
    public static let reportID: UInt8 = 0x08
    public static let packetSize = 17
    public static let maxPayload = 10
    public static let statusOK: UInt8 = 0x00
}

public enum Command: UInt8 {
    case encryption = 0x01
    case pcDriverStatus = 0x02
    case deviceOnline = 0x03
    case batteryLevel = 0x04
    case dongleEnterPair = 0x05
    case getPairState = 0x06
    case writeFlash = 0x07
    case readFlash = 0x08
    case clearSetting = 0x09
    case statusChanged = 0x0A
    case getCurrentConfig = 0x0E
    case setCurrentConfig = 0x0F
    case readCidMid = 0x10
    case readVersion = 0x12
    case setDongleRGB = 0x14
    case getDongleRGB = 0x15
    case setLongRange = 0x16
    case getLongRange = 0x17
    case getSlaveVersion = 0xB3
}

public enum PairState: Int {
    case pairing = 1
    case failed = 2
    case success = 3
}

public func checksum<Bytes: Sequence>(_ bytes: Bytes) -> UInt8 where Bytes.Element == UInt8 {
    bytes.reduce(UInt8(0x55)) { $0 &- $1 }
}

public struct Packet: Equatable {
    public var command: UInt8
    public var payload: [UInt8]
    public var address: Int
    public var length: Int?
    public var status: UInt8

    public init(command: UInt8, payload: [UInt8] = [], address: Int = 0, length: Int? = nil, status: UInt8 = Wire.statusOK) {
        self.command = command
        self.payload = payload
        self.address = address
        self.length = length
        self.status = status
    }

    public init(_ command: Command, payload: [UInt8] = [], address: Int = 0, length: Int? = nil) {
        self.init(command: command.rawValue, payload: payload, address: address, length: length)
    }

    public var declaredLength: Int { length ?? payload.count }
    public var data: [UInt8] { Array(payload.prefix(declaredLength)) }
    public var ok: Bool { status == Wire.statusOK }

    public func encode() -> [UInt8] {
        precondition(payload.count <= Wire.maxPayload, "payload exceeds \(Wire.maxPayload) bytes")
        var frame = [UInt8](repeating: 0, count: Wire.packetSize)
        frame[0] = Wire.reportID
        frame[1] = command
        frame[2] = status
        frame[3] = UInt8((address >> 8) & 0xFF)
        frame[4] = UInt8(address & 0xFF)
        frame[5] = UInt8(declaredLength & 0xFF)
        frame.replaceSubrange(6 ..< 6 + payload.count, with: payload)
        frame[16] = checksum(frame[0 ..< 16])
        return frame
    }

    public static func decode(_ frame: [UInt8]) -> Packet? {
        guard frame.count >= Wire.packetSize, frame[0] == Wire.reportID else { return nil }
        guard checksum(frame[0 ..< 16]) == frame[16] else { return nil }
        return Packet(
            command: frame[1],
            payload: Array(frame[6 ..< 6 + Wire.maxPayload]),
            address: (Int(frame[3]) << 8) | Int(frame[4]),
            length: Int(frame[5]),
            status: frame[2]
        )
    }
}

public enum Packets {
    public static func readFlash(address: Int, length: Int) -> [Packet] {
        stride(from: address, to: address + length, by: Wire.maxPayload).map { offset in
            Packet(.readFlash, address: offset, length: min(Wire.maxPayload, address + length - offset))
        }
    }

    public static func writeFlash(address: Int, data: [UInt8]) -> [Packet] {
        stride(from: 0, to: data.count, by: Wire.maxPayload).map { start in
            let chunk = Array(data[start ..< min(start + Wire.maxPayload, data.count)])
            return Packet(.writeFlash, payload: chunk, address: address + start)
        }
    }

    public static func pcDriverStatus(active: Bool) -> Packet {
        Packet(.pcDriverStatus, payload: [active ? 1 : 0])
    }

    public static func identify(nonce: [UInt8]) -> Packet {
        Packet(.encryption, payload: nonce, length: 8)
    }

    /// The vendor DLL declares length 2 but places the company id in the third payload byte.
    public static func enterPairOnlyCID(_ companyID: Int) -> Packet {
        Packet(.dongleEnterPair, payload: [0, 0, UInt8(companyID & 0xFF)], length: 2)
    }

    public static func setCurrentConfig(_ profileIndex: Int) -> Packet {
        Packet(.setCurrentConfig, payload: [UInt8(profileIndex & 0xFF)])
    }

    public static func setLongRange(_ enabled: Bool) -> Packet {
        Packet(.setLongRange, payload: [enabled ? 1 : 0], length: Wire.maxPayload)
    }
}
