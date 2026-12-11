import Foundation

public enum LinkState: String {
    case noReceiver
    case offline
    case loading
    case ready
}

public struct DeviceStatus: Equatable {
    public var link: LinkState = .noReceiver
    public var node: HIDNodeInfo?
    public var device: DeviceProfile?
    public var receiverType = 0
    public var wired = false
    public var batteryLevel: Int?
    public var charging = false
    public var voltageMv: Int?
    public var mouseVersion = ""
    public var receiverVersion = ""
    public var profileIndex: Int?
    public var longRange: Bool?

    public init() {}
}

/// The receiver answered nothing: the mouse is asleep or out of range.
public struct DeviceOffline: Error {
    public init() {}
}

public struct CommandRejected: Error, LocalizedError {
    public let command: UInt8
    public var errorDescription: String? { String(format: "command 0x%02x was rejected by the device", command) }
}

public func formatVersion(_ version: Int) -> String {
    String(format: "v%x.%02x", version >> 8, version & 0xFF)
}

/// Synchronous device operations over one protocol session. Not thread-safe: callers serialize access.
public final class DeviceSession {
    public let catalog: DriverCatalog
    public let protocolSession: ProtocolSession
    public internal(set) var status = DeviceStatus()
    /// Last flash map known to be stored on the device: writes only send what differs from it.
    public internal(set) var deviceFlash: FlashMap?

    init(catalog: DriverCatalog, protocolSession: ProtocolSession, node: HIDNodeInfo) {
        self.catalog = catalog
        self.protocolSession = protocolSession
        status.link = .loading
        status.node = node
        status.wired = catalog.wiredProductIDs.contains(node.productID)
        status.receiverVersion = node.releaseNumber.map(formatVersion) ?? ""
    }

    /// Opens the first command interface found, or returns nil when no receiver is plugged in.
    public static func connect(catalog: DriverCatalog,
                               onUnsolicited: @escaping (Packet) -> Void = { _ in },
                               onDisconnect: @escaping () -> Void = {}) throws -> DeviceSession? {
        guard let node = HIDDiscovery.commandInterfaces(vendorID: catalog.vendorID, productIDs: catalog.productIDs).first else {
            return nil
        }
        let protocolSession = try ProtocolSession.open(node, onUnsolicited: onUnsolicited, onDisconnect: onDisconnect)
        let session = DeviceSession(catalog: catalog, protocolSession: protocolSession, node: node)
        _ = try session.request(Packets.pcDriverStatus(active: true), attempts: 1)
        try session.identify()
        return session
    }

    public func close() {
        _ = try? request(Packets.pcDriverStatus(active: false), attempts: 1)
        protocolSession.stop()
    }

    public var isRunning: Bool { protocolSession.running }

    public func request(_ packet: Packet, attempts: Int = ProtocolSession.maxAttempts) throws -> Packet? {
        try protocolSession.request(packet, attempts: attempts)
    }

    @discardableResult
    public func require(_ packet: Packet) throws -> Packet {
        guard let response = try request(packet) else { throw DeviceOffline() }
        guard response.ok else { throw CommandRejected(command: packet.command) }
        return response
    }

    // MARK: Identification and state

    public func identify() throws {
        let nonce = (0 ..< 4).map { _ in UInt8.random(in: 0 ... 255) }
        let modelID: Int
        let receiverType: Int
        if let response = try request(Packets.identify(nonce: nonce), attempts: 2), response.ok, response.data.count >= 7 {
            (modelID, receiverType) = (Int(response.data[5]), Int(response.data[6]))
        } else if let fallback = try request(Packet(.readCidMid), attempts: 2), fallback.ok, fallback.data.count >= 2 {
            (modelID, receiverType) = (Int(fallback.data[1]), status.wired ? 2 : 0)
        } else {
            (modelID, receiverType) = (catalog.devices[0].modelID, 0)
        }
        status.device = catalog.device(modelID: modelID) ?? catalog.devices[0]
        status.receiverType = receiverType
        status.wired = status.wired || ReceiverType.isWired(receiverType)
    }

    public func isOnline(attempts: Int = ProtocolSession.maxAttempts) throws -> Bool {
        guard let response = try request(Packet(.deviceOnline), attempts: attempts) else { return false }
        return (response.data.first ?? 0) > 0
    }

    /// Reads the whole configuration; throws DeviceOffline when the mouse does not answer.
    @discardableResult
    public func loadEverything() throws -> FlashMap {
        if status.device == nil { try identify() }
        status.link = .loading
        guard try isOnline() else { throw DeviceOffline() }
        let flash = try readFlashMap()
        deviceFlash = flash
        try readVersionsAndModes()
        try refreshBattery()
        status.link = .ready
        return flash
    }

