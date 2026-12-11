import Foundation

public struct ControllerListener {
    public var onStatus: (DeviceStatus) -> Void
    public var onFlash: (FlashMap) -> Void
    public var onPairState: (Int) -> Void
    public var onError: (String) -> Void

    public init(onStatus: @escaping (DeviceStatus) -> Void, onFlash: @escaping (FlashMap) -> Void,
                onPairState: @escaping (Int) -> Void, onError: @escaping (String) -> Void) {
        self.onStatus = onStatus
        self.onFlash = onFlash
        self.onPairState = onPairState
        self.onError = onError
    }
}

private enum StatusFlag {
    static let dpi = 0x01
    static let reportRate = 0x02
    static let profile = 0x04
    static let dpiLed = 0x08
    static let ledBar = 0x20
    static let battery = 0x40
}

/// Device lifecycle: discovery, configuration sync, events and maintenance commands.
/// All device I/O runs on one serial queue; listener callbacks are delivered on the main queue.
public final class MouseController {
    static let pollInterval: TimeInterval = 2.0
    static let batteryInterval: TimeInterval = 30.0
    static let pairingTimeout: TimeInterval = 60.0
    static let pairPollInterval: TimeInterval = 1.0

    private let catalog: DriverCatalog
    private let listener: ControllerListener
    private let queue = DispatchQueue(label: "kysona-worker")
    private var session: DeviceSession?
    private var ticker: DispatchSourceTimer?
    private var lastBatteryPoll = Date.distantPast
    private var lastConnectError = ""
    private var lastPublishedStatus: DeviceStatus?
    private var pendingJobs = 0
    private let pendingLock = NSLock()

    public init(catalog: DriverCatalog, listener: ControllerListener) {
        self.catalog = catalog
        self.listener = listener
    }

