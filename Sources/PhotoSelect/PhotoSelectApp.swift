import AppKit
import ImageIO
import OSLog
import PhotoSelection
import SwiftUI

@main
struct PhotoSelectApp: App {
    @NSApplicationDelegateAdaptor(PhotoSelectDelegate.self) private var delegate

    var body: some Scene {
        Window("Фотоотбор", id: "main") {
            ContentView()
                .frame(minWidth: 760, minHeight: 500)
        }
        .defaultSize(width: 1050, height: 700)
    }
}

private final class PhotoSelectDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "PhotoSelect", withExtension: "icns"),
              let icon = NSImage(contentsOf: url) else {
            Logger(subsystem: "local.photoselect.app", category: "Launch").error("Could not load the application icon.")
            return
        }
        NSApplication.shared.applicationIconImage = icon
    }
}

private struct ContentView: View {
    private enum CleanupMode: CaseIterable {
        case unmarked, rating

        var title: LocalizedStringKey {
            switch self {
            case .unmarked: "Без отметки «Оставить»"
            case .rating: "По оценке"
            }
        }
    }
    private struct ScanActivity {
        let title: String
        let cancel: () -> Void
    }

    @State private var folder: URL?
    @State private var photos: [Photo] = []
    @State private var selection: URL?
    @State private var previewDetails: (id: URL, metadata: PhotoPreviewMetadata?)?
    @State private var previewRevision = 0
    @State private var isFullScreen = false
    @State private var fullScreenRequest: UUID?
    @State private var mode: CleanupMode = .unmarked
    @State private var threshold = 2
    @State private var reviewSheet: ReviewSheet?
    @State private var notice: Notice?
    @State private var loading = false
    @State private var cleaning = false
    @State private var rotating = false
    @State private var scanActivity: ScanActivity?

    private var selectedIndex: Int? { photos.firstIndex { $0.id == selection } }
    private var activeRule: CleanupRule { mode == .unmarked ? .unmarked : .ratedAtMost(threshold) }
    private var candidates: [Photo] { activeRule.candidates(in: photos) }
    private var keptCount: Int { photos.filter(\.keep).count }
    private var busy: Bool { loading || cleaning || rotating || scanActivity != nil }
    private var fullScreenIndex: Int? { isFullScreen && !loading && scanActivity == nil ? selectedIndex : nil }

