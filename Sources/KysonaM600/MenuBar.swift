import KysonaCore
import SwiftUI

struct MenuBarLabel: View {
    let model: AppModel?

    var body: some View {
        if let model, let level = model.status.batteryLevel, model.status.link != .noReceiver {
            Image(systemName: "computermouse.fill")
            Text(verbatim: "\(level)%")
        } else {
            Image(systemName: "computermouse")
        }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    let openWindow: () -> Void

    var body: some View {
        Text(summary)
        if model.ready, let flash = model.flash {
            if let dpi = model.currentDpi {
                Text(verbatim: "DPI \(dpi) · \(model.t("label_Report", "Report Rate").trimmingCharacters(in: CharacterSet(charactersIn: ":： "))) \(ReportRate.hertz(forEncoded: flash.config.reportRate).map(String.init) ?? "?") Hz")
            }
            if let profile = model.status.profileIndex {
                Picker(model.t("App_Profile", "Profile"), selection: Binding(get: { profile }, set: { model.setProfile($0) })) {
                    ForEach(model.language.combo("customComboBox_Config"), id: \.value) { Text($0.text).tag($0.value) }
                }
            }
        }
        Divider()
        Button(model.t("App_OpenWindow", "Open Kysona M600"), action: openWindow)
        Button(model.t("App_Quit", "Quit")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var summary: String {
        switch model.status.link {
        case .noReceiver: return model.t("App_LinkNoReceiver", "No receiver")
        case .offline: return "\(model.device.name) — \(model.t("App_LinkOffline", "Offline"))"
        case .loading: return "\(model.device.name) — \(model.t("App_LinkLoading", "Loading"))"
        case .ready:
            let battery = model.status.batteryLevel.map { " — \(model.t("App_InfoBattery", "Battery")) \($0)%" } ?? ""
            return model.device.name + battery
        }
    }
}
