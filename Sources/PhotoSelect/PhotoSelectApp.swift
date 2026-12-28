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
    private enum CleanupMode: Hashable { case unmarked, rating }
    private struct ScanActivity {
        let title: String
        let cancel: () -> Void
    }

    @State private var folder: URL?
    @State private var photos: [Photo] = []
    @State private var selection: URL?
    @State private var mode: CleanupMode = .unmarked
    @State private var threshold = 2
    @State private var reviewSheet: ReviewSheet?
    @State private var notice: Notice?
    @State private var loading = false
    @State private var cleaning = false
    @State private var scanActivity: ScanActivity?

    private var selectedIndex: Int? { photos.firstIndex { $0.id == selection } }
    private var activeRule: CleanupRule { mode == .unmarked ? .unmarked : .ratedAtMost(threshold) }
    private var candidates: [Photo] { activeRule.candidates(in: photos) }
    private var keptCount: Int { photos.filter(\.keep).count }
    private var busy: Bool { loading || cleaning || scanActivity != nil }

    var body: some View {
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
        .sheet(item: $reviewSheet) { sheet in
            switch sheet {
            case .cleanup(let plan):
                CleanupSheet(plan: plan, onConfirm: { confirm(plan) }, onCancel: { reviewSheet = nil })
            case .matches(let kind, let result):
                MatchReview(kind: kind, result: result, onConfirm: confirm, onClose: { reviewSheet = nil })
            case .integrity(let result):
                IntegrityReview(result: result, onConfirm: confirm, onClose: { reviewSheet = nil })
            }
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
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
        } else if busy {
            ProgressView(loading ? "Открываем папку…" : "Переносим фото в Корзину…")
        } else if let index = selectedIndex {
            PhotoPreview(photo: photos[index]).id(photos[index].id)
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
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .help("Предыдущее фото (←)")
                    .accessibilityLabel("Предыдущее фото")
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(photos.isEmpty || selectedIndex == 0)
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .help("Следующее фото (→)")
                    .accessibilityLabel("Следующее фото")
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(photos.isEmpty || selectedIndex == photos.count - 1)
                if let index = selectedIndex {
                    Text("\(index + 1) / \(photos.count)").monospacedDigit()
                }
                Spacer()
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
                Picker("Отбор", selection: $mode) {
                    Text("Без отметки «Оставить»").tag(CleanupMode.unmarked)
                    Text("По оценке").tag(CleanupMode.rating)
                }
                .fixedSize()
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
        clean(plan)
    }

    private func clean(_ plan: CleanupPlan) {
        cleaning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                var moved = Set<URL>()
                var failures: [String] = []
                for batch in plan.batches {
                    let result = batch.moveToTrash()
                    moved.formUnion(result.moved)
                    failures.append(contentsOf: result.failures)
                }
                return (moved, failures)
            }.value
            let previousIndex = selectedIndex ?? 0
            photos.removeAll { result.0.contains($0.id) }
            if selectedIndex == nil {
                selection = photos.isEmpty ? nil : photos[min(previousIndex, photos.count - 1)].id
            }
            cleaning = false
            let details = result.1.prefix(5).joined(separator: "\n")
            notice = result.1.isEmpty
                ? Notice(title: "Фото в Корзине", message: "Перемещено: \(result.0.count).")
                : Notice(title: "Не все фото удалось переместить",
                         message: "В Корзине: \(result.0.count). Не перемещено: \(result.1.count).\n\n\(details)")
        }
    }
}

private enum ReviewSheet: Identifiable {
    case cleanup(CleanupPlan)
    case matches(MatchKind, MatchResult)
    case integrity(IntegrityResult)

    var id: String {
        switch self {
        case .cleanup: return "cleanup"
        case .matches(let kind, _): return kind.rawValue
        case .integrity: return "integrity"
        }
    }
}

struct CleanupPlan: Sendable {
    let batches: [TrashBatch]
    let explanation: String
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

    init(matchBatches: [TrashBatch]) {
        batches = matchBatches
        let retained = matchBatches.reduce(0) { $0 + $1.retained.count }
        explanation = "В список вошли только снимки из добавленных групп. В этих группах останется фото: \(retained)."
    }

    init(suspectPhotos: [Photo]) {
        batches = [TrashBatch(photos: suspectPhotos)]
        explanation = "В списке только подозрительные снимки, которые вы вручную отметили для переноса в Корзину."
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
                Button("В Корзину", role: .destructive, action: onConfirm)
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
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let image {
                    if allowsZoom {
                        ZoomablePhoto(image: image, name: photo.name)
                    } else {
                        Image(decorative: image, scale: 1, orientation: .up)
                            .resizable()
                            .scaledToFit()
                            .accessibilityLabel(photo.name)
                    }
                } else if failed {
                    Text("Не удалось показать фото").foregroundStyle(.secondary)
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
            let thumbnail = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            image = thumbnail
            failed = thumbnail == nil
        }
    }
}

private struct ZoomablePhoto: View {
    let image: CGImage
    let name: String
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.size
            let fit = min(viewport.width / CGFloat(image.width), viewport.height / CGFloat(image.height))
            let imageSize = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
            let scale = clampedZoom(zoom * pinch)
            let position = boundedOffset(drag, at: scale, imageSize: imageSize, viewport: viewport)

            Image(decorative: image, scale: 1, orientation: .up)
                .resizable()
                .frame(width: imageSize.width, height: imageSize.height)
                .scaleEffect(scale)
                .offset(position)
                .frame(width: viewport.width, height: viewport.height)
                .clipped()
                .contentShape(Rectangle())
                .accessibilityLabel(name)
                .gesture(MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { value in
                        let scale = clampedZoom(zoom * value)
                        offset = boundedOffset(.zero, at: scale, imageSize: imageSize, viewport: viewport)
                        zoom = scale
                    })
                .simultaneousGesture(DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        offset = boundedOffset(value.translation, at: zoom, imageSize: imageSize, viewport: viewport)
                    }, including: zoom > 1 ? .all : .none)
                .onTapGesture(count: 2) {
                    zoom = 1
                    offset = .zero
                }
        }
    }

    private func clampedZoom(_ scale: CGFloat) -> CGFloat {
        min(max(scale, 1), 5)
    }

    private func boundedOffset(_ translation: CGSize, at scale: CGFloat, imageSize: CGSize, viewport: CGSize) -> CGSize {
        let xLimit = max(0, (imageSize.width * scale - viewport.width) / 2)
        let yLimit = max(0, (imageSize.height * scale - viewport.height) / 2)
        return CGSize(width: min(max(offset.width + translation.width, -xLimit), xLimit),
                      height: min(max(offset.height + translation.height, -yLimit), yLimit))
    }
}
