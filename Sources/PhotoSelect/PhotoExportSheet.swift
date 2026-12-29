import PhotoSelection
import SwiftUI

struct PhotoExportSheet: View {
    enum Scope {
        case selection, folder

        var title: String {
            switch self {
            case .selection: "Экспорт выбранных снимков"
            case .folder: "Экспорт снимков из папки"
            }
        }
    }

    let count: Int
    let scope: Scope
    let includesSubfolders: Bool
    let onContinue: (PhotoExportOptions) -> Void
    let onCancel: () -> Void

    @State private var jpeg = false
    @State private var compression: PhotoResize.Preset?
    @State private var quality = 90.0
    @State private var includesMetadata = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(scope.title).font(.title2.bold())
            Text("Снимков к экспорту: \(count)").fontWeight(.semibold)
            if scope == .folder {
                Text(includesSubfolders
                     ? "Все снимки в папке и подпапках, независимо от выделения, поиска и фильтров."
                     : "Все снимки в открытой папке, независимо от выделения, поиска и фильтров.")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Picker("Формат", selection: $jpeg) {
                    Text("Исходный").tag(false)
                    Text("JPEG").tag(true)
                }
                if jpeg {
                    Slider(value: $quality, in: 1...100, step: 1) {
                        Text("Качество JPEG: \(Int(quality))%")
                    }
                }
                PhotoCompressionPresetPicker("Сжатие", selection: $compression, allowsOriginal: true)
                Toggle("Сохранять метаданные", isOn: $includesMetadata)
            }
            if !includesMetadata || compression != nil || jpeg {
                Text(includesMetadata
                     ? "При перекодировании сохраняются метаданные, совместимые с форматом. Дополнительные данные изображения могут не перенестись."
                     : "Сведения о съёмке, например геопозиция и модель камеры, не попадут в копии. Если формат и размер не меняются, метаданные удаляются без перекодирования.")
                    .foregroundStyle(.secondary)
            }
            Text("Оригиналы и существующие файлы в папке назначения не изменятся.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Выбрать папку…") {
                    onContinue(PhotoExportOptions(format: jpeg ? .jpeg(quality: Int(quality)) : .original,
                                                  compression: compression,
                                                  includesMetadata: includesMetadata))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460)
    }
}