    var body: some View {
        Group {
            if let index = fullScreenIndex {
                fullScreenPreview(at: index)
            } else {
                workspace
            }
        }
        .background(WindowFullScreen(isFullScreen: $isFullScreen, request: fullScreenRequest))
        .background(WindowKeyMonitor { key, isRepeat in
            switch key {
            case NSLeftArrowFunctionKey, NSRightArrowFunctionKey:
                guard fullScreenIndex != nil, reviewSheet == nil, notice == nil else { return false }
                if !busy { step(key == NSLeftArrowFunctionKey ? -1 : 1) }
                return true
            case 0x1B: // Escape
                guard isFullScreen, reviewSheet == nil, notice == nil else { return false }
                if !isRepeat { toggleFullScreen() }
                return true
            case NSBackspaceCharacter, NSDeleteCharacter, NSDeleteFunctionKey:
                return !isRepeat && reviewSinglePhoto()
            default:
                return false
            }
        })
        .sheet(item: $reviewSheet) { sheet in
            switch sheet {
            case .cleanup(let plan):
                CleanupSheet(plan: plan, onConfirm: { confirm(plan) }, onCancel: { reviewSheet = nil })
            case .matches(let kind, let result):
                MatchReview(kind: kind, result: result, onConfirm: confirm, onCleanGroup: clean,
                            onClose: { reviewSheet = nil })
            case .integrity(let result):
                IntegrityReview(result: result, onConfirm: confirm, onClose: { reviewSheet = nil })
            case .info(let photo):
                PhotoInfo(photo: photo, onClose: { reviewSheet = nil })
            }
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    private var workspace: some View {
        HSplitView {
            sidebar.frame(minWidth: 230, idealWidth: 270, maxWidth: 360)
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder?.lastPathComponent ?? "Фотоотбор")
                            .font(.title2.bold())
                            .lineLimit(1)
                        Text("Фото: \(photos.count)  ·  Оставить: \(keptCount)")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu("Найти…") {
                        Button("Точные дубликаты") { scan(.duplicates) }
                            .disabled(photos.count < 2)
                        Button("Похожие снимки") { scan(.similar) }
                            .disabled(photos.count < 2)
                        Button("Повреждённые снимки", action: scanIntegrity)
                    }
                    .disabled(busy || photos.isEmpty)
                    Button("Открыть папку…", action: openFolder)
                        .keyboardShortcut("o", modifiers: .command)
                        .disabled(busy)
                }
                .padding()
                Divider()
                preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                controls.padding()
            }
        }
    }

    private func fullScreenPreview(at index: Int) -> some View {
        let photo = photos[index]
        let camera = previewDetails?.id == photo.id
            ? (previewDetails?.metadata?.cameraModel ?? "не указана")
            : "—"
        return VStack(spacing: 0) {
            Group {
                if rotating {
                    ProgressView("Сохраняем поворот снимка…")
                } else if cleaning {
                    ProgressView("Переносим фото в Корзину…")
                } else {
                    PhotoPreview(
                        photo: photo, maxPixels: 5120, showsName: false, allowsZoom: true, showsZoomControls: false,
                        onDetails: { previewDetails = (photo.id, $0) }
                    )
                    .id(photo.id)
                    .id(previewRevision)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Group {
                    navigationButton(-1)
                    navigationButton(1)
                }
                .disabled(busy)
                Text("\(index + 1) / \(photos.count)").monospacedDigit().fixedSize()
                Text(photo.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo.name)
                Text("Камера: \(camera)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Камера: \(camera)")
                Spacer()
                PhotoRotationButtons(onRotate: rotateSelectedPhoto)
                    .disabled(busy)
                deleteButton
                    .disabled(busy)
                Button(action: toggleFullScreen) {
                    Label("Выйти из полноэкранного режима", systemImage: "arrow.down.right.and.arrow.up.left")
                        .labelStyle(.iconOnly)
                }
                .help("Выйти из полноэкранного режима (Esc)")
            }
            .padding(8)
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
    }

    private func toggleFullScreen() {
        fullScreenRequest = UUID()
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(photos) { photo in
                    HStack {
                        Image(systemName: photo.keep ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(photo.keep ? Color.accentColor : .secondary)
                            .accessibilityLabel(photo.keep ? "Оставить" : "Не отмечено")
                        Text(photo.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if let rating = photo.rating {
                            Text("\(rating) ★").foregroundStyle(.secondary)
                                .accessibilityLabel("Оценка: \(rating) из 5")
                        }
                    }
                    .tag(photo.id)
                    .id(photo.id)
                }
            }
            .listStyle(.sidebar)
            .disabled(busy)
            .onChange(of: selection) { id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let scanActivity {
            VStack(spacing: 12) {
                ProgressView(scanActivity.title)
                Button("Отменить поиск", action: scanActivity.cancel)
            }
        } else if rotating {
            ProgressView("Сохраняем поворот снимка…")
        } else if busy {
            ProgressView(loading ? "Открываем папку…" : "Переносим фото в Корзину…")
        } else if let index = selectedIndex {
            let photo = photos[index]
            PhotoPreview(
                photo: photo, maxPixels: 3200, showsName: false, allowsZoom: true,
                onRotate: rotateSelectedPhoto,
                onInfo: { reviewSheet = .info(photo) },
                onFullScreen: toggleFullScreen,
                onDetails: { previewDetails = (photo.id, $0) }
            )
            .id(photo.id)
            .id(previewRevision)
        } else if photos.isEmpty {
            Text(folder == nil ? "Откройте папку с фотографиями" : "В папке нет фотографий")
                .foregroundStyle(.secondary)
        } else {
            Text("Выберите фото в списке").foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                navigationButton(-1)
                navigationButton(1)
                if let index = selectedIndex {
                    Text("\(index + 1) / \(photos.count)").monospacedDigit().fixedSize()
                    photoDetails(photos[index])
                }
                Spacer()
                deleteButton
                Button {
                    if let index = selectedIndex { photos[index].keep.toggle() }
                } label: {
                    let kept = selectedIndex.map { photos[$0].keep } ?? false
                    Label(kept ? "Отмечено: оставить" : "Оставить", systemImage: kept ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .help("Отметить или снять отметку (пробел)")
                .keyboardShortcut(.space, modifiers: [])
                .disabled(selectedIndex == nil)
                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { rating in
                        Button { rate(rating) } label: {
                            Image(systemName: (selectedIndex.flatMap { photos[$0].rating } ?? 0) >= rating ? "star.fill" : "star")
                        }
                        .buttonStyle(.borderless)
                        .keyboardShortcut(KeyEquivalent(Character(String(rating))), modifiers: [])
                        .help("Оценка: \(rating) из 5")
                        .accessibilityLabel("Оценка: \(rating) из 5")
                    }
                    Button { rate(nil) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .keyboardShortcut("0", modifiers: [])
                        .help("Снять оценку (0)")
                        .accessibilityLabel("Снять оценку")
                }
                .disabled(selectedIndex == nil)
            }
            Divider()
            HStack {
                Text("Отбор").fixedSize()
                    .accessibilityHidden(true)
                Menu {
                    Picker("Отбор", selection: $mode) {
                        ForEach(CleanupMode.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(mode.title)
                        .fixedSize()
                }
                .fixedSize()
                .accessibilityLabel("Отбор")
                .accessibilityValue(Text(mode.title))
                if mode == .rating {
                    Picker("Не выше", selection: $threshold) {
                        ForEach(1...4, id: \.self) { Text("\($0) ★").tag($0) }
                    }
                    .fixedSize()
                }
                Spacer()
                Button("Проверить перед удалением (\(candidates.count))", action: review)
                    .disabled(candidates.isEmpty || (activeRule == .unmarked && keptCount == 0))
                    .help(activeRule == .unmarked && keptCount == 0
                          ? "Сначала отметьте хотя бы одно фото, которое хотите оставить."
                          : "Показать список фото перед переносом в Корзину.")
            }
        }
        .disabled(busy)
    }

    private func navigationButton(_ offset: Int) -> some View {
        let previous = offset < 0
        return Button { step(offset) } label: {
            Label(previous ? "Предыдущее фото" : "Следующее фото",
                  systemImage: previous ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly)
        }
        .help(previous ? "Предыдущее фото (←)" : "Следующее фото (→)")
        .keyboardShortcut(previous ? .leftArrow : .rightArrow, modifiers: [])
        .disabled(photos.isEmpty || selectedIndex == (previous ? 0 : photos.count - 1))
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            _ = reviewSinglePhoto()
        } label: {
            Label("Удалить", systemImage: "trash")
                .labelStyle(.titleAndIcon)
        }
        .help("Переместить текущий снимок в Корзину (Delete / Backspace)")
        .accessibilityLabel("Переместить текущий снимок в Корзину")
        .disabled(selectedIndex == nil)
    }

    private func photoDetails(_ photo: Photo) -> some View {
        HStack(spacing: 6) {
            Text(photo.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(photo.name)
                .layoutPriority(-1)
            if let bytes = photo.byteCount {
                let megabytes = Double(bytes) / 1_000_000
                let amount = max(megabytes, bytes > 0 ? 0.01 : 0)
                    .formatted(.number.precision(.fractionLength(0...2)))
                Text(bytes > 0 && megabytes < 0.01 ? "< \(amount) МБ" : "\(amount) МБ")
                    .fixedSize()
            }
            if previewDetails?.id == photo.id, let resolution = previewDetails?.metadata?.resolution {
                Text(resolution).fixedSize()
            }
        }
        .font(.body)
        .foregroundStyle(.secondary)
    }

    private func step(_ offset: Int) {
        guard !photos.isEmpty else { return }
        let index = selectedIndex.map { min(max($0 + offset, 0), photos.count - 1) } ?? 0
        selection = photos[index].id
    }

    private func rate(_ rating: Int?) {
        if let index = selectedIndex { photos[index].rating = rating }
    }

    private func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Открыть"
        panel.directoryURL = folder
        if photos.contains(where: { $0.keep || $0.rating != nil }) {
            panel.message = "При открытии другой папки текущие отметки и оценки не сохранятся."
        }
        guard panel.runModal() == .OK, let url = panel.url, url != folder else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { try PhotoFolder.load(url) }.value
                photos = loaded
                folder = url
                previewDetails = nil
                selection = loaded.first?.id
            } catch {
                notice = Notice(title: "Не удалось открыть папку", message: error.localizedDescription)
            }
        }
    }

    private func review() {
        let batch = candidates
        guard !batch.isEmpty, activeRule != .unmarked || keptCount > 0 else { return }
        reviewSheet = .cleanup(CleanupPlan(photos: batch, rule: activeRule))
    }

    private func reviewSinglePhoto() -> Bool {
        guard !busy, reviewSheet == nil, notice == nil, let index = selectedIndex else { return false }
        reviewSheet = .cleanup(CleanupPlan(singlePhoto: photos[index]))
        return true
    }

    private func rotateSelectedPhoto(_ direction: PhotoRotation) {
        guard !busy, let index = selectedIndex else { return }
        let photo = photos[index]
        rotating = true
        Task {
            defer { rotating = false }
            do {
                photos[index] = try await Task.detached(priority: .userInitiated) {
                    try photo.rotate(direction)
                }.value
                previewDetails = nil
                previewRevision += 1
            } catch {
                notice = Notice(title: "Не удалось повернуть снимок", message: error.localizedDescription)
            }
        }
    }

    private func scan(_ kind: MatchKind) {
        let snapshot = photos
        runScan("Ищем совпадения…") {
            try PhotoMatches.scan(snapshot, for: kind)
        } review: { .matches(kind, $0) }
    }

    private func scanIntegrity() {
        let snapshot = photos
        runScan("Проверяем целостность снимков…") {
            try PhotoIntegrity.scan(snapshot)
        } review: { .integrity($0) }
    }

    private func runScan<Result: Sendable>(
        _ title: String,
        work: @escaping @Sendable () throws -> Result,
        review: @escaping (Result) -> ReviewSheet
    ) {
        let task = Task.detached(priority: .userInitiated, operation: work)
        scanActivity = ScanActivity(title: title, cancel: { task.cancel() })
        Task {
            defer { scanActivity = nil }
            do {
                let result = try await task.value
                if !task.isCancelled { reviewSheet = review(result) }
            } catch is CancellationError {
                return
            } catch {
                notice = Notice(title: "Не удалось завершить поиск", message: error.localizedDescription)
            }
        }
    }

    private func confirm(_ plan: CleanupPlan) {
        reviewSheet = nil
        Task {
            let result = await clean(plan)
            if !result.failures.isEmpty {
                notice = Notice(title: "Не все фото удалось переместить", message: result.failureMessage)
            } else if !plan.isSinglePhoto {
                notice = Notice(title: "Фото в Корзине", message: "Перемещено: \(result.moved.count).")
            }
        }
    }

    private func clean(_ plan: CleanupPlan) async -> CleanupResult {
        cleaning = true
        defer { cleaning = false }
        let result = await Task.detached(priority: .userInitiated) {
            var moved = Set<URL>()
            var failures: [String] = []
            for batch in plan.batches {
                let result = batch.moveToTrash()
                moved.formUnion(result.moved)
                failures.append(contentsOf: result.failures)
            }
            return CleanupResult(moved: moved, failures: failures)
        }.value
        let previousIndex = selectedIndex ?? 0
        photos.removeAll { result.moved.contains($0.id) }
        if selectedIndex == nil {
            selection = photos.isEmpty ? nil : photos[min(previousIndex, photos.count - 1)].id
        }
        return result
    }
}

private enum ReviewSheet: Identifiable {
    case cleanup(CleanupPlan)
    case matches(MatchKind, MatchResult)
    case integrity(IntegrityResult)
    case info(Photo)

    var id: String {
        switch self {
        case .cleanup: return "cleanup"
        case .matches(let kind, _): return kind.rawValue
        case .integrity: return "integrity"
        case .info: return "info"
        }
    }
}

struct CleanupPlan: Sendable {
    let batches: [TrashBatch]
    let explanation: String
    private(set) var isSinglePhoto = false
    var photos: [Photo] { batches.flatMap(\.photos) }

    init(photos: [Photo], rule: CleanupRule) {
        batches = [TrashBatch(photos: photos)]
        switch rule {
        case .unmarked:
            explanation = "В список вошли все фото без отметки «Оставить», в том числе те, которые вы могли ещё не просмотреть."
        case .ratedAtMost(let threshold):
            explanation = "В список вошли фото с оценкой не выше \(threshold) ★. Фото без оценок и фото с отметкой «Оставить» не затрагиваются."
        }
    }

    init(singlePhoto photo: Photo) {
        batches = [TrashBatch(photos: [photo])]
        isSinglePhoto = true
        explanation = photo.keep
            ? "Снимок отмечен «Оставить». При подтверждении в Корзину попадёт только этот снимок."
            : "В Корзину попадёт только текущий снимок."
    }

    init(matchBatches: [TrashBatch]) {
        batches = matchBatches
        let retained = matchBatches.reduce(0) { $0 + $1.retained.count }
        explanation = "В список вошли только снимки из добавленных групп. В этих группах останется фото: \(retained)."
    }

    init(similarGroup batch: TrashBatch) {
        batches = [batch]
        explanation = "В список вошли неотмеченные снимки текущей группы. В группе останется фото: \(batch.retained.count)."
    }

    init(suspectPhotos: [Photo]) {
        batches = [TrashBatch(photos: suspectPhotos)]
        explanation = "В списке только подозрительные снимки, которые вы вручную отметили для переноса в Корзину."
    }
}

struct CleanupResult: Sendable {
    let moved: Set<URL>
    let failures: [String]

    var failureMessage: String {
        let details = failures.prefix(5).joined(separator: "\n")
        return "В Корзине: \(moved.count). Не перемещено: \(failures.count).\n\n\(details)"
    }
}

struct CleanupSheet: View {
    let plan: CleanupPlan
    var cancelTitle = "Отмена"
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Переместить фото в Корзину?").font(.title2.bold())
            Text(plan.explanation)
            Text("Файлов: \(plan.photos.count)").fontWeight(.semibold)
            List(plan.photos) { photo in
                HStack {
                    Text(photo.name)
                    Spacer()
                    if let rating = photo.rating { Text("\(rating) ★").foregroundStyle(.secondary) }
                }
            }
            .frame(minHeight: 220)
            HStack {
                Spacer()
                Button(cancelTitle, action: onCancel).keyboardShortcut(.cancelAction)
                if plan.isSinglePhoto {
                    Button("В Корзину", role: .destructive, action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("В Корзину", role: .destructive, action: onConfirm)
                }
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

private struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct PhotoPreview: View {
    let photo: Photo
    var maxPixels = 2400
    var showsName = true
    var allowsZoom = false
    var showsZoomControls = true
    var onRotate: ((PhotoRotation) -> Void)? = nil
    var onInfo: (() -> Void)? = nil
    var onFullScreen: (() -> Void)? = nil
    var onDetails: ((PhotoPreviewMetadata?) -> Void)? = nil
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let image {
                    if allowsZoom {
                        ZoomablePhoto(image: image, name: photo.name, showsControls: showsZoomControls,
                                      onRotate: onRotate, onInfo: onInfo, onFullScreen: onFullScreen)
                    } else {
                        Image(decorative: image, scale: 1, orientation: .up)
                            .resizable()
                            .scaledToFit()
                            .accessibilityLabel(photo.name)
                    }
                } else if failed {
                    VStack(spacing: 8) {
                        Text("Не удалось показать фото").foregroundStyle(.secondary)
                            .frame(maxHeight: .infinity)
                        if let onInfo { PhotoInfoButton(action: onInfo) }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsName { Text(photo.name).lineLimit(1).truncationMode(.middle) }
        }
        .padding(showsName ? 16 : 0)
        .task {
            let url = photo.url
            let maxPixels = maxPixels
            let readsDetails = onDetails != nil
            let result = await Task.detached(priority: .userInitiated) { () -> (image: CGImage?, metadata: PhotoPreviewMetadata?) in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, nil) }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                let metadata = readsDetails ? PhotoPreviewMetadata(source: source) : nil
                return (CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), metadata)
            }.value
            guard !Task.isCancelled else { return }
            image = result.image
            failed = result.image == nil
            onDetails?(result.metadata)
        }
    }
}

struct PhotoPreviewMetadata: Sendable {
    let resolution: String?
    let cameraModel: String?

    init?(source: CGImageSource) {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        resolution = Self.resolution(in: properties)
        let primaryIndex = CGImageSourceGetPrimaryImageIndex(source)
        let primary = primaryIndex == 0 ? properties
            : CGImageSourceCopyPropertiesAtIndex(source, primaryIndex, nil) as? [String: Any]
        cameraModel = primary.flatMap(PhotoMetadata.cameraModel(in:))
    }

    private static func resolution(in properties: [String: Any]) -> String? {
        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation as String] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:))
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            return "\(height) × \(width)"
        default:
            return "\(width) × \(height)"
        }
    }
}
