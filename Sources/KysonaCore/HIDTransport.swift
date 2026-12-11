import Foundation
import IOKit
import IOKit.hid

public struct DeviceDisconnected: Error {
    public let reason: String
}

public struct HIDNodeInfo: Equatable {
    public let registryID: UInt64
    public let vendorID: Int
    public let productID: Int
    public let name: String
    public let releaseNumber: Int?
    public let locationID: Int

    public var path: String { String(format: "IOHID 0x%08x", locationID) }
}

/// Finds the vendor command interface (usage page 0xFFxx, 17-byte output report).
/// Only registry properties are read, so the keyboard/mouse interfaces of the receiver
/// are never opened and no Input Monitoring permission is needed.
public enum HIDDiscovery {
    private static let vendorUsagePages = 0xFF00 ... 0xFFFF

    public static func commandInterfaces(vendorID: Int, productIDs: [Int]) -> [HIDNodeInfo] {
        guard let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary? else { return [] }
        matching[kIOHIDVendorIDKey] = vendorID
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var found: [HIDNodeInfo] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            if let info = commandInterfaceInfo(service, productIDs: productIDs), !found.contains(where: { $0.registryID == info.registryID }) {
                found.append(info)
            }
            IOObjectRelease(service)
        }
        let order = Dictionary(productIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return found.sorted { (order[$0.productID] ?? 0, $0.locationID) < (order[$1.productID] ?? 0, $1.locationID) }
    }

    static func service(registryID: UInt64) -> io_service_t {
        IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
    }

    private static func commandInterfaceInfo(_ service: io_service_t, productIDs: [Int]) -> HIDNodeInfo? {
        func number(_ key: String) -> Int? {
            (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
        }
        guard let productID = number(kIOHIDProductIDKey), productIDs.contains(productID),
              let usagePage = number(kIOHIDPrimaryUsagePageKey), vendorUsagePages.contains(usagePage),
              (number(kIOHIDMaxOutputReportSizeKey) ?? 0) >= Wire.packetSize else { return nil }
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &registryID)
        let name = IORegistryEntryCreateCFProperty(service, kIOHIDProductKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        return HIDNodeInfo(
            registryID: registryID,
            vendorID: number(kIOHIDVendorIDKey) ?? 0,
            productID: productID,
            name: name ?? "HID device",
            releaseNumber: number(kIOHIDVersionNumberKey),
            locationID: number(kIOHIDLocationIDKey) ?? 0
        )
    }
}

/// A thread running a CFRunLoop on which HID devices deliver their input reports.
final class HIDRunLoopThread: Thread {
    static let shared: HIDRunLoopThread = {
        let thread = HIDRunLoopThread()
        thread.name = "kysona-hid-runloop"
        thread.start()
        thread.ready.wait()
        return thread
    }()

    private let ready = DispatchSemaphore(value: 0)
    private(set) var runLoop: CFRunLoop!

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        let keepAlive = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
        CFRunLoopAddTimer(runLoop, keepAlive, .defaultMode)
        ready.signal()
        CFRunLoopRun()
    }

    func performSync(_ block: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            block()
            done.signal()
        }
        CFRunLoopWakeUp(runLoop)
        done.wait()
    }
}

/// An opened vendor interface: writes output reports, delivers input reports and removal.
public final class HIDChannel {
    public let info: HIDNodeInfo
    private let device: IOHIDDevice
    private let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var isOpen = false
    var onFrame: (([UInt8]) -> Void)?
    var onRemoval: (() -> Void)?

    init?(info: HIDNodeInfo) {
        let service = HIDDiscovery.service(registryID: info.registryID)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { return nil }
        self.info = info
        self.device = device
    }

    deinit {
        close()
        reportBuffer.deallocate()
    }