    public func start() {
        enqueue { [self] in try tick() }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.isIdle else { return }
            self.enqueue { try self.tick() }
        }
        timer.resume()
        ticker = timer
    }

    public func stop() {
        ticker?.cancel()
        ticker = nil
        queue.sync { shutdownSession() }
    }

    public func apply(_ flash: FlashMap) { enqueue { [self] in try writeFlash(flash) } }
    public func refresh() { enqueue { [self] in try loadEverything() } }
    public func setProfile(_ index: Int) { enqueue { [self] in try switchProfile(index) } }
    public func setLongRange(_ enabled: Bool) { enqueue { [self] in try applyLongRange(enabled) } }
    public func restoreDefaults() { enqueue { [self] in try performRestoreDefaults() } }
    public func startPairing() { enqueue { [self] in try pair() } }

    // MARK: Job loop

    private var isIdle: Bool { pendingLock.withLock { pendingJobs == 0 } }

    private func enqueue(_ job: @escaping () throws -> Void) {
        pendingLock.withLock { pendingJobs += 1 }
        queue.async { [self] in
            defer { pendingLock.withLock { pendingJobs -= 1 } }
            do {
                try job()
            } catch is DeviceDisconnected {
                dropSession()
            } catch is DeviceOffline {
                setLink(.offline)
            } catch {
                report(error)
            }
        }
    }

    private func tick() throws {
        guard let session, session.isRunning else {
            try connect()
            return
        }
        switch session.status.link {
        case .offline:
            if try session.isOnline(attempts: 1) { try loadEverything() }
        case .ready where Date().timeIntervalSince(lastBatteryPoll) > Self.batteryInterval:
            try refreshBattery()
        default:
            break
        }
    }

    private func connect() throws {
        let connected: DeviceSession?
        do {
            connected = try DeviceSession.connect(
                catalog: catalog,
                onUnsolicited: { [weak self] packet in self?.handleUnsolicited(packet) },
                onDisconnect: { [weak self] in self?.enqueue { self?.dropSession() } }
            )
        } catch let error as DeviceDisconnected {
            if error.reason != lastConnectError {
                lastConnectError = error.reason
                deliver { $0.onError(error.reason) }
            }
            return
        }
        guard let connected else {
            setLink(.noReceiver)
            return
        }
        lastConnectError = ""
        session = connected
        publishStatus()
        try loadEverything()
    }

    private func shutdownSession() {
        session?.close()
        session = nil
    }

    private func dropSession() {
        session?.protocolSession.stop()
        session = nil
        publishStatus()
    }

    private func requireSession() throws -> DeviceSession {
        guard let session else { throw DeviceDisconnected(reason: "no receiver") }
        return session
    }

    // MARK: Operations

    private func loadEverything() throws {
        let session = try requireSession()
        setLink(.loading)
        let flash = try session.loadEverything()
        lastBatteryPoll = Date()
        publishStatus()
        deliver { $0.onFlash(flash) }
    }

    private func refreshBattery() throws {
        lastBatteryPoll = Date()
        try requireSession().refreshBattery()
        publishStatus()
    }

    private func writeFlash(_ flash: FlashMap) throws {
        let session = try requireSession()
        guard session.status.link == .ready else {
            deliver { $0.onError("offline") }
            return
        }
        try session.write(flash)
    }

    private func switchProfile(_ index: Int) throws {
        try requireSession().switchProfile(index)
        try loadEverything()
    }

    private func applyLongRange(_ enabled: Bool) throws {
        try requireSession().setLongRange(enabled)
        publishStatus()
    }

    private func performRestoreDefaults() throws {
        let cleaned = try requireSession().restoreDefaults()
        publishStatus()
        deliver { $0.onFlash(cleaned) }
    }

    private func pair() throws {
        let session = try requireSession()
        try session.enterPairing()
        deliver { $0.onPairState(PairState.pairing.rawValue) }
        let deadline = Date().addingTimeInterval(Self.pairingTimeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: Self.pairPollInterval)
            let state = try session.pairState()
            if state == PairState.failed.rawValue || state == PairState.success.rawValue {
                deliver { $0.onPairState(state) }
                if state == PairState.success.rawValue { try loadEverything() }
                return
            }
        }
        deliver { $0.onPairState(PairState.failed.rawValue) }
    }

    // MARK: Device events

    private func handleUnsolicited(_ packet: Packet) {
        guard let first = packet.data.first else {
            if packet.command == Command.batteryLevel.rawValue {
                enqueue { [self] in try requireSession().updateBattery(packet); publishStatus() }
            }
            return
        }
        switch packet.command {
        case Command.deviceOnline.rawValue:
            enqueue { [self] in try handleOnline(first > 0) }
        case Command.batteryLevel.rawValue:
            enqueue { [self] in try requireSession().updateBattery(packet); publishStatus() }
        case Command.statusChanged.rawValue:
            enqueue { [self] in try handleStatusChanged(Int(first)) }
        default:
            break
        }
    }

    private func handleOnline(_ online: Bool) throws {
        let link = try requireSession().status.link
        if online, link == .offline {
            try loadEverything()
        } else if !online, link == .ready {
            setLink(.offline)
        }
    }

    /// The mouse reports changes made with its own buttons (DPI, polling rate, profile, lights).
    private func handleStatusChanged(_ flags: Int) throws {
        let session = try requireSession()
        guard session.status.link == .ready, var flash = session.deviceFlash else { return }
        if flags & StatusFlag.profile != 0 {
            try loadEverything()
            return
        }
        if flags & (StatusFlag.dpi | StatusFlag.reportRate | StatusFlag.dpiLed | StatusFlag.ledBar) != 0 {
            var image = FlashCodec.encodeImage(flash)
            func reread(_ address: Int, _ length: Int) throws {
                image.replaceSubrange(address ..< address + length, with: try session.readRange(address: address, length: length))
            }
            if flags & StatusFlag.reportRate != 0 { try reread(FlashLayout.reportRate, 2) }
            if flags & StatusFlag.dpi != 0 { try reread(FlashLayout.currentDpi, 2) }
            if flags & StatusFlag.dpiLed != 0 { try reread(FlashLayout.dpiLed, FlashLayout.dpiLedSize) }
            if flags & StatusFlag.ledBar != 0 { try reread(FlashLayout.ledBar, FlashLayout.ledBarSize) }
            let updated = FlashCodec.decode(image)
            flash.config.reportRate = updated.config.reportRate
            flash.config.currentStage = updated.config.currentStage
            flash.dpiLed = updated.dpiLed
            flash.ledBar = updated.ledBar
            session.deviceFlash = flash
            let snapshot = flash
            deliver { $0.onFlash(snapshot) }
        }
        if flags & StatusFlag.battery != 0 {
            try refreshBattery()
        }
    }

    // MARK: Publishing

    private func setLink(_ link: LinkState) {
        guard let session else {
            if link == .noReceiver { publishStatus() }
            return
        }
        guard session.status.link != link else { return }
        session.status.link = link
        publishStatus()
    }

    private func publishStatus() {
        let status = session?.status ?? DeviceStatus()
        guard status != lastPublishedStatus else { return }
        lastPublishedStatus = status
        deliver { $0.onStatus(status) }
    }

    private func report(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        deliver { $0.onError(message) }
    }

    private func deliver(_ callback: @escaping (ControllerListener) -> Void) {
        let listener = listener
        DispatchQueue.main.async { callback(listener) }
    }
}
