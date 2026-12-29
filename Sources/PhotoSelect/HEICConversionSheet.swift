import PhotoSelection
import SwiftUI

struct HEICConversionSheet: View {
    let conversion: HEICConversion
    let favoritePaths: Set<String>
    let onConfirm: (HEICConversion, Bool) -> Void
    let onCancel: () -> Void

    @State private var keepingOriginals = true
    @State private var protectFavorites = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let protectedConversion = conversion.excludingFavorites(favoritePaths, keepingOriginals: keepingOriginals)
            let favoriteCount = conversion.count - protectedConversion.count
            let finalConversion = protectFavorites ? protectedConversion : conversion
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
                if favoriteCount > 0 {
                    FavoriteProtectionToggle(isOn: $protectFavorites, favoriteCount: favoriteCount)
                    let summary = finalConversion.sourceSummary
                    Text("Оригиналов к замене: \(summary.count) · \(summary.sizeDescription)")
                        .fontWeight(.semibold)
                }
            }
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Конвертировать") { onConfirm(finalConversion, keepingOriginals) }
                    .buttonStyle(.borderedProminent)
                    .disabled(finalConversion.count == 0)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
