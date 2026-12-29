import PhotoSelection
import SwiftUI

struct PhotoResizeSheet: View {
    let resize: PhotoResize
    let onConfirm: (PhotoResize.Options, Bool) -> Void
    let onCancel: () -> Void

    private let presets: [PhotoResize.Preset]
    @State private var selectedPreset: PhotoResize.Preset?
    @State private var editedAxis: PhotoResize.Axis = .width
    @State private var input: String?
    @State private var keepingOriginal = true

    init(resize: PhotoResize, onConfirm: @escaping (PhotoResize.Options, Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.resize = resize
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        let available = PhotoResize.Preset.allCases.filter { resize.targetSize(for: .preset($0)) != nil }
        presets = available
        _selectedPreset = State(initialValue: available.contains(.balanced) ? .balanced : available.first)
    }

    private var options: PhotoResize.Options? {
        if let selectedPreset { return .preset(selectedPreset) }
        let pixels = input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? String(resize.original[editedAxis])
        return Int(pixels).map { .custom(pixels: $0, axis: editedAxis) }
    }

    private var target: PhotoResize.Size? {
        options.flatMap { resize.targetSize(for: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Изменить разрешение").font(.title2.bold())
            Text(resize.photo.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(resize.photo.name)
            Text("Оригинал: \(originalDetails)")
                .foregroundStyle(.secondary)
            Picker("Вариант", selection: $selectedPreset) {
                ForEach(presets, id: \.self) { preset in
                    if let size = resize.targetSize(for: .preset(preset)) {
                        Text("\(preset.title) — \(size.width) × \(size.height)")
                            .tag(Optional(preset))
                    }
                }
                Text("Свой размер…").tag(nil as PhotoResize.Preset?)
            }
            if selectedPreset == nil {
                HStack {
                    sizeField("Ширина", axis: .width)
                    sizeField("Высота", axis: .height)
                }
                Text("Измените любую сторону — вторая пересчитается автоматически.")
                if target == nil {
                    Text("Допустимо до 16 384 пикселей на сторону и до 40 мегапикселей.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Пресет сохраняет копию, только если она занимает меньше места.")
                    .foregroundStyle(.secondary)
            }
            Toggle("Оставить оригинал", isOn: $keepingOriginal)
            if !keepingOriginal {
                Text("Оригинал попадёт в Корзину только после проверки, что копия читается и весит меньше. Место освободится после очистки Корзины.")
                    .foregroundStyle(.secondary)
            }
            Text("Копия сохраняется в том же формате. Не все метаданные переносятся.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button(keepingOriginal ? "Сохранить копию" : "Заменить копией") {
                    if let options { onConfirm(options, keepingOriginal) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(target == nil || target == resize.original)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var originalDetails: String {
        let size = "\(resize.original.width) × \(resize.original.height) пикселей"
        guard let bytes = resize.photo.byteCount else { return size }
        return "\(size) · \(Int64(clamping: bytes).formatted(.byteCount(style: .file)))"
    }

    private func sizeField(_ title: LocalizedStringKey, axis: PhotoResize.Axis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            TextField(title, text: Binding(
                get: {
                    guard let input else { return String(resize.original[axis]) }
                    if editedAxis == axis { return input }
                    return target.map { String($0[axis]) } ?? ""
                },
                set: { value in
                    editedAxis = axis
                    input = value
                }
            ))
            .labelsHidden()
        }
    }
}

struct PhotoCompressionSheet: View {
    let photos: [Photo]
    let favoritePaths: Set<String>
    let onConfirm: (PhotoResize.Preset, [Photo], Bool) -> Void
    let onCancel: () -> Void
    @State private var preset: PhotoResize.Preset = .balanced
    @State private var keepingOriginals = true
    @State private var protectFavorites = true

    var body: some View {
        let supported = photos.filter(PhotoResize.supports)
        let nonFavorites = supported.filter { !favoritePaths.contains($0.url.path) }
        let favoriteCount = supported.count - nonFavorites.count
        let targets = !keepingOriginals && protectFavorites ? nonFavorites : supported
        VStack(alignment: .leading, spacing: 14) {
            Text("Сжать выбранные фото").font(.title2.bold())
            Text("Фото для сжатия: \(targets.count) из \(photos.count).")
            if supported.count < photos.count {
                Text("Фото в неподдерживаемых форматах будут пропущены.")
                    .foregroundStyle(.secondary)
            }
            Picker("Вариант", selection: $preset) {
                ForEach(PhotoResize.Preset.allCases, id: \.self) { preset in
                    Text("\(preset.title) — \(preset.rawValue)% от длинной стороны").tag(preset)
                }
            }
            Toggle("Оставить оригиналы", isOn: $keepingOriginals)
            if !keepingOriginals {
                if favoriteCount > 0 {
                    FavoriteProtectionToggle(isOn: $protectFavorites, favoriteCount: favoriteCount)
                }
                Text("Каждый оригинал попадёт в Корзину только после сохранения и проверки меньшей копии.")
                    .foregroundStyle(.secondary)
            }
            Text("Копии сохраняются в той же папке только если получились легче. Не все метаданные переносятся.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button(keepingOriginals ? "Сохранить копии" : "Заменить копиями") {
                    onConfirm(preset, targets, keepingOriginals)
                }
                .buttonStyle(.borderedProminent)
                .disabled(targets.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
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
