import KysonaCore
import SwiftUI

struct LightingPage: View {
    @Environment(AppModel.self) private var model

    /// Controls each light bar mode uses: brightness, speed, colour.
    static let modeControls: [Int: (brightness: Bool, speed: Bool, color: Bool)] = [
        0: (false, false, false), 1: (true, true, false), 2: (true, true, true), 3: (true, false, true),
        4: (true, true, false), 5: (true, true, false), 6: (true, false, false),
    ]

    private var bar: LedBar { model.flash?.ledBar ?? LedBar() }
    private var mode: Int { bar.enabled > 0 ? Int(bar.mode) : 0 }
    private var controls: (brightness: Bool, speed: Bool, color: Bool) { Self.modeControls[mode] ?? (true, true, true) }

    var body: some View {
        DeviceForm {
            Section(model.label("label_LightMode", "Lighting Mode")) {
                ComboPicker(title: model.label("label_LightMode", "Lighting Mode"), items: model.language.combo("customComboBox_LEDMode"),
                            selection: mode) { value in
                    model.update {
                        $0.ledBar.enabled = value > 0 ? 1 : 0
                        if value > 0 { $0.ledBar.mode = UInt8(value) }
                    }
                }
                if controls.color {
                    ColorPicker(model.label("label_LEDColor", "Color"), selection: Binding(get: { Color(bar.color) }, set: { color in
                        model.update { $0.ledBar.color = RGB(color) }
                    }), supportsOpacity: false)
                }
                LevelSlider(title: model.label("label_LightBrightness", "Brightness"), range: 1 ... 10,
                            value: (Int(bar.brightness) + 1).clamped(to: 1 ... 10)) { level in
                    model.update { $0.ledBar.brightness = UInt8(level - 1) }
                }
                .disabled(!controls.brightness)
                LevelSlider(title: model.label("label_LightSpeed", "Speed"), range: 1 ... 10,
                            value: (Int(bar.speed) + 1).clamped(to: 1 ... 10)) { level in
                    model.update { $0.ledBar.speed = UInt8(level - 1) }
                }
                .disabled(!controls.speed)
            }
            Section {
                Toggle(model.label("label_MovingCloseLight", "Lights off when moving"), isOn: Binding(
                    get: { model.flash?.config.ledOffWhenMoving ?? false },
                    set: { value in model.update { $0.config.ledOffWhenMoving = value } }))
                ComboPicker(title: model.label("label_PowerSaveTime", "Power saving time"), items: model.language.combo("customComboBox_PowerSaveTime"),
                            selection: model.flash?.config.ledOffTime ?? 0) { value in model.update { $0.config.ledOffTime = value } }
            }
        }
    }
}
