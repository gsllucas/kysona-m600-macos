import KysonaCore
import SwiftUI

struct PerformancePage: View {
    @Environment(AppModel.self) private var model

    static let cordedMode = 10
    static let brightnessByLevel = [1: 16, 2: 30, 3: 60, 4: 90, 5: 128, 6: 150, 7: 180, 8: 210, 9: 230, 10: 255]

    static func brightnessLevel(_ value: Int) -> Int {
        if value % 30 == 0 { return value / 30 + 1 }
        return [16: 1, 128: 5, 230: 9, 255: 10][value] ?? 5
    }

    private var flash: FlashMap { model.flash ?? FlashMap() }
    private var sensor: SensorSpec { model.device.sensor }

    var body: some View {
        DeviceForm {
            dpiSection
            reportRateSection
            sensorSection
            dpiLightSection
        }
    }

    // MARK: DPI

    private var dpiSection: some View {
        Section(model.label("label_DPISetting", "DPI Setting")) {
            Stepper(value: Binding(get: { flash.config.stageCount.clamped(to: 1 ... model.device.maxStages) },
                                   set: { count in
                                       model.update {
                                           $0.config.stageCount = count
                                           $0.config.currentStage = min($0.config.currentStage, count - 1)
                                       }
                                   }),
                    in: 1 ... model.device.maxStages) {
                LabeledContent(model.label("label_DPIGrade", "DPI Stages"), value: "\(flash.config.stageCount)")
            }
            ForEach(0 ..< flash.config.stageCount.clamped(to: 1 ... model.device.maxStages), id: \.self) { index in
                DpiStageRow(index: index)
            }
        }
    }

    // MARK: Report rate

