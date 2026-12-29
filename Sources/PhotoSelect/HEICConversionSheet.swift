import PhotoSelection
import SwiftUI

struct HEICConversionSheet: View {
    let conversion: HEICConversion
    let onConfirm: (Bool) -> Void
    let onCancel: () -> Void

    @State private var keepingOriginals = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Конвертировать HEIC в JPEG?").font(.title2.bold())
            if let name = conversion.singleName {
                Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(name)
            } else {
                Text("Файлов HEIC/HEIF: \(conversion.count)").fontWeight(.semibold)
                Text("Область: вся открытая папка, независимо от фильтра.")
                    .foregroundStyle(.secondary)
            }
            Text("Копии .jpg появятся в той же папке. Существующие файлы не будут заменены.")
            Toggle("Оставить оригиналы HEIC/HEIF", isOn: $keepingOriginals)
            if !keepingOriginals {
                Text("Оригинал попадёт в Корзину только после проверки JPEG. В JPEG сохраняется только основной кадр.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Конвертировать") { onConfirm(keepingOriginals) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