    func open() throws {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            throw DeviceDisconnected(reason: String(format: "IOHIDDeviceOpen failed (0x%08x)", result))
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        HIDRunLoopThread.shared.performSync { [self] in
            IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, 64, { context, _, _, _, _, report, length in
                guard let context else { return }
                let channel = Unmanaged<HIDChannel>.fromOpaque(context).takeUnretainedValue()
                channel.onFrame?(Array(UnsafeBufferPointer(start: report, count: length)))
            }, context)
            IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
                guard let context else { return }
                Unmanaged<HIDChannel>.fromOpaque(context).takeUnretainedValue().onRemoval?()
            }, context)
            IOHIDDeviceScheduleWithRunLoop(device, HIDRunLoopThread.shared.runLoop, CFRunLoopMode.defaultMode.rawValue)
        }
        isOpen = true
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        HIDRunLoopThread.shared.performSync { [self] in
            IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, 64, nil, nil)
            IOHIDDeviceRegisterRemovalCallback(device, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, HIDRunLoopThread.shared.runLoop, CFRunLoopMode.defaultMode.rawValue)
        }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    func write(_ frame: [UInt8]) throws {
        guard isOpen else { throw DeviceDisconnected(reason: "channel is closed") }
        let result = frame.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(frame[0]), $0.baseAddress!, $0.count)
        }
        guard result == kIOReturnSuccess else {
            throw DeviceDisconnected(reason: String(format: "IOHIDDeviceSetReport failed (0x%08x)", result))
        }
    }
}

/// Serializes requests like the vendor DLL: one in flight, 1 s timeout, 5 attempts.
public final class ProtocolSession {
    public static let responseTimeout: TimeInterval = 1.0
    public static let maxAttempts = 5
    static let interPacketDelay: TimeInterval = 0.008

    public let channel: HIDChannel
    private let requestLock = NSLock()
    private let pendingLock = NSLock()
    private var pending: PendingRequest?
    private var onUnsolicited: (Packet) -> Void
    private var onDisconnect: () -> Void
    public private(set) var running = false

    init(channel: HIDChannel, onUnsolicited: @escaping (Packet) -> Void, onDisconnect: @escaping () -> Void) {
        self.channel = channel
        self.onUnsolicited = onUnsolicited
        self.onDisconnect = onDisconnect
    }

    public static func open(_ info: HIDNodeInfo,
                            onUnsolicited: @escaping (Packet) -> Void = { _ in },
                            onDisconnect: @escaping () -> Void = {}) throws -> ProtocolSession {
        guard let channel = HIDChannel(info: info) else {
            throw DeviceDisconnected(reason: "IOHIDDeviceCreate failed")
        }
        let session = ProtocolSession(channel: channel, onUnsolicited: onUnsolicited, onDisconnect: onDisconnect)
        channel.onFrame = { [weak session] frame in session?.receive(frame) }
        channel.onRemoval = { [weak session] in session?.handleRemoval() }
        try channel.open()
        session.running = true
        return session
    }

    public func stop() {
        running = false
        channel.close()
    }

    public func request(_ packet: Packet, attempts: Int = maxAttempts) throws -> Packet? {
        requestLock.lock()
        defer { requestLock.unlock() }
        for _ in 0 ..< attempts {
            let pendingRequest = PendingRequest(packet)
            pendingLock.withLock { pending = pendingRequest }
            Thread.sleep(forTimeInterval: Self.interPacketDelay)
            try channel.write(packet.encode())
            let answered = pendingRequest.wait(timeout: Self.responseTimeout)
            pendingLock.withLock { pending = nil }
            guard running else { throw DeviceDisconnected(reason: "session stopped") }
            if answered { return pendingRequest.response }
        }
        return nil
    }

    private func receive(_ frame: [UInt8]) {
        guard let packet = Packet.decode(frame) else { return }
        let current = pendingLock.withLock { pending }
        if let current, current.offer(packet) { return }
        onUnsolicited(packet)
    }

    private func handleRemoval() {
        guard running else { return }
        running = false
        onDisconnect()
    }
}

private final class PendingRequest {
    let request: Packet
    private(set) var response: Packet?
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var finished = false

    init(_ request: Packet) { self.request = request }

    func offer(_ packet: Packet) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, Self.isResponse(packet, to: request) else { return false }
        response = packet
        finished = true
        done.signal()
        return true
    }

    func wait(timeout: TimeInterval) -> Bool {
        done.wait(timeout: .now() + timeout) == .success
    }

    private static func isResponse(_ response: Packet, to request: Packet) -> Bool {
        guard response.command == request.command else { return false }
        if request.command == Command.readFlash.rawValue || request.command == Command.writeFlash.rawValue {
            return response.address == request.address
        }
        return true
    }
}
