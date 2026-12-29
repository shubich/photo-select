import PhotoSelection
import SwiftUI

struct PhotoMetadataRemovalSheet: View {
    let photos: [Photo]
    let onConfirm: ([Photo]) -> Void
    let onCancel: () -> Void

    var body: some View {
        let supported = photos.filter(PhotoMetadataRemoval.supports)
        VStack(alignment: .leading, spacing: 14) {
            Text("Удалить метаданные?").font(.title2.bold())
            if photos.count == 1, let photo = photos.first {
                Text(photo.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(photo.name)
            } else {
                Text("Файлов к обработке: \(supported.count)").fontWeight(.semibold)
            }
            Text("Будут удалены встроенные сведения о съёмке, например геопозиция, дата и модель камеры. Изображение не перекодируется: качество, разрешение и ориентация сохранятся.")
            Text("Файлы будут обновлены на месте без резервной копии. Если метаданные нельзя удалить без перекодирования, исходный файл не изменится.")
                .foregroundStyle(.secondary)
            if supported.count < photos.count {
                Text("Файлов неподдерживаемых форматов будет пропущено: \(photos.count - supported.count).")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Удалить метаданные", role: .destructive) { onConfirm(supported) }
                    .buttonStyle(.borderedProminent)
                    .disabled(supported.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
