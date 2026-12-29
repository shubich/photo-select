import PhotoSelection
import SwiftUI

struct PhotoCompressionSheet: View {
    enum Scope {
        case selection, folder

        var title: String {
            switch self {
            case .selection: "Сжать выбранные фото"
            case .folder: "Сжать фото в папке"
            }
        }
    }

    let photos: [Photo]
    let scope: Scope
    let onConfirm: (PhotoResize.Preset, [Photo], Bool) -> Void
    let onCancel: () -> Void
    @State private var preset: PhotoResize.Preset? = .balanced
    @State private var keepingOriginals = true

    var body: some View {
        let supported = photos.filter(PhotoResize.supports)
        VStack(alignment: .leading, spacing: 14) {
            Text(scope.title).font(.title2.bold())
            Text("Фото для сжатия: \(supported.count) из \(photos.count).")
            if supported.count < photos.count {
                Text("Фото в неподдерживаемых форматах будут пропущены.")
                    .foregroundStyle(.secondary)
            }
            PhotoCompressionPresetPicker("Вариант", selection: $preset)
            Toggle("Оставить оригиналы", isOn: $keepingOriginals)
            Text(keepingOriginals
                 ? "Уменьшенные копии сохранятся рядом с оригиналами."
                 : "Сначала вы увидите размер до и после сжатия. Оригиналы попадут в Корзину только после вашего подтверждения.")
                .foregroundStyle(.secondary)
            Text("Сохраняются только копии, которые занимают меньше места. Не все метаданные переносятся.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button(keepingOriginals ? "Сохранить уменьшенные копии" : "Подготовить замену…") {
                    if let preset { onConfirm(preset, supported, keepingOriginals) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(supported.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

struct PhotoCompressionPresetPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: PhotoResize.Preset?
    let allowsOriginal: Bool

    init(_ title: LocalizedStringKey, selection: Binding<PhotoResize.Preset?>, allowsOriginal: Bool = false) {
        self.title = title
        _selection = selection
        self.allowsOriginal = allowsOriginal
    }

    var body: some View {
        Picker(title, selection: $selection) {
            if allowsOriginal {
                Text("Без сжатия").tag(nil as PhotoResize.Preset?)
            }
            ForEach(PhotoResize.Preset.allCases, id: \.self) { preset in
                Text("\(preset.title) — \(preset.rawValue)% от длинной стороны").tag(Optional(preset))
            }
        }
    }
}

private extension PhotoResize.Preset {
    var title: String {
        switch self {
        case .highQuality: "Больше деталей"
        case .balanced: "Сбалансированный"
        case .compact: "Компактный"
        }
    }
}
