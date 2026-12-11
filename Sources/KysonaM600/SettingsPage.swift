import KysonaCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsPage: View {
    static let calibrationDuration: Duration = .seconds(3)

    @Environment(AppModel.self) private var model
    @State private var loginItemState = LoginItem.state
    @State private var calibrating: Bool?

    var body: some View {
        Form {
            deviceInformation
            profileSection
            advancedSection
            otherSection
            generalSection
        }
        .formStyle(.grouped)
        .sheet(item: Binding(get: { calibrating.map { CalibrationState(running: $0) } }, set: { calibrating = $0?.running })) { state in
            CalibrationSheet(running: state.running) { calibrating = nil }
        }
    }

    // MARK: Device information

    private var deviceInformation: some View {
        let status = model.status
        return Section(model.label("DeviceInfo", "Device Information")) {
            info(model.t("App_InfoDevice", "Device"), status.node.map { "\(model.device.name) — \($0.name) (\($0.path))" })
            info(model.t("App_InfoConnection", "Connection"), status.node == nil ? model.t("ConnectDevice", "Please Connect Your Gaming Device") : connectionText)
            info(model.t("App_InfoBattery", "Battery"), status.batteryLevel.map { level in
                "\(level)%" + (status.charging ? " ⚡" : "") + (status.voltageMv.map { " · \($0) mV" } ?? "")
            })
            info(model.label("MouseVersion", "Mouse Version"), status.mouseVersion)
            info(model.label("DongleVersion", "Dongle Version"), status.receiverVersion)
            info(model.label("DriveVersion", "Driver Version"), "\(model.catalog.version) (macOS)")
            info(model.label("CheckUpdate", "Check Update"), model.t("App_FirmwareUnavailable", "The Windows package ships no firmware images, so there is nothing to flash."))
        }
    }

    private var connectionText: String {
        let link: String
        switch model.status.link {
        case .ready: link = model.t("App_LinkReady", "Ready")
        case .loading: link = model.t("App_LinkLoading", "Loading")
        case .offline: link = model.t("App_LinkOffline", "Offline")
        case .noReceiver: link = model.t("App_LinkNoReceiver", "No receiver")
        }
        let medium = model.status.wired ? model.t("App_Wired", "Wired") : "2.4 GHz"
        return "\(medium) · \(ReceiverType.name(model.status.receiverType)) · \(link)"
    }

    private func info(_ title: String, _ value: String?) -> some View {
        LabeledContent(title) {
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—").textSelection(.enabled).multilineTextAlignment(.trailing)
        }
    }

    // MARK: Profile

    private var profileSection: some View {
        Section {
            ComboPicker(title: model.t("App_Profile", "Profile"), items: model.language.combo("customComboBox_Config"),
                        selection: model.status.profileIndex ?? 0) { model.setProfile($0) }
                .disabled(!model.ready || model.status.profileIndex == nil)
            if model.ready, model.status.profileIndex == nil {
                Text(model.t("ConfigSelect", "Switch config is not supported")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section(model.label("AdvancedSetting", "Advanced Setting")) {
            if model.device.supportsLongRange {
                Toggle(isOn: Binding(get: { model.status.longRange ?? false }, set: setLongRange)) {
                    Text(model.label("PowerBetterMode", "Long distance"))
                    Text(model.t("PowerModeSelectTips", "")).font(.caption)
                }
                .disabled(!model.ready || model.status.wired || model.status.longRange == nil)
            }
            if model.device.sensor.supports("MOUSEPAD_CAL") {
                LabeledContent {
                    Button(model.label("ManualCal", "Manual")) { startCalibration() }.disabled(!model.ready)
                } label: {
                    Text(model.label("MousepadSurfaceCal", "Mousepad surface calibration"))
                    Text(model.t("MousepadSurfaceCalTips", "")).font(.caption)
                }
            }
            LabeledContent(model.t("App_SystemMouseSettings", "System mouse settings")) {
                Button(model.t("App_Open", "Open")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Mouse-Settings.extension")!)
                }
            }
        }
    }

    private func setLongRange(_ enabled: Bool) {
        guard !model.status.wired else {
            model.inform(model.t("CantSet", "Must be in wireless mode to set"))
            return
        }
        model.setLongRange(enabled)
    }

    private func startCalibration() {
        calibrating = true
        Task {
            try? await Task.sleep(for: Self.calibrationDuration)
            if calibrating == true { calibrating = false }
        }
    }

    // MARK: Other

    private var otherSection: some View {
        Section(model.label("Other", "Other")) {
            actionRow(model.label("PairingTool", "Pairing tool"), model.t("PairTips", ""), model.label("Pair", "Pair"), action: pair)
            actionRow(model.label("ResetConfig", "Restore factory settings"), "", model.label("customButton_Reset", "Restore"), action: restoreDefaults)
            actionRow(model.label("customButton_Export", "Export"), "", model.label("customButton_Export", "Export"), action: exportConfig)
            actionRow(model.label("customButton_Import", "Import"), "", model.label("customButton_Import", "Import"), action: importConfig)
        }
    }

    private func actionRow(_ title: String, _ subtitle: String, _ button: String, action: @escaping () -> Void) -> some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            Text(title)
            if !subtitle.isEmpty { Text(subtitle).font(.caption) }
        }
    }

    private func confirm(_ title: String, _ message: String, confirmTitle: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle).hasDestructiveAction = true
        alert.addButton(withTitle: model.label("Cancel", "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func pair() {
        if model.status.wired {
            model.inform(model.t("CantPair", "Must be in wireless mode to pair"))
        } else if model.status.node == nil {
            model.inform(model.t("NoPairDevice", "No receiver is detected"))
        } else if confirm(model.label("PairingTool", "Pairing tool"), model.t("PairTips", ""), confirmTitle: model.label("StartPair", "Start Pair")) {
            model.startPairing()
        }
    }

    private func restoreDefaults() {
        guard model.ready else {
            model.inform(model.t("Offline", "Device Offline, Please move mouse"))
            return
        }
        if confirm(model.label("ResetConfig", "Restore factory settings"), model.t("ResetConfigTips", ""), confirmTitle: model.label("customButton_Reset", "Restore")) {
            model.restoreDefaults()
        }
    }

    private func exportConfig() {
        guard let flash = model.flash else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(model.device.name).kysona.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Storage.exportConfig(flash, device: model.device, to: url)
        } catch {
            model.inform(model.t("App_ExportConfigFailed", "Could not export the configuration"), error.localizedDescription)
        }
    }

    private func importConfig() {
        guard model.ready else {
            model.inform(model.t("Offline", "Device Offline, Please move mouse"))
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var imported = try Storage.importConfig(from: url, device: model.device)
            let supported = ReportRate.options(device: model.device, receiverType: model.status.receiverType)
            if !supported.contains(ReportRate.hertz(forEncoded: imported.config.reportRate) ?? 0) {
                imported.config.reportRate = ReportRate.encoded[1000]!
            }
            model.replaceFlash(imported)
            model.showToast(model.t("ImportConfig", "Import config success"))
        } catch {
            model.inform(model.t("ErrorConfig", "Config file error"), error.localizedDescription)
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section(model.t("App_General", "General")) {
            Picker(model.label("Language", "Language"), selection: Binding(get: { model.language.fileName }, set: { model.changeLanguage($0) })) {
                ForEach(LanguageLoader.availableLanguages(), id: \.self) { Text(LanguageLoader.displayName($0)).tag($0) }
            }
            Toggle(isOn: Binding(get: { loginItemState != .disabled }, set: setLaunchAtLogin)) {
                Text(model.label("RunOnBoot", "Run On System Boot"))
                if loginItemState == .requiresApproval {
                    Text(model.t("App_LoginItemApproval", "Allow Kysona M600 in System Settings › General › Login Items.")).font(.caption)
                }
            }
            .onAppear { loginItemState = LoginItem.state }
            if loginItemState == .requiresApproval {
                Button(model.t("App_OpenLoginItems", "Open Login Items")) { LoginItem.openSystemSettings() }
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            model.inform(model.t("App_AutostartFailed", "Could not change the login item."), error.localizedDescription)
        }
        loginItemState = LoginItem.state
    }
}

struct CalibrationState: Identifiable {
    let running: Bool
    var id: Bool { running }
}

/// Cosmetic, as in the vendor app: no command is sent to the mouse.
struct CalibrationSheet: View {
    @Environment(AppModel.self) private var model
    let running: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(model.label("MousepadSurfaceCal", "Mousepad surface calibration")).font(.headline)
            if running {
                ProgressView()
                Text(model.t("BeingCal", "Calibrating..."))
            } else {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                Text(model.t("CalPass", "Cal Pass"))
            }
            Button(model.label("Back", "Back"), action: onClose).disabled(running)
        }
        .padding(24)
        .frame(width: 320)
    }
}
