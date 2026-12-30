import Photos
import PhotosUI
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var model = PhotoLibraryModel()
    @State private var reviewRoute: ReviewRoute?
    @State private var cleanup: CleanupSession?
    @State private var pendingDeletion: CleanupPlan?
    @State private var thumbnailSizeIndex = 1

    var body: some View {
        NavigationStack {
            Group {
                if model.hasAccess {
                    libraryView
                } else {
                    accessView
                }
            }
            .navigationTitle("PhotoSelect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.hasAccess {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu("Действия", systemImage: "ellipsis.circle") {
                            Button("Проверить перед удалением", systemImage: "trash") {
                                cleanup = CleanupSession(model: model)
                            }
                            .disabled(!model.reviewsAvailable)
                            Button("Обновить", systemImage: "arrow.clockwise", action: model.refresh)
                        }
                        .labelStyle(.iconOnly)
                        .disabled(model.isWorking)
                    }
                }
            }
            .sheet(item: $cleanup, onDismiss: {
                guard let plan = pendingDeletion else { return }
                pendingDeletion = nil
                Task { await model.delete(plan) }
            }) { session in
                CleanupView(session: session) { id in
                    guard model.hasAccess, model.albumID == session.albumID else { return false }
                    return model.updateReview(id) { $0.markedForDeletion = false }
                } delete: { plan in
                    pendingDeletion = plan
                    cleanup = nil
                }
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
        .fullScreenCover(item: $reviewRoute) { route in
            NavigationStack {
                PhotoDetailView(route: route, model: model)
            }
        }
        .task { model.refresh() }
        .onChange(of: scenePhase) { if $0 == .active { model.refresh() } }
        .onChange(of: model.albumID) { _ in reviewRoute = nil }
        .onChange(of: model.authorizationStatus) { _ in
            if !model.hasAccess { reviewRoute = nil }
        }
    }

    private var libraryView: some View {
        let visible = model.filteredItems
        let markedCount = model.items.count { $0.review.markedForDeletion }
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

            Text("Фото: \(visible.count) из \(model.items.count) · К удалению: \(markedCount)")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if model.isWorking { ProgressView("Обработка…") }

            if visible.isEmpty {
                Spacer()
                Text(model.items.isEmpty ? "Здесь пока нет фото" : "Нет фото по этому фильтру")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                photoGrid(visible)
            }
        }
    }

    private func photoGrid(_ items: [PhotoAssetItem]) -> some View {
        GeometryReader { proxy in
            let standard = max(3, Int((proxy.size.width - 8) / 112))
            let counts = [standard * 2, standard, (standard * 2 + 1) / 3, standard / 2]
            let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: counts[thumbnailSizeIndex])
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(items) { item in
                        Button {
                            reviewRoute = ReviewRoute(id: item.id, ids: items.map(\.id))
                        } label: {
                            PhotoTile(item: item)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(photoLabel(item))
                        .accessibilityValue(reviewLabel(item.review))
                    }
                }
                .padding(8)
                .background {
                    GridPinchCapture { scale in
                        let step = scale > 1 ? 1 : -1
                        thumbnailSizeIndex = min(max(thumbnailSizeIndex + step, 0), counts.count - 1)
                    }
                }
            }
        }
    }

    private var accessView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(model.authorizationStatus == .notDetermined ? "Разберите медиатеку" : "Нет доступа к Фото")
                .font(.title2.weight(.semibold))
            if model.authorizationStatus == .notDetermined {
                Text("Разрешите доступ к Фото, чтобы листать снимки и помечать ненужные.")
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

private struct GridPinchCapture: UIViewRepresentable {
    let onPinch: (CGFloat) -> Void

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.onPinch = onPinch
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.onPinch = onPinch
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.pinch.view?.removeGestureRecognizer(view.pinch)
    }

    final class AnchorView: UIView, UIGestureRecognizerDelegate {
        var onPinch: ((CGFloat) -> Void)?
        private var handled = false

        lazy var pinch: UIPinchGestureRecognizer = {
            let recognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            recognizer.delegate = self
            return recognizer
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A single recognizer must see touches that start on different tiles.
            var ancestor = window == nil ? nil : superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard pinch.view !== ancestor else { return }
            pinch.view?.removeGestureRecognizer(pinch)
            ancestor?.addGestureRecognizer(pinch)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // SwiftUI can use its own gesture recognizers in addition to the scroll view's pan.
            true
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .began { handled = false }
            guard !handled, recognizer.state == .began || recognizer.state == .changed || recognizer.state == .ended,
                  recognizer.scale >= 1.15 || recognizer.scale <= 0.85 else { return }
            handled = true
            onPinch?(recognizer.scale)
        }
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
    if review.markedForDeletion { status.append("К удалению") }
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
                if item.review.markedForDeletion || !item.review.reviewed {
                    Image(systemName: item.review.markedForDeletion ? "trash.fill" : "circle.fill")
                        .foregroundStyle(item.review.markedForDeletion ? .white : .cyan)
                        .font(.caption.bold())
                        .padding(5)
                        .background(item.review.markedForDeletion ? Color.red : .black.opacity(0.65), in: Capsule())
                        .padding(4)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct CleanupSession: Identifiable {
    let id = UUID()
    let albumID: String?
    let title: String
    let candidates: [PhotoAssetItem]

    @MainActor init(model: PhotoLibraryModel) {
        albumID = model.albumID
        title = model.albumTitle
        candidates = model.cleanupCandidates
    }
}

private struct CleanupView: View {
    let session: CleanupSession
    let unmark: (String) -> Bool
    let delete: (CleanupPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var previewPath: [String] = []
    @State private var excludedIDs: Set<String> = []
    @State private var confirm = false
    @State private var showUnmarkError = false

    var body: some View {
        let items = session.candidates.filter { !excludedIDs.contains($0.id) }
        NavigationStack(path: $previewPath) {
            List {
                Section("Область: \(session.title)") {
                    Text("Здесь только фото с отметкой «К удалению», которые можно удалить. Фильтр сетки не влияет на список.")
                        .font(.footnote)
                }
                Section("Кандидаты: \(items.count)") {
                    if items.isEmpty { Text("Нет фото для удаления") }
                    ForEach(items) { item in
                        HStack(spacing: 0) {
                            Button {
                                previewPath = [item.id]
                            } label: {
                                HStack {
                                    PhotoTile(item: item).frame(width: 56, height: 56)
                                    Text(photoLabel(item))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Открыть фото: \(photoLabel(item))")

                            Button {
                                if unmark(item.id) {
                                    withAnimation { _ = excludedIDs.insert(item.id) }
                                } else {
                                    showUnmarkError = true
                                }
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Не удалять: \(photoLabel(item))")
                        }
                    }
                }
            }
            .navigationTitle("Проверка очистки")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                Group {
                    if let item = items.first(where: { $0.id == id }) {
                        AssetImageView(asset: item.asset)
                            .background(.black.opacity(0.12))
                    } else {
                        Text("Снимок больше недоступен")
                    }
                }
                .navigationTitle("Фото")
                .navigationBarTitleDisplayMode(.inline)
            }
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
                    delete(CleanupPlan(albumID: session.albumID, revisions: items.map(\.revision)))
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Фото исчезнут из медиатеки, а не только из альбома. iOS запросит отдельное подтверждение.")
            }
            .alert("Не удалось снять отметку", isPresented: $showUnmarkError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Закройте список и откройте его заново.")
            }
        }
    }
}

private struct ReviewRoute: Identifiable {
    let id: String
    let ids: [String]
}

private struct PhotoDetailView: View {
    let route: ReviewRoute
    @ObservedObject var model: PhotoLibraryModel
    @Environment(\.dismiss) private var dismiss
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
                    let y = gesture.translation.height
                    if abs(x) > 45, abs(x) > abs(y) {
                        if let target = x < 0 ? next : previous { move(to: target) }
                    } else if y > 70, y > abs(x) * 1.5 {
                        dismiss()
                    }
                })

                VStack(spacing: 4) {
                    Text("\(index + 1) / \(ids.count)").monospacedDigit()
                        .accessibilityLabel("Фото \(index + 1) из \(ids.count)")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: if let next { move(to: next) }
                            case .decrement: if let previous { move(to: previous) }
                            @unknown default: break
                            }
                        }
                    Text(photoLabel(item)).font(.footnote)
                    if item.review.markedForDeletion {
                        Label("Помечено к удалению", systemImage: "trash.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                HStack {
                    Button("Назад") {
                        if let previous { move(to: previous) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(previous == nil)

                    if item.review.markedForDeletion {
                        Button("Снять отметку", systemImage: "arrow.uturn.backward") {
                            model.updateReview(item.id) { $0.markedForDeletion = false }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isWorking || !model.reviewsAvailable)
                    } else {
                        Button("К удалению", systemImage: "trash") {
                            model.updateReview(item.id) { $0.markedForDeletion = true }
                            if let next { move(to: next) }
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .disabled(readyRevision != item.revision || model.isWorking || !model.reviewsAvailable || !item.asset.canPerform(.delete))
                        .accessibilityHint("Помечает фото и листает дальше. Удаление подтверждается отдельно.")
                    }
                    Button("Дальше") {
                        if let next { move(to: next) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(next == nil)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            } else {
                Text("Снимок больше недоступен")
            }
        }
        .navigationTitle("Просмотр")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Закрыть") { dismiss() }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сравнить", systemImage: "rectangle.split.2x1") { comparisonID = next ?? previous }
                    .labelStyle(.iconOnly)
                    .disabled(next == nil && previous == nil)
            }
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
