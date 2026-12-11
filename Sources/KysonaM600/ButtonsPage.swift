import KysonaCore
import SwiftUI

struct ButtonsPage: View {
    @Environment(AppModel.self) private var model
    @State private var editingKey: EditingKey?

    struct EditingKey: Identifiable {
        let index: Int
        var id: Int { index }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            MouseImage(onSelect: edit)
                .disabled(!model.ready)
            DeviceForm {
                Section(model.label("label_KeyList", "Keys List")) {
                    ForEach(model.device.visibleKeyIndices, id: \.self) { index in
                        Button { edit(index) } label: {
                            HStack {
                                Text(verbatim: "\(index + 1)")
                                    .font(.headline)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Color.accentColor.opacity(0.2)))
                                Text(description(index))
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section {
                    ComboPicker(title: model.label("label_KeyDebounce", "Debounce Time"),
                                items: model.language.debounceTimes,
                                selection: model.flash?.config.debounceMs ?? 0) { value in
                        model.update { $0.config.debounceMs = value }
                    }
                } footer: {
                    Text(model.t("DebounceTips", "")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $editingKey) { key in
            BindingSheet(keyIndex: key.index)
        }
    }

    private func edit(_ index: Int) {
        guard model.ready else { return }
        editingKey = EditingKey(index: index)
    }

    private func description(_ index: Int) -> String {
        guard let flash = model.flash else { return "—" }
        return Bindings.describe(flash, index: index, language: model.language, sensor: model.device.sensor)
    }
}

struct MouseImage: View {
    @Environment(AppModel.self) private var model
    let onSelect: (Int) -> Void

    static let size = CGSize(width: 432, height: 356)
    static let hotspotSize: CGFloat = 30

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = NSImage(contentsOf: VendorResources.url("images/dev\(model.device.imageIndex).png")) {
                Image(nsImage: image)
            }
            ForEach(model.device.visibleKeyIndices, id: \.self) { index in
                let layout = model.device.keyLayout[index]
                Button { onSelect(index) } label: {
                    Text(verbatim: "\(index + 1)")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: Self.hotspotSize, height: Self.hotspotSize)
                        .background(Circle().fill(Color.accentColor))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .offset(x: CGFloat(layout.x), y: CGFloat(layout.y))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}
