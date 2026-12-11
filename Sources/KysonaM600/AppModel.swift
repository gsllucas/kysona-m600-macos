import AppKit
import KysonaCore
import Observation

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Shared UI state. Pages never hold device state of their own: they read `flash`/`status`
/// and edit `flash` through `update`, which writes the changes after a short pause.
@MainActor
@Observable
final class AppModel {
    static let applyDelay: Duration = .milliseconds(250)
    static let toastDuration: Duration = .seconds(3)

    let catalog: DriverCatalog
    private let storage = Storage()
    private(set) var preferences: Preferences
    private(set) var language: Language
    private(set) var status = DeviceStatus()
    private(set) var flash: FlashMap?
    var macros: [MacroDefinition]
    private(set) var toast: String?
    var alert: AlertMessage?

    @ObservationIgnored private var controller: MouseController!
    @ObservationIgnored private var pendingApply: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() throws {
        catalog = try CatalogLoader.load()
        let stored = Storage().loadPreferences()
        let file = LanguageLoader.availableLanguages().contains(stored.languageFile)
            ? stored.languageFile
            : LanguageLoader.language(forLocale: Locale.preferredLanguages.first)
        preferences = stored
        macros = stored.macros
        language = try LanguageLoader.load(file)
        controller = MouseController(catalog: catalog, listener: ControllerListener(
            onStatus: { [weak self] status in MainActor.assumeIsolated { self?.receive(status) } },
            onFlash: { [weak self] flash in MainActor.assumeIsolated { self?.flash = flash } },
            onPairState: { [weak self] state in MainActor.assumeIsolated { self?.showPairState(state) } },
            onError: { [weak self] message in MainActor.assumeIsolated { self?.showToast(message) } }
        ))
    }

    func start() { controller.start() }

    func stop() {
        flushPendingApply()
        controller.stop()
    }

    // MARK: Derived state

    var device: DeviceProfile { status.device ?? catalog.devices[0] }
    var ready: Bool { status.link == .ready && flash != nil }

    func t(_ key: String, _ fallback: String? = nil) -> String {
        language.text(key, fallback)
    }

    /// Vendor labels end with a colon or a parenthesised hint ("Pair(P)") that the macOS UI drops.
    func label(_ key: String, _ fallback: String) -> String {
        let text = t(key, fallback)
        let cut = text.split(separator: "(", maxSplits: 1).first.map(String.init) ?? text
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: ":： ").union(.whitespaces))
    }

    var currentDpi: Int? {
        guard let flash else { return nil }
        let stage = flash.dpiStages[min(flash.config.currentStage, FlashLayout.dpiStageCount - 1)]
        return DPI.decode(device.sensor, raw: stage.raw, extension_: stage.extension_)
    }

    // MARK: Device state

    private func receive(_ status: DeviceStatus) {
        self.status = status
        if status.link == .noReceiver {
            flash = nil
        }
    }

    /// Edits the configuration in place and schedules the write to the mouse.
    func update(_ mutate: (inout FlashMap) -> Void) {
        guard var edited = flash else { return }
        mutate(&edited)
        guard edited != flash else { return }
        flash = edited
        scheduleApply()
    }

    func replaceFlash(_ replacement: FlashMap) {
        flash = replacement
        scheduleApply()
    }

    private func scheduleApply() {
        pendingApply?.cancel()
        pendingApply = Task { [weak self] in
            try? await Task.sleep(for: Self.applyDelay)
            guard !Task.isCancelled else { return }
            self?.flushPendingApply()
        }
    }

    private func flushPendingApply() {
        guard pendingApply != nil else { return }
        pendingApply = nil
        if let flash { controller.apply(flash) }
    }

    func refresh() { controller.refresh() }
    func setProfile(_ index: Int) { controller.setProfile(index) }
    func setLongRange(_ enabled: Bool) { controller.setLongRange(enabled) }
    func restoreDefaults() { controller.restoreDefaults() }
    func startPairing() { controller.startPairing() }

    // MARK: Preferences

    func changeLanguage(_ file: String) {
        guard file != language.fileName, let loaded = try? LanguageLoader.load(file) else { return }
        language = loaded
        preferences.languageFile = file
        persistPreferences()
    }

    func saveMacros() {
        preferences.macros = macros
        persistPreferences()
    }

    private func persistPreferences() {
        do {
            try storage.save(preferences)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: Feedback

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: Self.toastDuration)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func inform(_ title: String, _ message: String = "") {
        alert = AlertMessage(title: title, message: message)
    }

    private func showPairState(_ state: Int) {
        switch PairState(rawValue: state) {
        case .pairing: showToast(t("DevicePairing", "Pairing…"))
        case .success: showToast(t("PairSuccess", "Pair Success"))
        case .failed: showToast(t("PairFail", "Pair Fail"))
        case nil: showToast(String(state))
        }
    }
}