    private var reportRateSection: some View {
        let rates = ReportRate.options(device: model.device, receiverType: model.status.receiverType)
        let current = ReportRate.hertz(forEncoded: flash.config.reportRate).flatMap { rates.contains($0) ? $0 : nil } ?? 1000
        return Section(model.label("label_Report", "Report Rate")) {
            Picker(model.label("label_Report", "Report Rate"), selection: Binding(get: { current }, set: { hertz in
                model.update { $0.config.reportRate = ReportRate.encoded[hertz] ?? 1 }
            })) {
                ForEach(rates, id: \.self) { Text(verbatim: "\($0) Hz").tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: Sensor

    private var isCorded: Bool {
        model.status.wired || ReportRate.highSpeedEncoded.contains(flash.config.reportRate)
    }

    private var sensorSection: some View {
        Section(model.label("label_SensorSetting", "Sensor Setting")) {
            ComboPicker(title: model.label("label_LOD", "LOD"), items: model.language.combo("customComboBox_LOD"),
                        selection: flash.config.liftOffDistance) { value in model.update { $0.config.liftOffDistance = value } }
                .disabled(!sensor.supports("LOD_CAL"))
                .help(model.t("LODDes", ""))
            sensorModePicker
            if sensor.supports("MOTION_SYNC") {
                Toggle(model.label("label_MotionSync", "Motion Sync"), isOn: configToggle(\.motionSync))
            }
            if sensor.supports("FIXLINE") {
                Toggle(model.label("label_FixLine", "Angle snapping"), isOn: configToggle(\.angleSnapping))
            }
            if sensor.supports("RIPPLE") {
                Toggle(model.label("label_Ripple", "Ripple Control"), isOn: configToggle(\.rippleControl))
            }
            Toggle(isOn: configToggle(\.peakPerformance)) {
                Text(model.label("label_FullPerformance", "Peak Performance"))
                Text(model.t("FullPerformanceDes", "")).font(.caption)
            }
            ComboPicker(title: model.label("label_FullPerformance", "Peak Performance"),
                        items: model.language.combo("customComboBox_FullPerformance"),
                        selection: flash.config.peakPerformanceTime) { value in model.update { $0.config.peakPerformanceTime = value } }
                .disabled(!flash.config.peakPerformance)
        }
    }

    @ViewBuilder
    private var sensorModePicker: some View {
        let all = model.language.combo("customComboBox_ModeSelect")
        if isCorded {
            ComboPicker(title: model.label("label_ModeSelect", "Mode"), items: all, selection: all.last?.value ?? 0) { _ in }
                .disabled(true)
        } else {
            ComboPicker(title: model.label("label_ModeSelect", "Mode"), items: all.filter { $0.value != Self.cordedMode },
                        selection: flash.config.sensorMode) { value in model.update { $0.config.sensorMode = value } }
                .disabled(!sensor.supports("SENSOR_MODE_SEL"))
                .help(model.t("ModeSelectDes", ""))
        }
    }

    private func configToggle(_ path: WritableKeyPath<MouseConfig, Bool>) -> Binding<Bool> {
        Binding(get: { flash.config[keyPath: path] }, set: { value in model.update { $0.config[keyPath: path] = value } })
    }

    // MARK: DPI light

    private var dpiEffect: Int { flash.dpiLed.enabled > 0 ? min(flash.dpiLed.mode, 2) : 0 }

    private var dpiLightSection: some View {
        let effects = model.language.combo("customComboBox_DPIEffect")
        return Section(model.label("label_DPIEffect", "DPI Light Effects")) {
            Picker(model.label("label_DPIEffect", "DPI Light Effects"), selection: Binding(get: { dpiEffect }, set: { effect in
                model.update {
                    $0.dpiLed.enabled = effect > 0 ? 1 : 0
                    if effect > 0 { $0.dpiLed.mode = effect }
                }
            })) {
                ForEach(effects.indices, id: \.self) { Text(effects[$0].text).tag($0) }
            }
            LevelSlider(title: model.label("label_DPIBrightness", "Brightness"), range: 1 ... 10,
                        value: Self.brightnessLevel(flash.dpiLed.brightness)) { level in
                model.update { $0.dpiLed.brightness = Self.brightnessByLevel[level] ?? 128 }
            }
            .disabled(dpiEffect != 1)
            LevelSlider(title: model.label("label_DPISpeed", "Speed"), range: 1 ... 5, value: flash.dpiLed.speed.clamped(to: 1 ... 5)) { speed in
                model.update { $0.dpiLed.speed = speed }
            }
            .disabled(dpiEffect != 2)
        }
    }
}

struct DpiStageRow: View {
    @Environment(AppModel.self) private var model
    let index: Int
    @State private var text = ""

    private var stage: DpiStage { model.flash?.dpiStages[index] ?? DpiStage() }
    private var sensor: SensorSpec { model.device.sensor }
    private var dpi: Int {
        let value = DPI.decode(sensor, raw: stage.raw, extension_: stage.extension_)
        return value > 0 ? value : sensor.minimum
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.update { $0.config.currentStage = index }
            } label: {
                Image(systemName: model.flash?.config.currentStage == index ? "largecircle.fill.circle" : "circle")
            }
            .buttonStyle(.plain)
            Text(verbatim: "DPI \(index + 1)").frame(width: 56, alignment: .leading)
            Slider(value: Binding(get: { Double(dpi) }, set: { setDpi(Int($0)) }),
                   in: Double(sensor.minimum) ... Double(sensor.maximum))
            TextField("", text: $text)
                .frame(width: 70)
                .multilineTextAlignment(.trailing)
                .onSubmit { setDpi(Int(text) ?? dpi) }
            Stepper("", onIncrement: { setDpi(dpi + step(above: dpi)) }, onDecrement: { setDpi(dpi - step(above: dpi - 1)) })
                .labelsHidden()
            ColorPicker("", selection: Binding(get: { Color(stage.color) }, set: { color in
                model.update { $0.dpiStages[index].color = RGB(color) }
            }), supportsOpacity: false)
            .labelsHidden()
        }
        .onAppear { text = "\(dpi)" }
        .onChange(of: dpi) { text = "\(dpi)" }
    }

    private func step(above value: Int) -> Int {
        sensor.ranges.first { value < $0.maximum }?.step ?? sensor.ranges.last?.step ?? 50
    }

    private func setDpi(_ requested: Int) {
        let snapped = DPI.snap(sensor, requested)
        let encoded = DPI.encode(sensor, snapped)
        text = "\(snapped)"
        model.update {
            $0.dpiStages[index].raw = encoded.raw
            $0.dpiStages[index].rawY = encoded.raw
            $0.dpiStages[index].extension_ = encoded.extension_
        }
    }
}

struct LevelSlider: View {
    let title: String
    let range: ClosedRange<Int>
    let value: Int
    let onChange: (Int) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { Double(value) }, set: { onChange(Int($0.rounded())) }),
                       in: Double(range.lowerBound) ... Double(range.upperBound), step: 1)
                    .frame(width: 220)
                Text(verbatim: "\(value)").monospacedDigit().frame(width: 24)
            }
        }
    }
}