    public func readRange(address: Int, length: Int) throws -> [UInt8] {
        var data: [UInt8] = []
        for packet in Packets.readFlash(address: address, length: length) {
            let response = try require(packet)
            var chunk = Array(response.data.prefix(packet.declaredLength))
            chunk += [UInt8](repeating: 0, count: packet.declaredLength - chunk.count)
            data += chunk
        }
        return data
    }

    public func readFlashMap() throws -> FlashMap {
        var image = [UInt8](repeating: 0, count: FlashLayout.size)
        image.replaceSubrange(0 ..< FlashLayout.configRegionSize, with: try readRange(address: 0, length: FlashLayout.configRegionSize))
        for (index, key) in FlashCodec.decode(image).keys.enumerated() {
            if key.type == KeyType.shortcut {
                let start = FlashLayout.shortcutAddress(index)
                image.replaceSubrange(start ..< start + FlashLayout.shortcutSlotSize,
                                      with: try readRange(address: start, length: FlashLayout.shortcutSlotSize))
            } else if key.type == KeyType.macro {
                try readMacroSlot(&image, index: index)
            }
        }
        return FlashCodec.decode(image)
    }

    /// Reads every byte of the configuration flash, including unused slots, and adopts it as the device state.
    public func readFullImage() throws -> [UInt8] {
        let image = try readRange(address: 0, length: FlashLayout.size)
        deviceFlash = FlashCodec.decode(image)
        return image
    }

    private func readMacroSlot(_ image: inout [UInt8], index: Int) throws {
        let start = FlashLayout.macroAddress(index)
        let header = try readRange(address: start, length: FlashLayout.macroActionsOffset)
        image.replaceSubrange(start ..< start + header.count, with: header)
        let count = min(Int(header[FlashLayout.macroCountOffset]), FlashLayout.maxMacroActions)
        let bodyStart = start + FlashLayout.macroActionsOffset
        let body = try readRange(address: bodyStart, length: 5 * count + 1)
        image.replaceSubrange(bodyStart ..< bodyStart + body.count, with: body)
    }

    public func readVersionsAndModes() throws {
        if let version = try request(Packet(.readVersion), attempts: 2), version.ok, version.data.count >= 2 {
            status.mouseVersion = formatVersion((Int(version.data[0]) << 8) | Int(version.data[1]))
        }
        status.profileIndex = try readCurrentProfile()
        status.longRange = nil
        if let device = status.device, device.supportsLongRange, !status.wired,
           let longRange = try request(Packet(.getLongRange), attempts: 2), longRange.ok, longRange.data.count == Wire.maxPayload {
            status.longRange = longRange.data[0] > 0
        }
    }

    public func readCurrentProfile() throws -> Int? {
        guard let profile = try request(Packet(.getCurrentConfig), attempts: 2), profile.ok, let index = profile.data.first else {
            return nil
        }
        return Int(index)
    }

    public func refreshBattery() throws {
        if let response = try request(Packet(.batteryLevel), attempts: 2) {
            updateBattery(response)
        }
    }

    /// The receiver declares 2 bytes but also sends the voltage; the vendor DLL reads all four.
    func updateBattery(_ packet: Packet) {
        guard packet.ok, !packet.data.isEmpty, packet.payload.count >= 4 else { return }
        status.batteryLevel = Int(packet.payload[0])
        status.charging = packet.payload[1] > 0
        let voltage = (Int(packet.payload[2]) << 8) | Int(packet.payload[3])
        status.voltageMv = voltage == 0 ? nil : voltage
    }

    // MARK: Writes and commands

    /// Writes only the fields that differ from the configuration stored on the device.
    public func write(_ flash: FlashMap) throws {
        for field in FlashCodec.changedFields(from: deviceFlash, to: flash) {
            for packet in Packets.writeFlash(address: field.address, data: field.data) {
                try require(packet)
            }
        }
        deviceFlash = flash
    }

    public func switchProfile(_ index: Int) throws {
        try require(Packets.setCurrentConfig(index))
    }

    public func setLongRange(_ enabled: Bool) throws {
        try require(Packets.setLongRange(enabled))
        status.longRange = enabled
    }

    /// Factory reset of the current profile, then the vendor clean-up of shortcut and macro slots.
    public func restoreDefaults() throws -> FlashMap {
        try require(Packet(.clearSetting))
        if let device = status.device, device.supportsLongRange, !status.wired {
            _ = try request(Packets.setLongRange(device.defaultLongRange))
        }
        var cleaned = try loadEverything()
        guard let device = status.device else { return cleaned }
        for (index, layout) in device.keyLayout.enumerated() {
            if layout.type != KeyType.shortcut {
                cleaned.shortcuts[index] = Shortcut()
            }
            cleaned.macros[index] = Macro()
        }
        try write(cleaned)
        return cleaned
    }

    public func enterPairing() throws {
        try require(Packets.enterPairOnlyCID(catalog.companyID))
    }

    public func pairState() throws -> Int {
        guard let response = try request(Packet(.getPairState), attempts: 1) else { return 0 }
        return Int(response.data.first ?? 0)
    }
}
