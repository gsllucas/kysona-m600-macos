import KysonaCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("selectedTab") private var selectedTab = Tab.buttons

    enum Tab: String {
        case buttons, performance, macros, lighting, settings
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            StatusBanner()
            TabView(selection: $selectedTab) {
                ButtonsPage().tabItem { Label(model.t("App_TabButtons", "Buttons"), systemImage: "computermouse") }.tag(Tab.buttons)
                PerformancePage().tabItem { Label(model.t("App_TabPerformance", "DPI / Sensor"), systemImage: "gauge.with.dots.needle.67percent") }.tag(Tab.performance)
                MacrosPage().tabItem { Label(model.t("Macro", "Macro"), systemImage: "record.circle") }.tag(Tab.macros)
                if model.device.hasLightBar {
                    LightingPage().tabItem { Label(model.t("App_TabLighting", "Lighting"), systemImage: "lightbulb") }.tag(Tab.lighting)
                }
                SettingsPage().tabItem { Label(model.t("App_TabSettings", "Settings"), systemImage: "gearshape") }.tag(Tab.settings)
            }
            .padding()
        }
        .frame(minWidth: 960, minHeight: 640)
        .navigationTitle(model.status.node == nil ? "Kysona M600" : "Kysona \(model.device.name)")
        .toolbar {
            if model.status.batteryLevel != nil, model.status.link != .noReceiver {
                ToolbarItem(placement: .primaryAction) { BatteryIndicator() }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.default, value: model.toast)
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: alert.message.isEmpty ? nil : Text(alert.message))
        }
    }
}

struct StatusBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let text = message {
            HStack {
                Image(systemName: model.status.link == .loading ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle")
                Text(text)
                Spacer()
                if model.status.link == .offline {
                    Button(model.label("Retry", "Retry")) { model.refresh() }
                }
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.15))
        }
    }

    private var message: String? {
        switch model.status.link {
        case .ready: return model.flash == nil ? model.t("DeviceConnecting", "Please wait, update happening") : nil
        case .noReceiver: return model.t("ConnectDevice", "Please Connect Your Gaming Device")
        case .offline: return model.t("Offline", "Device Offline, Please move mouse")
        case .loading: return model.t("DeviceConnecting", "Please wait, update happening")
        }
    }
}

struct BatteryIndicator: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let level = model.status.batteryLevel, model.status.link != .noReceiver {
            Label(String("\(level)%"), systemImage: BatteryIndicator.symbol(level: level, charging: model.status.charging))
                .labelStyle(.titleAndIcon)
        }
    }

    static func symbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case 81...: return "battery.100percent"
        case 41...: return "battery.75percent"
        case 16...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

/// A form section that is greyed out while the mouse is not ready.
struct DeviceForm<Content: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form(content: content)
            .formStyle(.grouped)
            .disabled(!model.ready)
    }
}
