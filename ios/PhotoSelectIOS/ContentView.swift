import Photos
import SwiftUI

struct ContentView: View {
    @StateObject private var model = PhotoLibraryModel()
    @State private var cleanupDialogVisible = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.authorizationStatus {
                case .authorized, .limited:
                    libraryView
                case .notDetermined:
                    accessView(
                        title: "PhotoSelect для iOS",
                        message: "Разрешите доступ к Фото, чтобы отметить лучшие снимки и потом удалить неудачные через системное подтверждение."
                    )
                case .denied, .restricted:
                    accessView(
                        title: "Нет доступа к Фото",
                        message: "Откройте Настройки iOS и разрешите PhotoSelect доступ к медиатеке."
                    )
                @unknown default:
                    accessView(title: "Неизвестный статус доступа", message: "Попробуйте открыть настройки приложения.")
                }
            }
            .navigationTitle("PhotoSelect")
            .toolbar {
                if model.authorizationStatus == .authorized || model.authorizationStatus == .limited {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Обновить") { model.loadAssets() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Очистка") { cleanupDialogVisible = true }
                            .disabled(model.isWorking || model.items.isEmpty)
                    }
                }
            }
            .confirmationDialog("Что удалить?", isPresented: $cleanupDialogVisible, titleVisibility: .visible) {
                Button("Просмотренные без «Оставить» (\(model.reviewedWithoutKeepCandidates.count))", role: .destructive) {
                    model.deleteReviewedWithoutKeep()
                }
                .disabled(model.reviewedWithoutKeepCandidates.isEmpty)

                Button("Оценка 1–2 без «Оставить» (\(model.lowRatedCandidates.count))", role: .destructive) {
                    model.deleteLowRated()
                }
                .disabled(model.lowRatedCandidates.isEmpty)
            } message: {
                Text("iOS покажет отдельное системное подтверждение удаления из медиатеки Фото.")
            }
            .onAppear { model.start() }
        }
    }

    private var libraryView: some View {
        VStack(spacing: 12) {
            Picker("Фильтр", selection: $model.filter) {
                ForEach(PhotoFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal)

            HStack {
                Text("Фото: \(model.filteredItems.count) из \(model.items.count)")
                Spacer()
                Text("Оставить: \(model.items.filter(\.keep).count)")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal)

            if let message = model.statusMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                    ForEach(model.filteredItems) { item in
                        NavigationLink(value: item.id) {
                            PhotoTile(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }
        }
        .navigationDestination(for: String.self) { id in
            PhotoDetailView(id: id, model: model)
        }
    }

    private func accessView(title: String, message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Разрешить доступ к Фото") {
                model.requestAccess()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

private struct PhotoTile: View {
    let item: PhotoAssetItem

    var body: some View {
        ZStack(alignment: .topTrailing) {
            AssetThumbnailView(id: item.id)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .trailing, spacing: 4) {
                if item.keep {
                    Label("Оставить", systemImage: "checkmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.green)
                }
                if item.rating > 0 {
                    Text(String(repeating: "★", count: item.rating))
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                }
                if !item.reviewed {
                    Circle()
                        .fill(.blue)
                        .frame(width: 8, height: 8)
                }
            }
            .padding(6)
            .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .padding(6)
        }
    }
}

private struct PhotoDetailView: View {
    let id: String
    @ObservedObject var model: PhotoLibraryModel

    var body: some View {
        VStack(spacing: 14) {
            AssetFullImageView(id: id)
                .background(Color.black.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)

            if let item = model.item(id: id) {
                VStack(spacing: 8) {
                    Text(item.filename)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(item.pixelWidth)×\(item.pixelHeight)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        model.toggleKeep(id)
                    } label: {
                        Label(item.keep ? "Оставить" : "Отметить «Оставить»", systemImage: item.keep ? "checkmark.circle.fill" : "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(item.keep ? .green : .blue)

                    StarRatingView(rating: item.rating) { rating in
                        model.setRating(rating, for: id)
                    }
                }
                .padding(.bottom)
            }
        }
        .navigationTitle("Просмотр")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.markReviewed(id) }
    }
}
