import CoreGraphics
import PhotoSelection
import SwiftUI

struct PhotoResizeComparison: View {
    let title: String
    let result: PhotoCopies
    let summary: String
    let onClose: () -> Void
    let onReviewRemoval: (() -> Void)?
    @State private var index = 0
    @State private var camera = PhotoComparisonCamera(actualSize: true)
    @State private var images: (before: CGImage, after: CGImage)?
    @State private var imageError: String?

    var body: some View {
        let original = result.sources[index]
        let copy = result.copies[index]
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button("Вписать в окно") { camera = PhotoComparisonCamera() }
                Button("100%") { camera = PhotoComparisonCamera(actualSize: true) }
                    .disabled(camera.actualSize)
            }
            Text(summary).foregroundStyle(.secondary)
            GeometryReader { geometry in
                let paneWidth = max(0, floor((geometry.size.width - 25) / 2))
                HStack(spacing: 12) {
                    pane("До — оригинал", photo: original, image: images?.before)
                        .frame(width: paneWidth)
                    Divider().frame(width: 1)
                    pane("После — копия", photo: copy, image: images?.after)
                        .frame(width: paneWidth)
                }
            }
            Text("При 100% пиксель копии равен пикселю экрана. Исходник приведён к размеру копии, чтобы сравнить тот же участок. Перетаскивайте любое фото, чтобы перемещать оба.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !result.failures.isEmpty {
                DisclosureGroup("Не удалось сжать: \(result.failures.count)") {
                    ScrollView {
                        Text(result.failures.joined(separator: "\n"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 88)
                }
            }
            HStack {
                if result.copies.count > 1 {
                    navigationButton(-1)
                    Text("\(index + 1) из \(result.copies.count)").monospacedDigit()
                    navigationButton(1)
                }
                Spacer()
                if let onReviewRemoval {
                    Button(result.copies.count == 1 ? "Оставить оригинал" : "Оставить оригиналы", action: onClose)
                        .keyboardShortcut(.cancelAction)
                    Button("К проверке перед переносом…", action: onReviewRemoval)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Готово", action: onClose).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 850, minHeight: 510)
        .task(id: copy.id) { await load(original: original, copy: copy) }
    }

    private func pane(_ title: String, photo: Photo, image: CGImage?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(photo.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(photo.name)
            Text(photo.byteCount.map { PhotoStorageSummary.formattedSize(bytes: Decimal($0)) }
                 ?? "Размер файла неизвестен")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Group {
                if let image {
                    PhotoComparisonViewport(image: image, name: photo.name, camera: $camera)
                        .id(photo.id)
                } else if let imageError {
                    Text("Не удалось показать сравнение.\n\(imageError)")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func navigationButton(_ offset: Int) -> some View {
        let next = index + offset
        let title = offset < 0 ? "Предыдущая пара" : "Следующая пара"
        return Button {
            guard result.copies.indices.contains(next) else { return }
            images = nil
            imageError = nil
            camera = PhotoComparisonCamera(actualSize: camera.actualSize)
            index = next
        } label: {
            Label(title, systemImage: offset < 0 ? "chevron.left" : "chevron.right").labelStyle(.iconOnly)
        }
        .help(title)
        .disabled(!result.copies.indices.contains(next))
    }

    private func load(original: Photo, copy: Photo) async {
        let task = Task.detached(priority: .userInitiated) {
            try PhotoResize.comparisonImages(original: original, copy: copy)
        }
        let loaded = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, result.copies[index].id == copy.id else { return }
        switch loaded {
        case .success(let pair): images = pair
        case .failure(let error): imageError = error.localizedDescription
        }
    }
}
