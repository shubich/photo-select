import Photos
import PhotosUI
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var model = PhotoLibraryModel()
    @State private var path: [ReviewRoute] = []
    @State private var cleanup: CleanupSession?
    @State private var pendingDeletion: CleanupPlan?
    @State private var showExport = false
    @State private var albumName = ""

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.hasAccess {
                    libraryView
                } else {
                    accessView
                }
            }
            .navigationTitle("PhotoSelect")
            .navigationDestination(for: ReviewRoute.self) { route in
                PhotoDetailView(route: route, model: model)
            }
            .toolbar {
                if model.hasAccess {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu("Действия", systemImage: "ellipsis.circle") {
                            Button("Проверить перед удалением", systemImage: "trash") {
                                cleanup = CleanupSession(model: model)
                            }
                            .disabled(!model.reviewsAvailable)
                            Button("Создать альбом из «Оставить»", systemImage: "rectangle.stack.badge.plus") {
                                albumName = "Фотоотбор"
                                showExport = true
                            }
                            .disabled(model.authorizationStatus != .authorized || model.keptItems.isEmpty)
                            Button("Обновить", systemImage: "arrow.clockwise", action: model.refresh)
                        }
                        .disabled(model.isWorking)
                    }
                }
            }
            .sheet(item: $cleanup, onDismiss: {
                guard let plan = pendingDeletion else { return }
                pendingDeletion = nil
                Task { await model.delete(plan) }
            }) { session in
                CleanupView(session: session) { plan in
                    pendingDeletion = plan
                    cleanup = nil
                }
            }
            .alert("Новый альбом", isPresented: $showExport) {
                TextField("Название", text: $albumName)
                Button("Создать") {
                    let title = albumName
                    Task { await model.exportKept(toAlbumNamed: title) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("В альбом добавятся \(model.keptItems.count) фото из «\(model.albumTitle)». Оригиналы не дублируются.")
            }
            .alert("Фотоотбор", isPresented: Binding(
                get: { model.statusMessage != nil },
                set: { if !$0 { model.statusMessage = nil } }
            )) {
                Button("OK") { model.statusMessage = nil }
            } message: {
                Text(model.statusMessage ?? "")
            }
        }
        .task { model.refresh() }
        .onChange(of: scenePhase) { if $0 == .active { model.refresh() } }
        .onChange(of: model.albumID) { _ in path.removeAll() }
        .onChange(of: model.authorizationStatus) { _ in
            if !model.hasAccess { path.removeAll() }
        }
    }

    private var libraryView: some View {
        let visible = model.filteredItems
        return VStack(spacing: 8) {
            if !model.reviewsAvailable {
                Label("Не удалось прочитать сохранённые отметки. Отбор и очистка отключены, данные не перезаписаны.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding(.horizontal)
            }

            if model.authorizationStatus == .limited {
                Text("Доступ только к выбранным фото")
                    .font(.footnote)
                LimitedAccessButton(onChange: model.refresh)
                    .frame(height: 44)
            }

            HStack {
                if model.authorizationStatus == .authorized {
                    Picker("Альбом", selection: Binding(get: { model.albumID }, set: model.selectAlbum)) {
                        Text("Вся медиатека").tag(nil as String?)
                        ForEach(model.albums, id: \.localIdentifier) { album in
                            Text(album.localizedTitle ?? "Без названия").tag(Optional(album.localIdentifier))
                        }
                    }
                    .pickerStyle(.menu)
                }
                Spacer()
                Picker("Фильтр", selection: $model.filter) {
                    ForEach(PhotoFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.menu)
            }
            .padding(.horizontal)

            Text("Фото: \(visible.count) из \(model.items.count) · Оставить: \(model.keptItems.count)")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if model.isWorking { ProgressView("Обработка…") }

            if visible.isEmpty {
                Spacer()
                Text(model.items.isEmpty ? "Здесь пока нет фото" : "Нет фото по этому фильтру")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(visible) { item in
                            Button {
                                path.append(ReviewRoute(id: item.id, ids: visible.map(\.id)))
                            } label: {
                                PhotoTile(item: item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(photoLabel(item))
                            .accessibilityValue(reviewLabel(item.review))
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private var accessView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(model.authorizationStatus == .notDetermined ? "Отберите лучшие фото" : "Нет доступа к Фото")
                .font(.title2.weight(.semibold))
            if model.authorizationStatus == .notDetermined {
                Text("Разрешите доступ к Фото, чтобы листать снимки и отмечать удачные.")
                Button("Разрешить доступ к Фото") { Task { await model.requestAccess() } }
                    .buttonStyle(.borderedProminent)
            } else if model.authorizationStatus == .denied {
                Button("Открыть настройки") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Доступ к медиатеке ограничен настройками устройства.")
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}

private struct LimitedAccessButton: UIViewRepresentable {
    var onChange: () -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle("Изменить доступные фото", for: .normal)
        button.addTarget(context.coordinator, action: #selector(Coordinator.showPicker(_:)), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) { context.coordinator.onChange = onChange }
    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    final class Coordinator: NSObject {
        var onChange: () -> Void

        init(onChange: @escaping () -> Void) { self.onChange = onChange }

        @objc func showPicker(_ sender: UIButton) {
            guard var controller = sender.window?.rootViewController else { return }
            while let presented = controller.presentedViewController { controller = presented }
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller) { [weak self] _ in
                Task { @MainActor in self?.onChange() }
            }
        }
    }
}

private func photoLabel(_ item: PhotoAssetItem) -> String {
    item.asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Фото без даты"
}

private func reviewLabel(_ review: PhotoReview) -> String {
    var status = [review.reviewed ? "Просмотрено" : "Не просмотрено"]
    if review.keep { status.append("Оставить") }
    if review.rating > 0 { status.append("Оценка: \(review.rating) из 5") }
    return status.joined(separator: ", ")
}

private struct PhotoTile: View {
    let item: PhotoAssetItem

    var body: some View {
        AssetImageView(asset: item.asset, thumbnail: true)
            .aspectRatio(1, contentMode: .fit)
            .background(.secondary.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if item.review.keep { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    if item.review.rating > 0 { Text("\(item.review.rating) ★").foregroundStyle(.yellow) }
                    if !item.review.reviewed { Image(systemName: "circle.fill").foregroundStyle(.cyan) }
                }
                .font(.caption.bold())
                .padding(5)
                .background(.black.opacity(0.65), in: Capsule())
                .padding(4)
                .opacity(item.review.keep || item.review.rating > 0 || !item.review.reviewed ? 1 : 0)
            }
            .accessibilityHidden(true)
    }
}

private struct CleanupSession: Identifiable {
    let id = UUID()
    let albumID: String?
    let title: String
    let candidates: [CleanupRule: [PhotoAssetItem]]

    @MainActor init(model: PhotoLibraryModel) {
        albumID = model.albumID
        title = model.albumTitle
        candidates = Dictionary(uniqueKeysWithValues: CleanupRule.allCases.map { ($0, model.cleanupCandidates(for: $0)) })
    }
}

private struct CleanupView: View {
    let session: CleanupSession
    let delete: (CleanupPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rule = CleanupRule.reviewed
    @State private var confirm = false

    var body: some View {
        let items = session.candidates[rule, default: []]
        NavigationStack {
            List {
                Section("Область: \(session.title)") {
                    Picker("Правило", selection: $rule) {
                        ForEach(CleanupRule.allCases) { Text($0.title).tag($0) }
                    }
                    Text("Учитываются все фото в указанной области, а не только фото под фильтром. «Оставить» защищает снимок.")
                        .font(.footnote)
                }
                Section("Кандидаты: \(items.count)") {
                    if items.isEmpty { Text("Нет снимков по этому правилу") }
                    ForEach(items) { item in
                        HStack {
                            PhotoTile(item: item).frame(width: 56, height: 56)
                            Text(photoLabel(item))
                        }
                    }
                }
            }
            .navigationTitle("Проверка очистки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Удалить из Фото (\(items.count))", role: .destructive) { confirm = true }
                    .buttonStyle(.bordered)
                    .disabled(items.isEmpty)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            .alert("Удалить \(items.count) фото?", isPresented: $confirm) {
                Button("Удалить", role: .destructive) {
                    delete(CleanupPlan(albumID: session.albumID, rule: rule, revisions: items.map(\.revision)))
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Фото исчезнут из медиатеки, а не только из альбома. iOS запросит отдельное подтверждение.")
            }
        }
    }
}

private struct ReviewRoute: Hashable {
    let id: String
    let ids: [String]
}

private struct PhotoDetailView: View {
    let route: ReviewRoute
    @ObservedObject var model: PhotoLibraryModel
    @State private var currentID: String
    @State private var readyRevision: PhotoRevision?
    @State private var comparisonID: String?

    init(route: ReviewRoute, model: PhotoLibraryModel) {
        self.route = route
        self.model = model
        _currentID = State(initialValue: route.id)
    }

    var body: some View {
        let ids = route.ids.filter { model.item(id: $0) != nil }
        let index = ids.firstIndex(of: currentID)
        let previous = index.flatMap { $0 > 0 ? ids[$0 - 1] : nil }
        let next = index.flatMap { $0 + 1 < ids.count ? ids[$0 + 1] : nil }
        return VStack(spacing: 10) {
            if let item = model.item(id: currentID), let index {
                AssetImageView(asset: item.asset) {
                    guard currentID == item.id, model.item(id: item.id)?.revision == item.revision else { return }
                    readyRevision = item.revision
                    model.updateReview(item.id) { $0.reviewed = true }
                }
                .id(item.revision)
                .background(.black.opacity(0.12))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 30).onEnded { gesture in
                    let x = gesture.translation.width
                    guard abs(x) > 45, abs(x) > abs(gesture.translation.height) else { return }
                    if let target = x < 0 ? next : previous { move(to: target) }
                })

                HStack {
                    Button("Назад", systemImage: "chevron.left") { if let previous { move(to: previous) } }
                        .disabled(previous == nil)
                    Spacer()
                    Text("\(index + 1) / \(ids.count)").monospacedDigit()
                    Spacer()
                    Button("Вперёд", systemImage: "chevron.right") { if let next { move(to: next) } }
                        .disabled(next == nil)
                }
                .labelStyle(.iconOnly)
                .padding(.horizontal)

                Text(photoLabel(item)).font(.footnote)
                VStack(spacing: 8) {
                    Button(item.review.keep ? "Снять «Оставить»" : "Оставить", systemImage: item.review.keep ? "checkmark.circle.fill" : "checkmark.circle") {
                        model.updateReview(item.id) { $0.keep.toggle() }
                    }
                    StarRatingView(rating: item.review.rating) { rating in
                        model.updateReview(item.id) { $0.rating = rating }
                    }
                    HStack {
                        Button("Оставить и дальше") {
                            model.updateReview(item.id) { $0.keep = true }
                            if let next { move(to: next) }
                        }
                        Button("1 ★ и дальше") {
                            model.updateReview(item.id) { $0.rating = 1 }
                            if let next { move(to: next) }
                        }
                        .disabled(item.review.keep)
                    }
                    .buttonStyle(.bordered)
                }
                .disabled(readyRevision != item.revision || model.isWorking || !model.reviewsAvailable)
                .padding(.bottom, 8)
            } else {
                Text("Снимок больше недоступен")
            }
        }
        .navigationTitle("Просмотр")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Сравнить", systemImage: "rectangle.split.2x1") { comparisonID = next ?? previous }
                .disabled(next == nil && previous == nil)
        }
        .sheet(isPresented: Binding(get: { comparisonID != nil }, set: { if !$0 { comparisonID = nil } })) {
            ComparisonView(first: model.item(id: currentID), second: comparisonID.flatMap(model.item(id:)))
        }
    }

    private func move(to target: String) {
        readyRevision = nil
        currentID = target
    }
}

private struct ComparisonView: View {
    let first: PhotoAssetItem?
    let second: PhotoAssetItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let layout = proxy.size.width > proxy.size.height ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
                layout {
                    panel(first, title: "Текущий")
                    panel(second, title: "Соседний")
                }
                .padding(8)
            }
            .navigationTitle("Сравнение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
        }
    }

    private func panel(_ item: PhotoAssetItem?, title: String) -> some View {
        VStack {
            Text(title).font(.headline)
            if let item {
                AssetImageView(asset: item.asset).id(item.id)
                Text(photoLabel(item)).font(.footnote)
            } else {
                Text("Снимок недоступен")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
