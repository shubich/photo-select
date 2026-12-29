import AppKit
import ImageIO
import OSLog
import PhotoSelection
import SwiftUI

@main
struct PhotoSelectApp: App {
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(PhotoSelectDelegate.self) private var delegate
    @State private var fileWriteInProgress = false
    @State private var resetBlocked = false
    @State private var dataGeneration = UUID()
    @State private var shortcutMode: PhotoShortcutMode = .welcome

    var body: some Scene {
        Window("Фотоотбор", id: Self.mainWindowID) {
            ContentView(fileWriteInProgress: $fileWriteInProgress, resetBlocked: $resetBlocked,
                        currentShortcutMode: $shortcutMode)
                .id(dataGeneration)
                .frame(minWidth: 1130, minHeight: 500)
                .modifier(MainWindowReopen(delegate: delegate))
        }
        .defaultSize(width: 1150, height: 700)
        .commands {
            PhotoAppCommands()
            PhotoCullingCommands()
        }

        Window("Руководство по «Фотоотбору»", id: PhotoAppCommands.guideWindowID) {
            PhotoGuideView()
        }
        .defaultSize(width: 570, height: 510)

        Window("Все горячие клавиши", id: PhotoAppCommands.shortcutsWindowID) {
            PhotoShortcutsView(mode: shortcutMode)
        }
        .defaultSize(width: 520, height: 465)

        Settings {
            PhotoSelectSettings(fileWriteInProgress: fileWriteInProgress,
                                resetBlocked: resetBlocked || fileWriteInProgress) {
                try AppData.reset()
                dataGeneration = UUID()
            }
        }
    }
}

private struct MainWindowReopen: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    let delegate: PhotoSelectDelegate

    func body(content: Content) -> some View {
        content.onAppear { delegate.openWindow = openWindow }
    }
}

private enum AppData {
    static let favoritePathsKey = "favoritePhotoPaths"
    static let recentFolderPathsKey = "recentPhotoFolderPaths"
    static let overviewZoomKey = "photoOverviewZoom"
    static let legacyTileWidthKey = "photoOverviewTileWidth"
    static let sidebarSearchEnabledKey = "sidebarSearchEnabled"
    static let subfolderBrowsingEnabledKey = "subfolderBrowsingEnabled"
    static let previewFilmstripEnabledKey = "previewFilmstripEnabled"
    static let fullScreenDetailsEnabledKey = "fullScreenDetailsEnabled"

    private static var directory: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.photoselect.app", isDirectory: true)
    }

    static var progress: PhotoProgressStore {
        PhotoProgressStore(directory: directory.appendingPathComponent("FolderProgress", isDirectory: true))
    }

    static var journal: PhotoFileJournalStore { PhotoFileJournalStore(directory: directory) }
    static var photoTags: PhotoTagsStore { PhotoTagsStore(directory: directory) }

    static func reset() throws {
        try progress.reset()
        try journal.reset()
        try photoTags.reset()
        let keys = [favoritePathsKey, recentFolderPathsKey, overviewZoomKey, legacyTileWidthKey,
                    sidebarSearchEnabledKey, subfolderBrowsingEnabledKey, SidebarDisplayMode.storageKey,
                    SidebarRowSize.storageKey, previewFilmstripEnabledKey, fullScreenDetailsEnabledKey,
                    ComparisonSettings.differenceEnabledKey, PhotoViewingBackground.enabledKey,
                    PhotoViewingBackground.styleKey,
                    CleanupProtectionSettings.enabledKey, CleanupProtectionSettings.thresholdKey,
                    RemovalSettings.folderPathKey, FileSafetySettings.safeModeKey, FileSafetySettings.savesRotationKey]
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
    }
}

private enum SidebarDisplayMode: String {
    case names, thumbnails

    static let storageKey = "sidebarDisplayMode"
}

private enum SidebarRowSize: String {
    case small, medium, large

    static let storageKey = "sidebarRowSize"

    var minimumRowHeight: CGFloat {
        switch self {
        case .small: 18
        case .medium: 24
        case .large: 32
        }
    }

    var thumbnailWidth: CGFloat {
        switch self {
        case .small: 36
        case .medium: 48
        case .large: 72
        }
    }
}

enum ComparisonSettings {
    static let differenceEnabledKey = "comparisonDifferenceEnabled"
}

private enum CleanupProtectionSettings {
    static let enabledKey = "selectionCleanupProtectionEnabled"
    static let thresholdKey = "selectionCleanupProtectionThreshold"
}

private enum RemovalSettings {
    static let folderPathKey = "removedPhotosFolderPath"

    static func destination(for path: String) -> PhotoRemovalDestination {
        path.isEmpty ? .trash : .folder(URL(fileURLWithPath: path, isDirectory: true))
    }
}

private enum FileSafetySettings {
    static let safeModeKey = "safePhotoMode"
    static let savesRotationKey = "savesPhotoRotation"
}

private struct PhotoSelectSettings: View {
    let fileWriteInProgress: Bool
    let resetBlocked: Bool
    let resetData: () throws -> Void
    @State private var confirmingDataReset = false
    @State private var resetError: String?
    @AppStorage(FileSafetySettings.safeModeKey) private var safeMode = false
    @AppStorage(FileSafetySettings.savesRotationKey) private var savesRotation = true
    @AppStorage(RemovalSettings.folderPathKey) private var removalFolderPath = ""
    @AppStorage(SidebarDisplayMode.storageKey) private var sidebarDisplayMode: SidebarDisplayMode = .names
    @AppStorage(SidebarRowSize.storageKey) private var sidebarRowSize: SidebarRowSize = .medium
    @AppStorage(AppData.sidebarSearchEnabledKey) private var sidebarSearchEnabled = true
    @AppStorage(AppData.subfolderBrowsingEnabledKey) private var subfolderBrowsingEnabled = true
    @AppStorage(AppData.previewFilmstripEnabledKey) private var previewFilmstripEnabled = false
    @AppStorage(ComparisonSettings.differenceEnabledKey) private var differenceEnabled = true
    @AppStorage(PhotoViewingBackground.enabledKey) private var viewingBackgroundEnabled = false
    @AppStorage(PhotoViewingBackground.styleKey) private var viewingBackground = PhotoViewingBackground.defaultStyle
    @AppStorage(CleanupProtectionSettings.enabledKey) private var cleanupProtectionEnabled = true
    @AppStorage(CleanupProtectionSettings.thresholdKey) private var cleanupProtectionThreshold =
        SelectionCleanupChallenge.minimumThreshold

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Вид списка фотографий").font(.headline)
                Picker("Вид списка фотографий", selection: $sidebarDisplayMode) {
                    Text("Только имена").tag(SidebarDisplayMode.names)
                    Text("Имена с миниатюрами").tag(SidebarDisplayMode.thumbnails)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Picker("Размер строк и миниатюр", selection: $sidebarRowSize) {
                    Text("Маленький").tag(SidebarRowSize.small)
                    Text("Средний").tag(SidebarRowSize.medium)
                    Text("Крупный").tag(SidebarRowSize.large)
                }
                .pickerStyle(.segmented)
                Toggle("Показывать строку поиска по фото", isOn: $sidebarSearchEnabled)
                Toggle("Разрешить просмотр подпапок", isOn: $subfolderBrowsingEnabled)
                Toggle("Показывать фотоленту под превью", isOn: $previewFilmstripEnabled)
                Toggle("Разрешить наложение «Разница» в сравнении", isOn: $differenceEnabled)
                Toggle("Настраивать фон просмотра", isOn: $viewingBackgroundEnabled)
                if viewingBackgroundEnabled {
                    Picker("Фон просмотра", selection: $viewingBackground) {
                        Text("Чёрный").tag(PhotoViewingBackground.black)
                        Text("Серый").tag(PhotoViewingBackground.gray)
                        Text("Системный").tag(PhotoViewingBackground.system)
                    }
                    .pickerStyle(.segmented)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Безопасный режим", isOn: $safeMode)
                Text("Отключает отбор на удаление, проверки через «Найти…» и операции с файлами, кроме поворота. Не влияет на строку поиска и оценки.")
                    .foregroundStyle(.secondary)
                Toggle("Сохранять поворот в файл", isOn: $savesRotation)
                Text("Если выключено, поворот виден только в приложении до смены папки или выхода.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(fileWriteInProgress)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Куда перемещать удалённые фото").font(.headline)
                Text(removalFolderPath.isEmpty ? "Корзина macOS" : removalFolderPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(removalFolderPath)
                HStack {
                    Button("Выбрать папку…", action: chooseRemovalFolder)
                    if !removalFolderPath.isEmpty {
                        Button("Использовать Корзину") { removalFolderPath = "" }
                    }
                }
            }
            .disabled(safeMode || fileWriteInProgress)
            Divider()
            Group {
                Toggle(isOn: $cleanupProtectionEnabled) {
                    Text("Защита от случайного удаления при отборе")
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text("Запрашивать пример от")
                    TextField("Порог в фотографиях", value: Binding(
                        get: { max(SelectionCleanupChallenge.minimumThreshold, cleanupProtectionThreshold) },
                        set: { cleanupProtectionThreshold = max(SelectionCleanupChallenge.minimumThreshold, $0) }
                    ), format: .number.grouping(.never))
                    .labelsHidden()
                    .frame(width: 72)
                    Text("фото")
                }
                .disabled(!cleanupProtectionEnabled)
            }
            .disabled(safeMode)
            Divider()
            Button("Сбросить данные приложения…", role: .destructive) {
                confirmingDataReset = true
            }
            .disabled(resetBlocked)
            .alert("Сбросить данные приложения?", isPresented: $confirmingDataReset) {
                Button("Отмена", role: .cancel) {}
                Button("Сбросить", role: .destructive) {
                    guard !resetBlocked else {
                        resetError = "Дождитесь завершения текущей операции и повторите сброс."
                        return
                    }
                    do {
                        try resetData()
                    } catch {
                        resetError = error.localizedDescription
                    }
                }
            } message: {
                Text("Настройки, избранное, недавние папки, прогресс во всех папках и журнал файловых операций будут сброшены. Фотографии и папки не изменятся.")
            }
        }
        .padding(20)
        .frame(width: 420)
        .alert("Не удалось сбросить данные", isPresented: Binding(
            get: { resetError != nil },
            set: { if !$0 { resetError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resetError ?? "")
        }
    }

    private func chooseRemovalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Выбрать"
        panel.message = "Выберите папку для удалённых снимков, отличную от папки с исходными фото."
        if case .folder(let folder) = RemovalSettings.destination(for: removalFolderPath) {
            panel.directoryURL = folder
        }
        if panel.runModal() == .OK, let folder = panel.url {
            removalFolderPath = folder.path
        }
    }
}

private final class PhotoSelectDelegate: NSObject, NSApplicationDelegate {
    var openWindow: OpenWindowAction?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, let openWindow else { return true }
        openWindow(id: PhotoSelectApp.mainWindowID)
        return false
    }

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
    @Binding var fileWriteInProgress: Bool
    @Binding var resetBlocked: Bool
    @Binding var currentShortcutMode: PhotoShortcutMode
    @AppStorage(FileSafetySettings.safeModeKey) private var safeMode = false
    @AppStorage(FileSafetySettings.savesRotationKey) private var savesRotation = true
    @AppStorage(RemovalSettings.folderPathKey) private var removalFolderPath = ""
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
    private enum StartGoal {
        case cull, freeSpace

        var title: LocalizedStringKey {
            switch self {
            case .cull: "Отобрать лучшие"
            case .freeSpace: "Освободить место"
            }
        }

        var icon: String {
            switch self {
            case .cull: "checkmark.circle"
            case .freeSpace: "externaldrive"
            }
        }

        var summary: LocalizedStringKey {
            switch self {
            case .cull: "Сравните кадры и отметьте те, что хотите оставить."
            case .freeSpace: "Найдите дубликаты и проверьте, что можно убрать."
            }
        }
    }
    private enum SidebarSection { case favorites, folder }
    private enum CleanupScope: CaseIterable {
        case folder, currentSection

        func title(in section: SidebarSection, searching: Bool) -> String {
            switch self {
            case .folder: return "Вся папка"
            case .currentSection: return searching ? "По поиску" : section == .favorites ? "Избранное" : "По фильтру"
            }
        }
    }

    private static let minimumOverviewTileWidth = 80.0
    private static var defaultOverviewZoom: Double {
        let previousWidth = UserDefaults.standard.object(forKey: AppData.legacyTileWidthKey) as? Double ?? 144
        return min(max((previousWidth - 80) / (320 - 80), 0), 1)
    }

    @AppStorage(SidebarDisplayMode.storageKey) private var sidebarDisplayMode: SidebarDisplayMode = .names
    @AppStorage(SidebarRowSize.storageKey) private var sidebarRowSize: SidebarRowSize = .medium
    @AppStorage(AppData.sidebarSearchEnabledKey) private var sidebarSearchEnabled = true
    @AppStorage(AppData.subfolderBrowsingEnabledKey) private var subfolderBrowsingEnabled = true
    @AppStorage(AppData.previewFilmstripEnabledKey) private var previewFilmstripEnabled = false
    @AppStorage(AppData.overviewZoomKey) private var photoOverviewZoom = defaultOverviewZoom
    @AppStorage(AppData.fullScreenDetailsEnabledKey) private var fullScreenDetailsEnabled = false
    @AppStorage(CleanupProtectionSettings.enabledKey) private var cleanupProtectionEnabled = true
    @AppStorage(CleanupProtectionSettings.thresholdKey) private var cleanupProtectionThreshold =
        SelectionCleanupChallenge.minimumThreshold
    @State private var folder: URL?
    @State private var startGoal: StartGoal?
    @State private var photos: [Photo] = []
    @State private var includesSubfolders = false
    @State private var hasSubfolders = false
    @State private var hiddenSubfolderProgress: PhotoFolderProgress?
    @State private var collapsedSubfolders: Set<String> = []
    @State private var savedProgress: PhotoFolderProgress?
    @State private var progressSaveFailed = false
    @State private var listSelection = PhotoListSelection()
    @State private var overviewColumnCount = 1
    @State private var favoritePaths = Set(UserDefaults.standard.stringArray(forKey: AppData.favoritePathsKey) ?? [])
    @State private var tagCatalog: PhotoTags?
    @State private var recentFolders = PhotoRecentFolders(
        paths: UserDefaults.standard.stringArray(forKey: AppData.recentFolderPathsKey) ?? []
    )
    @State private var showsAllRecentFolders = false
    @State private var hoveredRecentFolder: String?
    @FocusState private var focusedRecentRemoval: String?
    @State private var sidebarSection: SidebarSection = .folder
    @State private var sidebarExpanded = true
    @State private var filter: PhotoFilter = .all
    @State private var searchText = ""
    @State private var sort = PhotoSort()
    @State private var sortMetadata: [PhotoSortMetadata.Key: PhotoSortMetadata] = [:]
    @State private var eventGrouping = PhotoEventGrouping()
    @State private var collapsedEventStacks: Set<PhotoEventStack.ID> = []
    @State private var ratingFilter = 1...5
    @State private var retainedUnreviewedSelection: URL?
    @State private var cleanupScope: CleanupScope = .folder
    @State private var includeUnreviewed = false
    @State private var previewDetails: (id: URL, metadata: PhotoPreviewMetadata?)?
    @State private var previewRevision = 0
    @State private var isPreviewOpen = false
    @State private var comparison: PhotoComparison?
    @State private var slideshow: PhotoSlideshow?
    @State private var showsSlideshowControls = true
    @State private var isFullScreen = false
    @State private var showsFullScreenControls = true
    @State private var fullScreenRequest: UUID?
    @State private var mode: CleanupMode = .unmarked
    @State private var threshold = 2
    @State private var reviewSheet: ReviewSheet?
    @State private var reviewShortcutMode: PhotoShortcutMode?
    @State private var fileJournal: PhotoFileJournal?
    @State private var journalIssue: String?
    @State private var journalRefreshIssue: String?
    @State private var notice: Notice?
    @State private var confirmingKeepReset = false
    @State private var loading = false
    @State private var cleaning = false
    @State private var rotating = false
    @State private var renaming = false
    @State private var restoringFiles = false
    @State private var converting = false
    @State private var resizing = false
    @State private var removingMetadata = false
    @State private var pendingResize: PendingResize?
    @State private var exporting = false
    @State private var scanActivity: ScanActivity?
    @State private var refreshInProgress = false

    private var removalDestination: PhotoRemovalDestination { RemovalSettings.destination(for: removalFolderPath) }
    private var selection: URL? { listSelection.preview }
    private var selectedIndex: Int? { photos.firstIndex { $0.id == selection } }
    private var topLevelPhotos: [Photo] {
        guard includesSubfolders, let folder else { return photos }
        return photos.filter { PhotoFolder.relativePath(of: $0.url, in: folder) == $0.name }
    }
    private var folderScope: String { includesSubfolders ? "открытая папка и её подпапки" : "открытая папка" }
    private var favoritePhotos: [Photo] { photos.filter { favoritePaths.contains($0.url.path) } }
    private var searchQuery: PhotoSearchQuery { PhotoSearchQuery(sidebarSearchEnabled ? searchText : "") }
    private var searching: Bool { !searchQuery.isEmpty }
    private var waitingForSearch: Bool { searching && readingSortMetadata }
    private var searchEmptyMessage: LocalizedStringKey { waitingForSearch ? "Читаем метаданные…" : "Нет совпадений" }
    private var browsePhotos: [Photo] {
        browsePhotos(groupedInto: sidebarSection == .folder ? eventStacks : nil)
    }
    private func browsePhotos(groupedInto stacks: [PhotoEventStack]?) -> [Photo] {
        if sidebarSection == .favorites { return filteredBySearch(favoritePhotos) }
        if let stacks { return filteredBySearch(filteredFolderPhotos(stacks.flatMap(\.photos))) }
        let entries = filteredBySearch(filteredFolderPhotos(photos))
        return sort == PhotoSort() ? entries : sort.sorted(entries, metadata: sortMetadata)
    }
    private func filteredBySearch(_ entries: [Photo]) -> [Photo] {
        let query = searchQuery
        guard !query.isEmpty else { return entries }
        guard !readingSortMetadata else { return [] }
        return entries.filter { query.matches($0, metadata: sortMetadata[.init($0)]) }
    }
    private func filteredFolderPhotos(_ entries: [Photo]) -> [Photo] {
        filter == .all ? entries : entries.filter { photo in
            filter.includes(photo, tagIDs: tagIDsForFilter(on: photo)) ||
                (filter == .unreviewed && photo.id == selection && photo.id == retainedUnreviewedSelection)
        }
    }
    private func tagIDsForFilter(on photo: Photo) -> Set<UUID> {
        guard case .tag = filter else { return [] }
        return tagCatalog?.ids(for: photo.url) ?? []
    }
    private var selectedPhotos: [Photo] { listSelection.photos(in: browsePhotos) }
    private var usesEventStacks: Bool { eventGrouping.isEnabled && !includesSubfolders }
    private var needsPhotoMetadata: Bool { searching || usesEventStacks || sort.field.needsMetadata }
    private var sortMetadataKeys: [PhotoSortMetadata.Key] {
        needsPhotoMetadata ? photos.map(PhotoSortMetadata.Key.init) : []
    }
    private var readingSortMetadata: Bool { needsPhotoMetadata && photos.contains { sortMetadata[.init($0)] == nil } }
    private var eventStacks: [PhotoEventStack]? {
        guard usesEventStacks, !readingSortMetadata else { return nil }
        return eventGrouping.stacks(photos, metadata: sortMetadata)
    }
    private var browseSelectionIndex: Int? { browsePhotos.firstIndex { $0.id == selection } }
    private var activeRule: CleanupRule { mode == .unmarked ? .unmarked : .ratedAtMost(threshold) }
    private var candidates: [Photo] {
        let scope: [Photo]
        switch (cleanupScope, sidebarSection) {
        case (.folder, _): scope = photos
        case (.currentSection, .favorites): scope = filteredBySearch(favoritePhotos)
        case (.currentSection, .folder): scope = filteredBySearch(photos.filter(filter.includes))
        }
        return activeRule.candidates(in: scope, includingUnreviewed: includeUnreviewed)
    }
    private var keptCount: Int { photos.filter(\.keep).count }
    private var busy: Bool {
        loading || cleaning || rotating || renaming || restoringFiles || converting || resizing ||
            removingMetadata || exporting || scanActivity != nil
    }
    private var canCloseFolder: Bool {
        folder != nil && slideshow == nil && !busy && !refreshInProgress && reviewSheet == nil &&
            notice == nil && !confirmingKeepReset
    }
    private var currentProgress: PhotoFolderProgress? {
        guard savedProgress != nil else { return nil }
        return progressSnapshot
    }
    private var progressSnapshot: PhotoFolderProgress? {
        guard let folder else { return nil }
        return PhotoFolderProgress(photos: photos, selection: selection, showsPreview: isPreviewOpen,
                                   eventGrouping: eventGrouping, folder: folder,
                                   preservingSubfoldersFrom: includesSubfolders ? nil : (hiddenSubfolderProgress ?? savedProgress))
    }
    private var showsPreview: Bool { isPreviewOpen && !waitingForSearch && selectedIndex != nil }
    private var fullScreenIndex: Int? {
        isFullScreen && showsPreview && !loading && scanActivity == nil ? selectedIndex : nil
    }
    private var cullingTargets: [Photo] {
        if let index = fullScreenIndex { return [photos[index]] }
        return selectedPhotos
    }
    private var canUseCullingCommands: Bool {
        !busy && !refreshInProgress && reviewSheet == nil && notice == nil && !confirmingKeepReset &&
            comparison == nil && slideshow == nil
    }
    private var cullingActions: PhotoCullingActions {
        guard canUseCullingCommands else { return PhotoCullingActions() }
        let entries = browsePhotos
        let hasTargets = fullScreenIndex != nil || entries.contains { listSelection.ids.contains($0.id) }
        return PhotoCullingActions(
            toggleKeep: hasTargets && !safeMode ? toggleKeepMark : nil,
            rate: hasTargets ? rate : nil,
            nextUnreviewed: listSelection.nextUnreviewed(in: entries) != nil ? openNextUnreviewed : nil
        )
    }

    private var shortcutMode: PhotoShortcutMode {
        switch reviewSheet {
        case .matches: return reviewShortcutMode ?? .matches
        case .seriesQuality: return reviewShortcutMode ?? .series
        case .similarSearch: return .similarSearch
        case .cleanup: return .cleanup
        case .some: return .dialog
        case .none: break
        }
        if notice != nil || confirmingKeepReset { return .dialog }
        if busy { return .working }
        if slideshow != nil { return .slideshow }
        if comparison != nil { return .comparison }
        if fullScreenIndex != nil { return .fullScreen }
        if showsPreview { return .preview }
        return folder == nil ? .welcome : .grid
    }

    var body: some View {
        ZStack {
            Group {
                if let comparison {
                    PhotoComparisonView(comparison: comparison, onStep: { self.comparison?.step($0) },
                                        onSwap: { self.comparison?.swap() }, onClose: { self.comparison = nil })
                } else if let index = fullScreenIndex {
                    fullScreenPreview(at: index)
                } else {
                    workspace
                }
            }
            .opacity(slideshow == nil ? 1 : 0)
            .allowsHitTesting(slideshow == nil)
            .disabled(slideshow != nil)
            .accessibilityHidden(slideshow != nil)
            if let slideshow {
                PhotoSlideshowView(slideshow: slideshow, showsControls: $showsSlideshowControls,
                                   onReady: { self.slideshow?.markReady($0) },
                                   onElapsed: { self.slideshow?.advance(ifWaitingAt: $0) },
                                   onStep: { self.slideshow?.step($0) },
                                   onTogglePlayback: { self.slideshow?.togglePlayback() },
                                   onClose: { self.slideshow = nil })
            }
        }
        .focusedSceneValue(\.photoCullingActions, cullingActions)
        .background(WindowFullScreen(isFullScreen: $isFullScreen, request: fullScreenRequest))
        .onAppear { currentShortcutMode = shortcutMode }
        .onChange(of: shortcutMode) { currentShortcutMode = $0 }
        .onChange(of: isFullScreen) { if !$0 { showsFullScreenControls = true } }
        .task { loadPhotoTags() }
        .task(id: sortMetadataKeys) { await loadSortMetadata() }
        .onChange(of: sidebarSearchEnabled) { enabled in
            if !enabled { setSearchText("") }
        }
        .onChange(of: !subfolderBrowsingEnabled && !busy && !refreshInProgress && reviewSheet == nil) { shouldDisable in
            if shouldDisable { disableSubfolderBrowsing() }
        }
        .onChange(of: waitingForSearch) { waiting in
            if !waiting && searching { reconcileSearchSelection() }
        }
        .onChange(of: currentProgress) { progress in
            if let progress { saveProgress(progress) }
        }
        .onChange(of: busy || refreshInProgress || reviewSheet != nil || confirmingKeepReset || slideshow != nil) {
            resetBlocked = $0
        }
        .background(WindowKeyMonitor(copy: {
            guard !busy, slideshow == nil, comparison == nil, reviewSheet == nil,
                  notice == nil, !confirmingKeepReset else { return false }
            let targets = selectedPhotos
            guard !targets.isEmpty else { return false }
            copyPhotoFiles(targets)
            return true
        }) { key, isRepeat in
            guard !confirmingKeepReset else { return false }
            if slideshow != nil {
                guard reviewSheet == nil, notice == nil else { return false }
                if let offset = photoStep(for: key) {
                    slideshow?.step(offset)
                    return true
                }
                switch key {
                case PhotoShortcut.space:
                    if !isRepeat { slideshow?.togglePlayback() }
                    return true
                case _ where PhotoShortcut.viewingControlsKeys.contains(key):
                    if !isRepeat { showsSlideshowControls.toggle() }
                    return true
                case PhotoShortcut.escape:
                    if !isRepeat { slideshow = nil }
                    return true
                default:
                    return false
                }
            }
            if comparison != nil {
                if let offset = photoStep(for: key) {
                    comparison?.step(offset)
                    return true
                }
                if key == PhotoShortcut.escape {
                    if !isRepeat { comparison = nil }
                    return true
                }
                return false
            }
            if let offset = photoStep(for: key) {
                let entries = browsePhotos
                guard !entries.isEmpty, reviewSheet == nil, notice == nil else { return false }
                if !busy {
                    if showsPreview {
                        step(offset)
                    } else {
                        let direction: PhotoListSelection.GridDirection
                        switch key {
                        case NSUpArrowFunctionKey: direction = .up
                        case NSDownArrowFunctionKey: direction = .down
                        default: direction = offset < 0 ? .left : .right
                        }
                        listSelection.stepInGrid(direction, columns: overviewColumnCount, in: entries.map(\.id))
                    }
                }
                return true
            }
            switch key {
            case _ where PhotoShortcut.viewingControlsKeys.contains(key):
                guard fullScreenIndex != nil, reviewSheet == nil, notice == nil else { return false }
                if !isRepeat { showsFullScreenControls.toggle() }
                return true
            case _ where PhotoShortcut.enterKeys.contains(key):
                guard !showsPreview, !busy, reviewSheet == nil, notice == nil, let selection else { return false }
                if !isRepeat { openPreview(selection) }
                return true
            case PhotoShortcut.escape:
                guard reviewSheet == nil, notice == nil, isFullScreen || !listSelection.ids.isEmpty else { return false }
                if !isRepeat {
                    if showsPreview || isFullScreen {
                        closePreview()
                    } else {
                        listSelection.select(nil)
                        retainedUnreviewedSelection = nil
                    }
                }
                return true
            case _ where PhotoShortcut.deleteKeys.contains(key):
                if safeMode { return true }
                return !isRepeat && reviewSelectedPhotos()
            default:
                return false
            }
        })
        .sheet(item: $reviewSheet, onDismiss: {
            reviewShortcutMode = nil
            startPendingResize()
        }) { sheet in
            switch sheet {
            case .cleanup(let plan, let challenge):
                CleanupSheet(plan: plan, destination: removalDestination, favoritePaths: favoritePaths,
                             challenge: challenge, onConfirm: confirm,
                             onCancel: { reviewSheet = nil })
            case .matches(let kind, let result):
                MatchReview(kind: kind, result: result, destination: removalDestination,
                            favoritePaths: favoritePaths, shortcutMode: $reviewShortcutMode, onCleanGroup: clean,
                            onClose: { reviewSheet = nil })
            case .similarSearch(let search):
                SimilarSearchSheet(search: search,
                                   onReview: { reviewSheet = .matches(.similar, $0) },
                                   onClose: { reviewSheet = nil })
            case .seriesQuality(let result):
                PhotoSeriesReview(result: result, destination: removalDestination, favoritePaths: favoritePaths,
                                  canRemove: !safeMode && !refreshInProgress, shortcutMode: $reviewShortcutMode,
                                  onClean: clean, onClose: { reviewSheet = nil })
            case .integrity(let result):
                IntegrityReview(result: result, destination: removalDestination, favoritePaths: favoritePaths,
                                onConfirm: confirm, onClose: { reviewSheet = nil })
            case .info(let photo):
                PhotoInfo(photo: photo, onClose: { reviewSheet = nil })
            case .slideshowSetup:
                PhotoSlideshowSetup(choices: slideshowChoices,
                                    onStart: startSlideshow, onCancel: { reviewSheet = nil })
            case .photoTags:
                if let tagCatalog {
                    PhotoTagsSheet(catalog: tagCatalog, onSave: savePhotoTags, onClose: { reviewSheet = nil })
                }
            case .removeMetadata(let targets):
                PhotoMetadataRemovalSheet(photos: targets, onConfirm: removeMetadata,
                                          onCancel: { reviewSheet = nil })
            case .redaction(let photo):
                PhotoRedactionSheet(photo: photo, fileWriteInProgress: $fileWriteInProgress,
                                    onSaved: refreshAfterRedaction,
                                    onClose: { reviewSheet = nil })
            case .export(let targets, let scope):
                PhotoExportSheet(count: targets.count, scope: scope, includesSubfolders: includesSubfolders,
                                 onContinue: { exportPhotos(targets, options: $0) },
                                 onCancel: { reviewSheet = nil })
            case .rename(let folder):
                PhotoRenameSheet(folder: folder, onConfirm: confirmRename, onCancel: { reviewSheet = nil })
            case .journal:
                PhotoJournalSheet(journal: $fileJournal, issue: $journalIssue, refreshIssue: $journalRefreshIssue,
                                  restoring: $restoringFiles, safeMode: $safeMode,
                                  onRestore: restoreJournal, onClose: { reviewSheet = nil })
            case .convert(let conversion):
                HEICConversionSheet(conversion: conversion, favoritePaths: favoritePaths,
                                    onConfirm: confirmConversion,
                                    onCancel: { reviewSheet = nil })
            case .resize(let resize):
                PhotoResizeSheet(resize: resize,
                                 onConfirm: { queueResize(.single(resize, $0, keepingOriginal: $1)) },
                                 onCancel: { reviewSheet = nil })
            case .compress(let photos, let scope):
                PhotoCompressionSheet(photos: photos, scope: scope, onConfirm: { preset, targets, keepingOriginals in
                    queueResize(.batch(targets, preset, keepingOriginals: keepingOriginals))
                }, onCancel: { reviewSheet = nil })
            case .resizeComparison(let result, let summary, let keepingOriginals, let singleResize):
                PhotoResizeComparison(title: singleResize ? "До / после изменения разрешения" : "До / после сжатия",
                                      result: result, summary: summary, onClose: { reviewSheet = nil },
                                      onReviewRemoval: keepingOriginals || safeMode ? nil : {
                    guard !safeMode else { return }
                    reviewSheet = .cleanup(CleanupPlan(replacing: result, summary: summary, singlePhoto: singleResize))
                })
            }
            }
            .onChange(of: safeMode) { enabled in
                guard enabled else { return }
                scanActivity?.cancel()
                confirmingKeepReset = false
                if filter == .kept { setFilter(.all) }
                switch reviewSheet {
                case .cleanup, .matches, .similarSearch, .seriesQuality, .integrity, .rename, .convert, .resize, .compress,
                     .resizeComparison, .removeMetadata, .redaction, .export:
                    reviewSheet = nil
                default: break
                }
            }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    private var workspace: some View {
        HSplitView {
            sidebar.frame(minWidth: 335, idealWidth: 340, maxWidth: 360)
            VStack(spacing: 0) {
                if let startGoal, !photos.isEmpty {
                    firstStep(for: startGoal)
                    Divider()
                }
                ZStack {
                    let showOverview = !busy && !showsPreview
                    photoOverview(isVisible: showOverview)
                        .opacity(showOverview ? 1 : 0)
                        .allowsHitTesting(showOverview)
                        .disabled(!showOverview)
                        .accessibilityHidden(!showOverview)
                    if !showOverview { preview }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if previewFilmstripEnabled, showsPreview, !busy, let selection {
                    let entries = browsePhotos
                    if entries.contains(where: { $0.id == selection }) {
                        Divider()
                        PhotoFilmstrip(photos: entries, current: selection, onOpen: openPreview)
                    }
                }
                Divider()
                controls.padding()
            }
            .frame(minWidth: 790)
        }
    }

    private func fullScreenPreview(at index: Int) -> some View {
        let photo = photos[index]
        let hasCurrentDetails = previewDetails?.id == photo.id
        let metadata = hasCurrentDetails ? previewDetails?.metadata : nil
        let camera = hasCurrentDetails ? (metadata?.cameraModel ?? "не указана") : "—"
        return VStack(spacing: 0) {
            Group {
                if rotating {
                    ProgressView("Сохраняем поворот снимка…")
                } else if cleaning {
                    ProgressView("Перемещаем фото…")
                } else {
                    PhotoPreview(
                        photo: photo, maxPixels: 5120, showsName: false, allowsZoom: true, showsZoomControls: false,
                        usesViewingBackground: false,
                        onDetails: { previewDetails = (photo.id, $0) },
                        onDisplayed: { markReviewed(photo) },
                        onPhotoClick: { showsFullScreenControls.toggle() }
                    )
                    .id(photo.id)
                    .id(previewRevision)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsFullScreenControls {
                fullScreenControls(for: photo, camera: camera, metadata: metadata)
                    .padding(8)
            }
        }
        .photoViewingBackground(fullScreen: true)
    }

    private func fullScreenControls(for photo: Photo, camera: String, metadata: PhotoPreviewMetadata?) -> some View {
        HStack {
            Group {
                navigationButton(-1)
                navigationButton(1)
            }
            .disabled(busy)
            photoCounter
            favoriteButton(for: photo)
                .disabled(busy)
            Text(photo.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(photo.name)
            photoTextCopyMenu(photo)
            photoTagButton(for: photo)
            Text("Камера: \(camera)")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help("Камера: \(camera)")
            if fullScreenDetailsEnabled {
                fullScreenDetails(photo, metadata: metadata)
            }
            Spacer()
            Toggle(isOn: $fullScreenDetailsEnabled) {
                Label("Дополнительные сведения о снимке", systemImage: "info.circle")
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .help(fullScreenDetailsEnabled ? "Скрыть дополнительные сведения" : "Показать дополнительные сведения")
            PhotoRotationButtons(onRotate: rotateSelectedPhoto)
                .disabled(busy)
            deleteButton
                .disabled(busy)
            PhotoSlideshowButton(action: prepareSlideshow)
                .disabled(!canUseCullingCommands)
            Button(action: toggleFullScreen) {
                Label("Выйти из полноэкранного режима", systemImage: "arrow.down.right.and.arrow.up.left")
                    .labelStyle(.iconOnly)
            }
            .help("Выйти из полноэкранного режима (Esc)")
        }
    }

    private func fullScreenDetails(_ photo: Photo, metadata: PhotoPreviewMetadata?) -> some View {
        let focalLength = metadata?.focalLength.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) мм" }
        let rating = photo.rating.map { "\($0) ★" } ?? "Без оценки"
        let details = [metadata?.captureDate, metadata?.resolution, focalLength, rating]
            .compactMap { $0 }
            .joined(separator: " · ")
        return Text(details)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(1)
            .help(details)
    }

    private func toggleFullScreen() {
        fullScreenRequest = UUID()
    }

    private func prepareSlideshow() {
        guard canUseCullingCommands, !photos.isEmpty else { return }
        reviewSheet = .slideshowSetup
    }

    private var slideshowChoices: [PhotoSlideshowSetup.Choice] {
        let stacks = eventStacks
        let visible = browsePhotos(groupedInto: stacks)
        let orderedFolder = sort == PhotoSort() ? photos : sort.sorted(photos, metadata: sortMetadata)
        var choices: [PhotoSlideshowSetup.Choice] = [
            .init(id: .visible, title: "Текущая подборка", photos: visible),
            .init(id: .selected, title: "Только выделенные", photos: listSelection.photos(in: visible)),
            .init(id: .folder, title: "Вся открытая папка", photos: orderedFolder)
        ]
        if let stacks {
            let folderEntries = sidebarSection == .folder ? visible : filteredBySearch(filteredFolderPhotos(photos))
            let visibleIDs = Set(folderEntries.map(\.id))
            choices += stacks.map { stack in
                .init(id: .event(stack.id), title: eventStackTitle(stack),
                      photos: stack.photos.filter { visibleIDs.contains($0.id) })
            }
        }
        return choices.filter { !$0.photos.isEmpty }
    }

    private func startSlideshow(_ entries: [Photo], _ interval: PhotoSlideshow.Interval) {
        guard let playback = PhotoSlideshow(photos: entries, startingAt: showsPreview ? selection : nil, interval: interval) else {
            reviewSheet = nil
            notice = Notice(title: "Не удалось начать слайд-шоу", message: "В выбранной подборке нет снимков.")
            return
        }
        reviewSheet = nil
        showsSlideshowControls = true
        slideshow = playback
    }

    private func openPreview(_ id: URL) {
        guard !busy, reviewSheet == nil, notice == nil, browsePhotos.contains(where: { $0.id == id }) else { return }
        if id != selection { listSelection.select(id) }
        isPreviewOpen = true
    }

    private func closePreview() {
        isPreviewOpen = false
        if isFullScreen { toggleFullScreen() }
    }

    private var sidebar: some View {
        let favorites = favoritePhotos
        let favoritesExpanded = sidebarExpanded && sidebarSection == .favorites
        let folderExpanded = sidebarExpanded && sidebarSection == .folder
        let controlSpacing: CGFloat = 6
        return VStack(alignment: .leading, spacing: 0) {
            if folder != nil && sidebarSearchEnabled {
                searchControls.padding([.horizontal, .top], 12)
            }
            sidebarHeader(.favorites) {
                Label("Избранное (\(favorites.count))", systemImage: "star.fill")
                    .fontWeight(.semibold)
            }
            .padding([.horizontal, .top], 12)
            .padding(.bottom, favoritesExpanded ? controlSpacing : 12)
            .disabled(folder == nil)
            if favoritesExpanded {
                photoList(browsePhotos, emptyMessage: searching ? searchEmptyMessage : "В этой папке пока нет избранных снимков")
            }
            Divider()
            VStack(alignment: .leading, spacing: controlSpacing) {
                sidebarHeader(.folder, refreshURL: folder) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder?.lastPathComponent ?? "Фотоотбор")
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        Text("Фото: \(photos.count)  ·  Оставить: \(keptCount)")
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    Button("Открыть папку…", action: openFolder)
                        .keyboardShortcut(PhotoShortcut.openFolder)
                    Menu("Найти…") {
                        Button("Точные дубликаты") { scan(.duplicates) }
                            .disabled(photos.count < 2)
                        Button("Визуальные дубликаты") { scan(.visualDuplicates) }
                            .disabled(photos.count < 2)
                        Button("Похожие снимки", action: prepareSimilarSearch)
                            .disabled(photos.count < 2)
                        Button("Повреждённые снимки", action: scanIntegrity)
                    }
                    .disabled(safeMode || photos.isEmpty)
                    .help(safeMode ? "Проверки недоступны в безопасном режиме"
                          : "Проверки: \(folderScope), независимо от фильтра и поиска в списке")
                    Menu("Действия…") {
                        Button("Слайд-шоу…", action: prepareSlideshow)
                            .disabled(photos.isEmpty || !canUseCullingCommands)
                        Divider()
                        Button(includesSubfolders ? "Переименовать файлы верхнего уровня…" : "Переименовать файлы…",
                               action: prepareRename)
                            .disabled(safeMode || topLevelPhotos.isEmpty)
                        Button(includesSubfolders ? "Конвертировать HEIC верхнего уровня…" : "Конвертировать HEIC в JPEG…") {
                            prepareConversion()
                        }
                        .disabled(safeMode || !topLevelPhotos.contains(where: HEICConversion.supports))
                        compressionAction(for: photos, scope: .folder)
                        exportAction(for: photos, scope: .folder)
                        managePhotoTagsButton
                        Divider()
                        Button("Журнал файловых операций…", action: showJournal)
                        Divider()
                        Button("Закрыть папку", action: closeFolder)
                            .keyboardShortcut(PhotoShortcut.closeFolder)
                            .disabled(!canCloseFolder)
                    }
                    .help("Действия для всей папки и журнал последней файловой операции")
                }
                .fixedSize(horizontal: true, vertical: false)
                if folderExpanded && folder != nil {
                    if subfolderBrowsingEnabled && hasSubfolders {
                        Toggle("Включить подпапки", isOn: Binding(
                            get: { includesSubfolders }, set: setIncludesSubfolders
                        ))
                        .disabled(refreshInProgress)
                        .help("Показывает вложенные снимки. Проверки и отбор по всей папке также включают подпапки.")
                    }
                    sortControls
                    filterControls
                }
            }
            .padding([.horizontal, .top], 12)
            .padding(.bottom, folderExpanded && folder != nil ? controlSpacing : 12)
            if folderExpanded {
                photoList(browsePhotos, emptyMessage: searching ? searchEmptyMessage
                          : filter == .all ? nil : "Нет фото по этому фильтру")
            } else if !sidebarExpanded {
                Spacer(minLength: 0)
            }
        }
        .font(.body)
        .controlSize(.regular)
        .disabled(busy)
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            PhotoSearchField(text: Binding(get: { searchText }, set: setSearchText))
                .frame(maxWidth: .infinity)
            Group {
                if searchText.isEmpty {
                    Text("Например: IMG_123, Canon JPEG, 24-70, 2026-12")
                } else if waitingForSearch {
                    Text("Читаем метаданные…")
                } else {
                    Text("Найдено: \(browsePhotos.count)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
        }
    }

    private func setSearchText(_ text: String) {
        let wasSearching = searching
        searchText = text
        if searching && !wasSearching { cleanupScope = .currentSection }
        if !waitingForSearch { reconcileSearchSelection() }
    }

    private func reconcileSearchSelection() {
        restoreBrowseSelection(at: nil)
        if selection == nil && isPreviewOpen { closePreview() }
    }

    private var sortControls: some View {
        Menu {
            Toggle("Событийные стопки", isOn: $eventGrouping.isEnabled)
                .disabled(includesSubfolders)
            Divider()
            if usesEventStacks {
                Picker("Пауза между стопками", selection: $eventGrouping.gapMinutes) {
                    ForEach([1, 2, 5, 10, 15, 30, 60, 120], id: \.self) { minutes in
                        Text("\(minutes) мин").tag(minutes)
                    }
                }
                Button("Сбросить ручные границы") { eventGrouping.resetManualEdits() }
                    .disabled(!eventGrouping.hasManualEdits)
            } else {
                Button("Сначала самые тяжёлые") {
                    sort = PhotoSort(field: .size, ascending: false)
                }
                Divider()
                Picker("Сортировать по", selection: $sort.field) {
                    ForEach(PhotoSort.Field.allCases, id: \.self) { field in
                        Text(sortTitle(field)).tag(field)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Порядок", selection: $sort.ascending) {
                    Text("По возрастанию").tag(true)
                    Text("По убыванию").tag(false)
                }
                .pickerStyle(.inline)
            }
        } label: {
            HStack {
                if usesEventStacks {
                    Label("Событийные стопки · \(eventGrouping.gapMinutes) мин", systemImage: "square.stack")
                } else {
                    Label("Сортировка: \(sortTitle(sort.field))", systemImage: sort.ascending ? "arrow.up" : "arrow.down")
                }
                Spacer(minLength: 0)
                if readingSortMetadata {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Чтение метаданных снимков")
                }
            }
        }
        .menuStyle(.borderedButton)
        .accessibilityValue(usesEventStacks ? "По времени съёмки" : sort.ascending ? "По возрастанию" : "По убыванию")
    }

    private func sortTitle(_ field: PhotoSort.Field) -> String {
        switch field {
        case .name: return "Имя"
        case .captureDate: return "Дата съёмки"
        case .size: return "Размер файла"
        case .resolution: return "Разрешение"
        case .rating: return "Оценка"
        }
    }

    @MainActor private func loadSortMetadata() async {
        let keys = sortMetadataKeys
        guard !keys.isEmpty else { return }
        let cached = sortMetadata
        let worker = Task.detached(priority: .userInitiated) {
            var metadata: [PhotoSortMetadata.Key: PhotoSortMetadata] = [:]
            metadata.reserveCapacity(keys.count)
            for key in keys {
                guard !Task.isCancelled else { break }
                metadata[key] = cached[key] ?? PhotoSortMetadata(photo: key.photo)
            }
            return metadata
        }
        let metadata = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, sortMetadataKeys == keys else { return }
        sortMetadata = metadata
    }

    private var filterControls: some View {
        let options: [PhotoFilter] = [.all, .unreviewed, .reviewed, .kept, .rated, .unrated, .ratingRange(ratingFilter)]
        let availableOptions = (safeMode ? options.filter { $0 != .kept } : options) +
            (tagCatalog?.definitions.map { .tag($0.id) } ?? [])
        return VStack(alignment: .leading, spacing: 6) {
            Menu {
                Picker("Фильтр", selection: Binding(get: { filter }, set: setFilter)) {
                    ForEach(availableOptions, id: \.self) { option in
                        Text(filterTitle(option)).tag(option)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(filterTitle(filter))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderedButton)
            .accessibilityLabel("Фильтр")
            .accessibilityValue(Text(filterTitle(filter)))
            if case .ratingRange = filter {
                HStack {
                    Picker("От", selection: Binding(
                        get: { ratingFilter.lowerBound },
                        set: { setFilter(.ratingRange($0...ratingFilter.upperBound)) }
                    )) {
                        ForEach(1...ratingFilter.upperBound, id: \.self) { Text("\($0) ★").tag($0) }
                    }
                    Picker("До", selection: Binding(
                        get: { ratingFilter.upperBound },
                        set: { setFilter(.ratingRange(ratingFilter.lowerBound...$0)) }
                    )) {
                        ForEach(ratingFilter.lowerBound...5, id: \.self) { Text("\($0) ★").tag($0) }
                    }
                }
            }
        }
    }

    private func filterTitle(_ option: PhotoFilter) -> String {
        switch option {
        case .all: return "Все фото"
        case .unreviewed: return "Непросмотренные"
        case .reviewed: return "Просмотренные"
        case .kept: return "Оставить"
        case .rated: return "С оценкой"
        case .unrated: return "Без оценки"
        case .ratingRange: return "Диапазон звёзд"
        case .tag(let id):
            return tagCatalog?.definitions.first { $0.id == id }.map { "Тег: \($0.name)" } ?? "Тег"
        }
    }

    private func setFilter(_ newFilter: PhotoFilter) {
        guard newFilter != filter, !safeMode || newFilter != .kept else { return }
        if case .ratingRange(let range) = newFilter { ratingFilter = range }
        if !searching {
            if newFilter == .all { cleanupScope = .folder }
            else if filter == .all { cleanupScope = .currentSection }
        }
        filter = newFilter
        retainedUnreviewedSelection = nil
        listSelection.select(selection)
        restoreBrowseSelection(at: nil)
    }

    private func resetFolderView() {
        sidebarSection = .folder
        sidebarExpanded = true
        filter = .all
        searchText = ""
        ratingFilter = 1...5
        sort = PhotoSort()
        eventGrouping.isEnabled = false
        collapsedEventStacks.removeAll()
        cleanupScope = .folder
        retainedUnreviewedSelection = nil
        listSelection.select(nil)
        closePreview()
    }

    private func sidebarHeader<Title: View>(
        _ section: SidebarSection, refreshURL: URL? = nil, @ViewBuilder title: () -> Title
    ) -> some View {
        let expanded = sidebarExpanded && sidebarSection == section
        let iconSize: CGFloat = 24
        let iconSpacing: CGFloat = 8
        let iconSlot = iconSize + iconSpacing
        return Button {
            if sidebarSection == section {
                sidebarExpanded.toggle()
            } else {
                sidebarSection = section
                sidebarExpanded = true
                retainedUnreviewedSelection = nil
                listSelection.select(selection)
                restoreBrowseSelection(at: nil)
            }
        } label: {
            HStack {
                title()
                    .padding(.trailing, refreshURL == nil ? 0 : 2 * iconSlot)
                Spacer(minLength: 4)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.secondary)
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Раскрыто" : "Свёрнуто")
        .overlay(alignment: .trailing) {
            if let refreshURL {
                HStack(spacing: iconSpacing) {
                    Button(action: resetFolderView) {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(width: iconSize, height: iconSize)
                            .contentShape(Rectangle())
                    }
                    .help("Сбросить поиск, фильтры, сортировку, режим стопок и выделение")
                    .accessibilityLabel("Сбросить вид папки")
                    Button {
                        Task { await refreshFolder(refreshURL) }
                    } label: {
                        Group {
                            if refreshInProgress {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .frame(width: iconSize, height: iconSize)
                        .contentShape(Rectangle())
                    }
                    .disabled(refreshInProgress)
                    .help("Обновить список фотографий")
                    .accessibilityLabel(refreshInProgress ? "Обновляем список фотографий" : "Обновить список фотографий")
                }
                .buttonStyle(.plain)
                .padding(.trailing, iconSlot)
            }
        }
    }

    private func photoList(_ entries: [Photo], emptyMessage: LocalizedStringKey?) -> some View {
        let section = sidebarSection
        let ids = entries.map(\.id)
        let targets = listSelection.photos(in: entries)
        return VStack(spacing: 0) {
            if folder != nil {
                selectionActions(for: targets)
            }
            if entries.isEmpty, let emptyMessage {
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                photoRows(entries, stacks: section == .folder ? eventStacks : nil, selection: Binding(
                    get: { listSelection.ids.intersection(ids) },
                    set: { updated in
                        guard sidebarSection == section, sidebarExpanded, !busy,
                              reviewSheet == nil else { return }
                        let visible = browsePhotos.map(\.id)
                        let next = updated.intersection(visible)
                        guard updated.isEmpty || !next.isEmpty,
                              next != listSelection.ids.intersection(visible) else { return }
                        listSelection.replace(with: next, in: visible)
                        isPreviewOpen = selection != nil
                    }
                ))
            }
        }
    }

    private func selectionActions(for targets: [Photo]) -> some View {
        HStack {
            Text("Выбрано: \(targets.count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            Menu("Для выбранных…") {
                Button("Сравнить снимки…", action: startComparison)
                    .disabled(targets.isEmpty || browsePhotos.count < 2 || refreshInProgress)
                seriesQualityAction(for: targets)
                exportAction(for: targets, scope: .selection)
                compressionAction(for: targets, scope: .selection)
                metadataRemovalAction(for: targets)
                photoTagMenu(for: targets)
                Divider()
                Button("\(removalDestination.actionTitle)…", role: .destructive) { _ = reviewSelectedPhotos() }
                    .disabled(safeMode)
            }
            .disabled(targets.isEmpty)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func compressionAction(for targets: [Photo], scope: PhotoCompressionSheet.Scope) -> some View {
        Button("Сжать фото…") { reviewSheet = .compress(targets, scope: scope) }
            .disabled(safeMode || !targets.contains(where: PhotoResize.supports))
    }

    private func metadataRemovalAction(for targets: [Photo]) -> some View {
        Button {
            reviewSheet = .removeMetadata(targets)
        } label: {
            Label("Удалить метаданные…", systemImage: "eraser")
        }
        .disabled(safeMode || busy || refreshInProgress || !targets.contains(where: PhotoMetadataRemoval.supports))
    }

    private func exportAction(for targets: [Photo], scope: PhotoExportSheet.Scope) -> some View {
        Button(scope == .folder ? "Экспортировать всю папку…" : "Экспорт…") {
            reviewSheet = .export(targets, scope: scope)
        }
        .disabled(safeMode || busy || refreshInProgress || targets.isEmpty)
    }

    private struct SidebarScrollRequest: Equatable {
        let selection: URL?
        let rows: [URL]
        let grouped: Bool
        let displayMode: SidebarDisplayMode
        let rowSize: SidebarRowSize
    }

    private func photoRows(_ entries: [Photo], stacks: [PhotoEventStack]?,
                           selection highlightedRows: Binding<Set<URL>>) -> some View {
        let selectedIDs = highlightedRows.wrappedValue
        let reopenID = showsPreview ? nil : selection
        let rowIDs = entries.map(\.id)
        let visibleIDs = Set(rowIDs)
        let scrollRequest = SidebarScrollRequest(selection: selection, rows: rowIDs, grouped: stacks != nil,
                                                 displayMode: sidebarDisplayMode, rowSize: sidebarRowSize)
        let previousStackIDs = Set(stacks?.dropFirst().filter { $0.start != nil }.map(\.id) ?? [])
        return ScrollViewReader { proxy in
            List(selection: highlightedRows) {
                if let stacks {
                    ForEach(stacks) { stack in
                        let visible = stack.photos.filter { visibleIDs.contains($0.id) }
                        if !visible.isEmpty {
                            eventStackHeader(stack, visible: visible,
                                             canMerge: !searching && filter == .all && previousStackIDs.contains(stack.id))
                            if !collapsedEventStacks.contains(stack.id) {
                                ForEach(visible) { photo in
                                    photoRow(photo, selected: selectedIDs.contains(photo.id), reopenID: reopenID)
                                }
                            }
                        }
                    }
                } else if sidebarSection == .folder, includesSubfolders, let folder {
                    ForEach(subfolderRows(entries, root: folder)) { row in
                        if let photo = row.photo {
                            photoRow(photo, selected: selectedIDs.contains(photo.id), reopenID: reopenID, depth: row.depth)
                        } else {
                            subfolderHeader(row)
                        }
                    }
                } else {
                    ForEach(entries) { photo in
                        photoRow(photo, selected: selectedIDs.contains(photo.id), reopenID: reopenID)
                    }
                }
            }
            .contextMenu(forSelectionType: URL.self) { ids in
                let targets = entries.filter { ids.contains($0.id) }
                photoContextMenu(targets)
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, sidebarRowSize.minimumRowHeight)
            .task(id: scrollRequest) { @MainActor in
                guard let target = scrollRequest.selection, visibleIDs.contains(target) else { return }
                // Folder restoration sets the rows and selection together; let List apply the rows first.
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async { continuation.resume() }
                }
                guard !Task.isCancelled else { return }
                proxy.scrollTo(target)
            }
        }
    }

    private struct SubfolderRow: Identifiable {
        let id: String
        let depth: Int
        var photo: Photo?
    }

    private func subfolderRows(_ photos: [Photo], root: URL) -> [SubfolderRow] {
        var photosByFolder: [String: [Photo]] = [:]
        var branches: [String: Set<String>] = [:]
        for photo in photos {
            guard let path = PhotoFolder.relativePath(of: photo.url, in: root) else { continue }
            var parent = ""
            for name in path.split(separator: "/").dropLast() {
                let child = parent.isEmpty ? String(name) : "\(parent)/\(name)"
                branches[parent, default: []].insert(child)
                parent = child
            }
            photosByFolder[parent, default: []].append(photo)
        }
        var result: [SubfolderRow] = []
        func appendRows(in parent: String, depth: Int) {
            let ordered = branches[parent]?.sorted {
                let order = $0.localizedStandardCompare($1)
                return order == .orderedSame ? $0 < $1 : order == .orderedAscending
            } ?? []
            for child in ordered {
                result.append(SubfolderRow(id: child, depth: depth))
                if !collapsedSubfolders.contains(child) { appendRows(in: child, depth: depth + 1) }
            }
            for photo in photosByFolder[parent] ?? [] {
                result.append(SubfolderRow(id: photo.url.path, depth: depth, photo: photo))
            }
        }
        appendRows(in: "", depth: 0)
        return result
    }

    private func subfolderHeader(_ row: SubfolderRow) -> some View {
        let collapsed = collapsedSubfolders.contains(row.id)
        let name = row.id.split(separator: "/").last.map(String.init) ?? row.id
        return Button {
            if collapsed { collapsedSubfolders.remove(row.id) }
            else { collapsedSubfolders.insert(row.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Label(name, systemImage: "folder")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(row.depth) * 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.semibold))
        .accessibilityValue(Text(collapsed ? "Свёрнуто" : "Раскрыто"))
    }

    private func photoRow(_ photo: Photo, selected: Bool, reopenID: URL?, depth: Int = 0) -> some View {
        HStack {
            Image(systemName: photo.keep ? "checkmark.circle.fill" : photo.isReviewed ? "circle" : "circle.dotted")
                .foregroundStyle(photo.keep ? Color.accentColor : .secondary)
                .help(photo.isReviewed ? "Просмотрено" : "Не просмотрено")
                .accessibilityLabel(photo.keep ? "Оставить" : photo.isReviewed ? "Просмотрено" : "Не просмотрено")
            if sidebarDisplayMode == .thumbnails {
                let width = sidebarRowSize.thumbnailWidth
                PhotoThumbnail(url: photo.url, width: width, height: width * 0.75,
                               quarterTurns: photo.previewQuarterTurns)
                    .id(photo.fileVersion)
            }
            Text(photo.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            PhotoTagBadges(tags: tagCatalog?.tags(for: photo.url) ?? [])
            if let rating = photo.rating {
                Text("\(rating) ★").foregroundStyle(.secondary)
                    .accessibilityLabel("Оценка: \(rating) из 5")
            }
        }
        .padding(.leading, CGFloat(depth) * 14)
        .frame(minHeight: sidebarRowSize.minimumRowHeight)
        .help(includesSubfolders ? "\(photo.name)\n\(photo.url.path)" : photo.name)
        .contentShape(Rectangle())
        .background {
            NeutralPhotoListHighlight(onClick: photo.id == reopenID ? {
                if !showsPreview, selection == photo.id {
                    openPreview(photo.id)
                }
            } : nil)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .listRowBackground(
            RoundedRectangle(cornerRadius: 5)
                .fill(selected ? Color.primary.opacity(0.16) : .clear)
                .padding(.horizontal, 6)
        )
        .tag(photo.id)
        .id(photo.id)
    }

    private func eventStackTitle(_ stack: PhotoEventStack) -> String {
        stack.start?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: .gmt)) ?? "Без даты съёмки"
    }

    private func eventStackHeader(_ stack: PhotoEventStack, visible: [Photo], canMerge: Bool) -> some View {
        let visibleCount = visible.count
        let isCollapsed = collapsedEventStacks.contains(stack.id)
        let toggle: () -> Void = {
            if isCollapsed {
                collapsedEventStacks.remove(stack.id)
            } else {
                collapsedEventStacks.insert(stack.id)
            }
        }
        return HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(eventStackTitle(stack))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text("\(isCollapsed ? "Свёрнуто" : "Раскрыто"). Снимков: \(visibleCount)"))
            if canMerge || visibleCount >= 2 {
                Menu {
                    if visibleCount >= 2 { seriesQualityAction(for: visible) }
                    if canMerge {
                        Button("Объединить с предыдущей стопкой") { mergeEventStack(stack.id) }
                    }
                } label: {
                    Group {
                        if let icon = Self.eventStackActionsIcon {
                            Image(nsImage: icon).renderingMode(.original)
                        } else {
                            Text("…")
                        }
                    }
                    .accessibilityLabel("Действия со стопкой")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            Text("\(visibleCount)")
                .monospacedDigit()
                .padding(.leading, 8)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
    }

    private static let eventStackActionsIcon: NSImage? = {
        // The native menu can recolor template symbols independently of the SwiftUI label.
        let configuration = NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])
        let icon = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        icon?.isTemplate = false
        return icon
    }()

    private func mergeEventStack(_ id: PhotoEventStack.ID) {
        guard !searching, filter == .all, let stacks = eventStacks,
              let index = stacks.firstIndex(where: { $0.id == id }), index > 0, stacks[index].start != nil,
              let previous = stacks[index - 1].photos.last, let next = stacks[index].photos.first else { return }
        eventGrouping.join(between: previous, and: next)
    }

    private func previousInEvent(before photo: Photo) -> Photo? {
        guard sidebarSection == .folder, !searching, filter == .all, let eventStacks else { return nil }
        for stack in eventStacks where stack.start != nil {
            if let index = stack.photos.firstIndex(where: { $0.id == photo.id }), index > 0 {
                return stack.photos[index - 1]
            }
        }
        return nil
    }

    @ViewBuilder private func photoContextMenu(_ targets: [Photo]) -> some View {
        if let first = targets.first {
            let single = targets.count == 1
            if single {
                Button {
                    reviewSheet = .info(first)
                } label: {
                    Label("Информация о файле", systemImage: "info.circle")
                }
                Button {
                    revealInFinder(first)
                } label: {
                    Label("Показать в Finder", systemImage: "folder")
                }
            }
            Button {
                copyPhotoFiles(targets)
            } label: {
                Label(single ? "Скопировать файл" : "Скопировать файлы", systemImage: "doc.on.doc")
            }
            if single {
                photoTextCopyActions(first)
            }
            let allFavorites = targets.allSatisfy { favoritePaths.contains($0.url.path) }
            Button {
                setFavorites(targets, adding: !allFavorites)
            } label: {
                Label(allFavorites ? "Убрать из избранного" : "Добавить в избранное",
                      systemImage: allFavorites ? "star.fill" : "star")
            }
            photoTagMenu(for: targets)
            if single, previousInEvent(before: first) != nil {
                Button("Начать новую стопку с этого снимка") {
                    if let previous = previousInEvent(before: first) {
                        eventGrouping.split(between: previous, and: first)
                    }
                }
            }
            if !safeMode {
                let canResize = single && PhotoResize.supports(first)
                let canConvert = targets.contains(where: HEICConversion.supports) &&
                    targets.allSatisfy { $0.url.deletingLastPathComponent() == first.url.deletingLastPathComponent() }
                Divider()
                if single {
                    Button {
                        reviewSheet = .redaction(first)
                    } label: {
                        Label("Скрыть детали…", systemImage: "eye.slash")
                    }
                    .disabled(!canUseCullingCommands)
                }
                metadataRemovalAction(for: targets)
                if canResize {
                    Button {
                        prepareResize(first)
                    } label: {
                        Label("Изменить разрешение…", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                if canConvert {
                    Button {
                        if single {
                            prepareConversion(only: first.id)
                        } else {
                            prepareConversion(from: targets)
                        }
                    } label: {
                        Label("Конвертировать в JPEG…", systemImage: "photo")
                    }
                }
                if !single {
                    exportAction(for: targets, scope: .selection)
                    compressionAction(for: targets, scope: .selection)
                    Divider()
                    Button("\(removalDestination.actionTitle)…", role: .destructive) { _ = reviewPhotos(targets) }
                }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let scanActivity {
            VStack(spacing: 12) {
                ProgressView(scanActivity.title)
                Button("Отменить", action: scanActivity.cancel)
            }
        } else if rotating {
            ProgressView("Сохраняем поворот снимка…")
        } else if renaming {
            ProgressView("Переименовываем снимки…")
        } else if converting {
            ProgressView("Конвертируем снимки в JPEG…")
        } else if resizing {
            ProgressView("Сохраняем уменьшенные копии…")
        } else if removingMetadata {
            ProgressView("Удаляем метаданные снимков…")
        } else if exporting {
            ProgressView("Экспортируем снимки…")
        } else if busy {
            ProgressView(loading ? "Открываем папку…" : "Перемещаем фото…")
        } else if showsPreview, let index = selectedIndex {
            let photo = photos[index]
            PhotoPreview(
                photo: photo, maxPixels: 3200, showsName: false, allowsZoom: true,
                favoriteButton: favoriteButton(for: photo),
                onRotate: rotateSelectedPhoto,
                onInfo: { reviewSheet = .info(photo) },
                onRevealInFinder: { revealInFinder(photo) },
                onSlideshow: canUseCullingCommands ? prepareSlideshow : nil,
                onFullScreen: toggleFullScreen,
                onDetails: { previewDetails = (photo.id, $0) },
                onDisplayed: { markReviewed(photo) }
            )
            .id(photo.id)
            .id(previewRevision)
        }
    }

    private var folderStartScreen: some View {
        let paths = recentFolders.paths
        let defaultCount = 5
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Фотоотбор")
                        .font(.largeTitle.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Отмечайте снимки, которые хотите оставить. Сравнивайте похожие кадры, ставьте оценки и решайте, что убрать.")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("С чего начнём?")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .top, spacing: 12) {
                        startGoalButton(.cull)
                        startGoalButton(.freeSpace)
                    }
                }
                if let lastPath = paths.first {
                    let url = URL(fileURLWithPath: lastPath, isDirectory: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            openFolder(url)
                        } label: {
                            Label("Продолжить последнюю сессию", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.borderedProminent)
                        .help(lastPath)
                        Text(verbatim: (lastPath as NSString).abbreviatingWithTildeInPath)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Недавние папки")
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(paths.prefix(showsAllRecentFolders ? paths.count : defaultCount), id: \.self) { path in
                                recentFolderRow(path)
                            }
                        }
                        if paths.count > defaultCount {
                            Button(showsAllRecentFolders ? "Показать меньше" : "Показать ещё") {
                                showsAllRecentFolders.toggle()
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
    }

    private func startGoalButton(_ goal: StartGoal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                chooseFolder(for: goal)
            } label: {
                Label(goal.title, systemImage: goal.icon)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Открывает выбор папки с фотографиями")
            Text(goal.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func firstStep(for goal: StartGoal) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(goal.title, systemImage: goal.icon).font(.headline)
                if safeMode {
                    Text("В безопасном режиме можно просматривать и оценивать снимки. Для отбора и поиска дубликатов отключите его в настройках.")
                } else if goal == .cull {
                    Text(showsPreview
                         ? "Листайте кадры стрелками. Пробел отмечает снимок, который хотите оставить."
                         : "Откройте снимок двойным кликом. Нажимайте пробел, чтобы отметить удачные кадры.")
                } else if photos.count < 2 {
                    Text("Для поиска дубликатов нужно хотя бы два снимка. Откройте другую папку или включите подпапки, если они есть.")
                } else {
                    Text("Начните с точных дубликатов. Файлы не перемещаются без подтверждения.")
                }
            }
            .font(.callout)
            Spacer()
            if goal == .freeSpace, !safeMode, photos.count >= 2 {
                Button("Найти точные дубликаты") { scan(.duplicates) }
                    .disabled(busy || refreshInProgress)
            }
            Button {
                startGoal = nil
            } label: {
                Label("Скрыть подсказку", systemImage: "xmark").labelStyle(.iconOnly)
            }
            .help("Скрыть подсказку")
        }
        .padding(12)
    }

    private func recentFolderRow(_ path: String) -> some View {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let showsRemove = hoveredRecentFolder == path || focusedRecentRemoval == path
        return HStack(spacing: 8) {
            Button {
                openFolder(url)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent).fontWeight(.medium)
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .help(path)
            .accessibilityAction(named: Text("Убрать из недавних")) { removeRecentFolder(path) }
            Button {
                removeRecentFolder(path)
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Убрать из недавних: \(url.lastPathComponent)")
            .help("Убрать из недавних")
            .focused($focusedRecentRemoval, equals: path)
            .opacity(showsRemove ? 1 : 0)
            .allowsHitTesting(showsRemove)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredRecentFolder = path
            } else if hoveredRecentFolder == path {
                hoveredRecentFolder = nil
            }
        }
    }

    private func removeRecentFolder(_ path: String) {
        recentFolders.remove(path)
        if hoveredRecentFolder == path { hoveredRecentFolder = nil }
        saveRecentFolders()
    }

    private func saveRecentFolders() {
        UserDefaults.standard.set(recentFolders.paths, forKey: AppData.recentFolderPathsKey)
    }

    @ViewBuilder private func photoOverview(isVisible: Bool) -> some View {
        let entries = browsePhotos
        if folder == nil {
            folderStartScreen
        } else if searching && entries.isEmpty {
            Text(searchEmptyMessage).foregroundStyle(.secondary)
        } else if photos.isEmpty {
            Text("В папке нет фотографий").foregroundStyle(.secondary)
        } else if sidebarSection == .favorites && entries.isEmpty {
            Text("В этой папке пока нет избранных снимков").foregroundStyle(.secondary)
        } else if entries.isEmpty {
            Text("Нет фото по этому фильтру").foregroundStyle(.secondary)
        } else {
            GeometryReader { geometry in
                // Leave room for a scrollbar even when macOS is set to always show it.
                let scrollbar = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
                let viewportWidth = geometry.size.width - scrollbar
                let minimum = Self.minimumOverviewTileWidth
                let maximum = PhotoGridLayout.tileWidth(for: 3, in: viewportWidth)
                let zoomSpan = max(1, maximum - minimum)
                let tileWidth = minimum + photoOverviewZoom * zoomSpan
                let columnCount = PhotoGridLayout.columnCount(for: tileWidth, in: viewportWidth)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Обзор фото").font(.headline)
                        Spacer()
                        Text("Двойной клик или Enter — открыть")
                            .foregroundStyle(.secondary)
                    }
                    .overlay {
                        Slider(value: $photoOverviewZoom, in: 0...1) {
                            Text("Размер миниатюр")
                        }
                        .labelsHidden()
                        .frame(width: min(440, geometry.size.width * 0.4))
                        .help("Размер миниатюр: ⌘ + прокрутка или жест двумя пальцами")
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                    PhotoGrid(photos: entries, selection: listSelection, tags: tagCatalog,
                              tileWidth: tileWidth, columnCount: columnCount,
                              isVisible: isVisible, onOpen: openPreview) { id, modifiers in
                        guard !busy, !showsPreview, reviewSheet == nil, notice == nil else { return selection }
                        isPreviewOpen = false
                        listSelection.selectTile(id, in: entries.map(\.id), extendingRange: modifiers.contains(.shift),
                                                 toggling: modifiers.contains(.command))
                        return selection
                    } actions: { photo in
                        photoContextMenu([photo])
                    }
                    .onAppear { overviewColumnCount = columnCount }
                    .onChange(of: columnCount) { overviewColumnCount = $0 }
                    .background {
                        if isVisible {
                            PhotoZoomMonitor { factor in
                                let width = minimum + photoOverviewZoom * zoomSpan
                                photoOverviewZoom = min(max((width * factor - minimum) / zoomSpan, 0), 1)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .id(folder)
        }
    }

    private var controls: some View {
        let targets = selectedPhotos
        let allKept = !targets.isEmpty && targets.allSatisfy(\.keep)
        let commonRating = targets.map { $0.rating ?? 0 }.min() ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: closePreview) {
                    Label("К миниатюрам", systemImage: "square.grid.2x2").labelStyle(.iconOnly)
                }
                .help("Закрыть снимок и вернуться к миниатюрам (Esc)")
                .disabled(!showsPreview)
                navigationButton(-1)
                navigationButton(1)
                Button(action: startComparison) {
                    Label("Сравнить снимки", systemImage: "rectangle.split.2x1").labelStyle(.iconOnly)
                }
                .help("Сравнить два снимка рядом")
                .disabled(selection == nil || browsePhotos.count < 2 || refreshInProgress)
                if !waitingForSearch, let index = selectedIndex {
                    photoCounter
                    photoDetails(photos[index])
                }
                Spacer()
                deleteButton
                Button(action: toggleKeepMark) {
                    Label(allKept ? "Отмечено: оставить" : "Оставить",
                          systemImage: allKept ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .help("Отметить выбранные фото или снять отметку (пробел)")
                .keyboardShortcut(PhotoShortcut.keep)
                .disabled(safeMode || targets.isEmpty)
                HStack(spacing: 4) {
                    ForEach(PhotoShortcut.ratings, id: \.self) { rating in
                        Button { rate(rating) } label: {
                            let isFilled = commonRating >= rating
                            Image(systemName: isFilled ? "star.fill" : "star")
                                .foregroundStyle(isFilled ? Color.yellow : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .keyboardShortcut(PhotoShortcut.rating(rating))
                        .help("Оценка: \(rating) из 5")
                        .accessibilityLabel("Оценка: \(rating) из 5")
                    }
                    Button { rate(nil) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .keyboardShortcut(PhotoShortcut.clearRating)
                        .help("Снять оценку (0)")
                        .accessibilityLabel("Снять оценку")
                }
                .disabled(targets.isEmpty)
            }
            Divider()
            HStack(spacing: 6) {
                Text("Отбор").fixedSize()
                    .font(.callout)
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
                Text("Область").fixedSize()
                    .font(.callout)
                    .accessibilityHidden(true)
                Menu {
                    Picker("Область", selection: $cleanupScope) {
                        ForEach(CleanupScope.allCases, id: \.self) { option in
                            Text(option.title(in: sidebarSection, searching: searching)).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(cleanupScope.title(in: sidebarSection, searching: searching))
                        .fixedSize()
                }
                .fixedSize()
                .accessibilityLabel("Область очистки")
                .accessibilityValue(Text(cleanupScope.title(in: sidebarSection, searching: searching)))
                if mode == .rating {
                    Picker("Не выше", selection: $threshold) {
                        ForEach(1...4, id: \.self) { Text("\($0) ★").tag($0) }
                    }
                    .fixedSize()
                } else {
                    Toggle("Включить непросмотренные", isOn: $includeUnreviewed)
                        .fixedSize()
                }
                Spacer()
                Button {
                    confirmingKeepReset = true
                } label: {
                    Label("Сбросить отметки «Оставить»", systemImage: "arrow.uturn.backward")
                        .labelStyle(.iconOnly)
                }
                .fixedSize()
                .disabled(keptCount == 0)
                .help("Сбросить отметки «Оставить» во всей папке")
                .alert("Сбросить отметки «Оставить»?", isPresented: $confirmingKeepReset) {
                    Button("Отмена", role: .cancel) {}
                    Button("Сбросить", role: .destructive, action: resetKeepMarks)
                } message: {
                    Text("Все отметки «Оставить» в открытой папке будут сняты. Файлы, оценки, статус просмотра и избранное не изменятся.")
                }
                if safeMode {
                    Label("Безопасный режим", systemImage: "lock.shield")
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help("Отбор на удаление, проверки через «Найти…» и операции с файлами, кроме поворота, недоступны")
                } else {
                    Button("Проверить перед удалением (\(candidates.count))", action: review)
                        .fixedSize()
                        .disabled(candidates.isEmpty || (activeRule == .unmarked && keptCount == 0))
                        .help(activeRule == .unmarked && keptCount == 0
                              ? "Сначала отметьте хотя бы одно фото, которое хотите оставить."
                              : "Показать список фото перед перемещением. \(cleanupScopeDescription)")
                }
            }
            .controlSize(.small)
            .disabled(safeMode)
        }
        .disabled(busy)
    }

    private func navigationButton(_ offset: Int) -> some View {
        let previous = offset < 0
        let entries = browsePhotos
        return Button { step(offset) } label: {
            Label(previous ? "Предыдущее фото" : "Следующее фото",
                  systemImage: previous ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly)
        }
        .help(previous ? "Предыдущее фото (← / ↑)" : "Следующее фото (→ / ↓)")
        .disabled(entries.isEmpty || selection == (previous ? entries.first?.id : entries.last?.id))
    }

    @ViewBuilder private var photoCounter: some View {
        let entries = browsePhotos
        if let index = entries.firstIndex(where: { $0.id == selection }) {
            Text("\(index + 1) / \(entries.count)").monospacedDigit().fixedSize()
        }
    }

    private var deleteButton: some View {
        let count = selectedPhotos.count
        return Button(role: .destructive) {
            _ = reviewSelectedPhotos()
        } label: {
            Label(count > 1 ? "Удалить (\(count))" : "Удалить", systemImage: "trash")
                .labelStyle(.titleAndIcon)
        }
        .help(safeMode ? "Удаление недоступно в безопасном режиме"
              : "Проверить выбранные фото перед перемещением (Delete / Backspace)")
        .disabled(safeMode || count == 0)
    }

    private func favoriteButton(for photo: Photo) -> PhotoFavoriteButton {
        PhotoFavoriteButton(isFavorite: favoritePaths.contains(photo.url.path)) {
            toggleFavorite(photo)
        }
    }

    private func toggleFavorite(_ photo: Photo) {
        setFavorites([photo], adding: !favoritePaths.contains(photo.url.path))
    }

    private func setFavorites(_ targets: [Photo], adding: Bool) {
        let previousIndex = browseSelectionIndex
        let paths = targets.map(\.url.path)
        saveFavorites(adding ? favoritePaths.union(paths) : favoritePaths.subtracting(paths))
        restoreBrowseSelection(at: previousIndex)
    }

    private func saveFavorites(_ paths: Set<String>) {
        guard paths != favoritePaths else { return }
        favoritePaths = paths
        UserDefaults.standard.set(paths.sorted(), forKey: AppData.favoritePathsKey)
    }

    private func loadPhotoTags() {
        guard tagCatalog == nil else { return }
        do {
            if let saved = try AppData.photoTags.load() {
                tagCatalog = saved
            } else {
                var defaults = PhotoTags()
                try defaults.updateDefinitions([
                    PhotoTag(name: "На печать", color: .orange),
                    PhotoTag(name: "Отправить", color: .blue),
                    PhotoTag(name: "Обработать", color: .purple)
                ])
                tagCatalog = defaults
            }
        } catch {
            notice = Notice(title: "Не удалось загрузить теги", message: error.localizedDescription)
        }
    }

    private func savePhotoTags(_ updated: PhotoTags) throws {
        guard updated != tagCatalog else { return }
        try AppData.photoTags.save(updated)
        tagCatalog = updated
        if case .tag(let id) = filter, !updated.definitions.contains(where: { $0.id == id }) {
            setFilter(.all)
        }
    }

    private func changePhotoTags(_ change: (inout PhotoTags) -> Void) {
        guard var updated = tagCatalog else { return }
        change(&updated)
        do {
            try savePhotoTags(updated)
        } catch {
            Logger(subsystem: "local.photoselect.app", category: "PhotoTags")
                .error("Failed to save photo tags: \(error.localizedDescription)")
            notice = Notice(title: "Не удалось сохранить теги", message: error.localizedDescription)
        }
    }

    private var managePhotoTagsButton: some View {
        Button("Управлять тегами…") { reviewSheet = .photoTags }
            .disabled(tagCatalog == nil || busy || refreshInProgress)
    }

    private func photoTagMenu(for targets: [Photo]) -> some View {
        Menu("Теги") { photoTagActions(for: targets) }
            .disabled(tagCatalog == nil || targets.isEmpty || busy || refreshInProgress)
    }

    private func photoTagButton(for photo: Photo) -> some View {
        let tags = tagCatalog?.tags(for: photo.url) ?? []
        return Menu {
            photoTagActions(for: [photo])
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "tag")
                PhotoTagBadges(tags: tags)
            }
        }
        .accessibilityLabel("Теги")
        .accessibilityValue(tags.map(\.name).joined(separator: ", "))
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tags.isEmpty ? "Теги снимка" : tags.map(\.name).joined(separator: ", "))
        .disabled(tagCatalog == nil || busy || refreshInProgress)
    }

    @ViewBuilder private func photoTagActions(for targets: [Photo]) -> some View {
        if let tagCatalog {
            let urls = targets.map(\.url)
            let assignments = urls.map(tagCatalog.ids(for:))
            ForEach(tagCatalog.definitions) { tag in
                let assigned = assignments.count { $0.contains(tag.id) }
                if assigned > 0 && assigned < urls.count {
                    Menu {
                        Button("Назначить всем") { setPhotoTag(tag.id, on: urls, adding: true) }
                        Button("Снять со всех") { setPhotoTag(tag.id, on: urls, adding: false) }
                    } label: {
                        Label(tag.name, systemImage: "minus")
                    }
                } else {
                    Button {
                        setPhotoTag(tag.id, on: urls, adding: assigned == 0)
                    } label: {
                        Label(tag.name, systemImage: assigned == 0 ? "tag" : "checkmark")
                    }
                }
            }
            if !tagCatalog.definitions.isEmpty { Divider() }
        }
        managePhotoTagsButton
    }

    private func setPhotoTag(_ id: UUID, on urls: [URL], adding: Bool) {
        guard !busy, !refreshInProgress else { return }
        let previousIndex = browseSelectionIndex
        changePhotoTags { $0.assign(id, to: urls, adding: adding) }
        if filter == .tag(id) { restoreBrowseSelection(at: previousIndex) }
    }

    private func revealInFinder(_ photo: Photo) {
        guard NSWorkspace.shared.selectFile(photo.url.path, inFileViewerRootedAtPath: "") else {
            notice = Notice(title: "Не удалось показать фото в Finder",
                            message: "Проверьте, что файл «\(photo.name)» всё ещё доступен.")
            return
        }
    }

    private func copyPhotoFiles(_ targets: [Photo]) {
        let title = targets.count == 1 ? "Не удалось скопировать файл" : "Не удалось скопировать файлы"
        do {
            for photo in targets { try photo.verifyUnchanged() }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.writeObjects(targets.map { $0.url as NSURL }) else {
                notice = Notice(title: title, message: "Не удалось записать данные в буфер обмена.")
                return
            }
        } catch {
            notice = Notice(title: title, message: error.localizedDescription)
        }
    }

    private func photoTextCopyMenu(_ photo: Photo) -> some View {
        Menu {
            photoTextCopyActions(photo)
        } label: {
            Label("Скопировать имя или путь", systemImage: "doc.on.clipboard").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Скопировать полное имя или путь к файлу")
    }

    @ViewBuilder private func photoTextCopyActions(_ photo: Photo) -> some View {
        Button("Скопировать имя файла") { copyPhotoText(photo.name) }
        Button("Скопировать полный путь") { copyPhotoText(photo.url.path) }
    }

    private func copyPhotoText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if !pasteboard.setString(text, forType: .string) {
            notice = Notice(title: "Не удалось скопировать текст",
                            message: "Не удалось записать данные в буфер обмена.")
        }
    }

    private func photoDetails(_ photo: Photo) -> some View {
        let metadata = previewDetails?.id == photo.id ? previewDetails?.metadata : nil
        return HStack(spacing: 6) {
            Text(photo.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(photo.name)
                .layoutPriority(-1)
            photoTextCopyMenu(photo)
            photoTagButton(for: photo)
            if let date = metadata?.captureDate {
                Divider().frame(height: 16)
                Text(date).lineLimit(1).help("Дата съёмки: \(date)")
            }
            if let bytes = photo.byteCount {
                Divider().frame(height: 16)
                Text(PhotoStorageSummary.formattedSize(bytes: Decimal(bytes)))
                    .fixedSize()
            }
            if let resolution = metadata?.resolution {
                Divider().frame(height: 16)
                Text(resolution).fixedSize()
            }
        }
        .font(.body)
        .foregroundStyle(.secondary)
    }

    private func startComparison() {
        guard !busy, !refreshInProgress, reviewSheet == nil, let selection else { return }
        comparison = PhotoComparison(photos: browsePhotos, reference: selection, selected: listSelection.ids)
    }

    private func step(_ offset: Int) {
        let entries = browsePhotos
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.id == selection }
        let next = entries[index.map { min(max($0 + offset, 0), entries.count - 1) } ?? 0].id
        if next != selection { listSelection.select(next) }
    }

    private func restoreBrowseSelection(at index: Int?) {
        guard !waitingForSearch else { return }
        listSelection.reconcile(in: browsePhotos.map(\.id), fallback: index)
    }

    private func openNextUnreviewed() {
        guard canUseCullingCommands, let next = listSelection.nextUnreviewed(in: browsePhotos) else { return }
        openPreview(next)
    }

    private func updateSelectedPhotos(_ update: (inout Photo) -> Void) {
        let ids = Set(cullingTargets.map(\.id))
        guard !ids.isEmpty else { return }
        let previousIndex = ids.count == 1 ? browseSelectionIndex : nil
        for index in photos.indices where ids.contains(photos[index].id) {
            update(&photos[index])
        }
        restoreBrowseSelection(at: previousIndex)
    }

    private func toggleKeepMark() {
        guard !safeMode else { return }
        let keep = !cullingTargets.allSatisfy(\.keep)
        updateSelectedPhotos { $0.keep = keep }
    }

    private func resetKeepMarks() {
        guard !safeMode else { return }
        for index in photos.indices where photos[index].keep {
            photos[index].keep = false
        }
        restoreBrowseSelection(at: nil)
    }

    private func markReviewed(_ previewedPhoto: Photo) {
        guard slideshow == nil, reviewSheet == nil, !busy, let index = selectedIndex, !photos[index].isReviewed,
              photos[index].id == previewedPhoto.id, photos[index].fileVersion == previewedPhoto.fileVersion else { return }
        // Keep the open preview in place until the user moves on.
        if sidebarSection == .folder && filter == .unreviewed { retainedUnreviewedSelection = previewedPhoto.id }
        photos[index].isReviewed = true
    }

    private func rate(_ rating: Int?) {
        updateSelectedPhotos { $0.rating = rating }
    }

    private func saveProgress(_ progress: PhotoFolderProgress, showRepeatedError: Bool = false) {
        guard let folder, progress != savedProgress else { return }
        do {
            try AppData.progress.save(progress, for: folder)
            savedProgress = progress
            progressSaveFailed = false
        } catch {
            Logger(subsystem: "local.photoselect.app", category: "FolderProgress")
                .error("Could not save folder progress: \(error.localizedDescription, privacy: .private)")
            if showRepeatedError || (!progressSaveFailed && notice == nil && reviewSheet == nil) {
                notice = Notice(title: "Не удалось сохранить прогресс", message: error.localizedDescription)
                progressSaveFailed = true
            }
        }
    }

    private func closeFolder() {
        guard canCloseFolder else { return }
        if let progress = currentProgress {
            saveProgress(progress, showRepeatedError: true)
            guard progress == savedProgress else { return }
        }
        if isFullScreen { toggleFullScreen() }
        savedProgress = nil
        photos = []
        folder = nil
        includesSubfolders = false
        hasSubfolders = false
        hiddenSubfolderProgress = nil
        collapsedSubfolders.removeAll()
        showsAllRecentFolders = false
        hoveredRecentFolder = nil
        eventGrouping = PhotoEventGrouping()
        restoreFolderView(selection: nil, showsPreview: false)
    }

    private func restoreFolderView(selection: URL?, showsPreview: Bool, goal: StartGoal? = nil) {
        progressSaveFailed = false
        collapsedEventStacks.removeAll()
        previewDetails = nil
        previewRevision += 1
        sidebarSection = .folder
        sidebarExpanded = true
        filter = .all
        searchText = ""
        sortMetadata = [:]
        cleanupScope = .folder
        includeUnreviewed = false
        retainedUnreviewedSelection = nil
        startGoal = goal
        listSelection.select(selection)
        isPreviewOpen = showsPreview
    }

    private func openFolder() {
        chooseFolder(for: nil)
    }

    private func chooseFolder(for goal: StartGoal?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Открыть"
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFolder(url, goal: goal)
    }

    private func openFolder(_ url: URL, goal: StartGoal? = nil) {
        guard !busy, url != folder else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let store = AppData.progress
                let (listing, stored, historyPath) = try await Task.detached(priority: .userInitiated) {
                    (try PhotoFolder.listing(url), Result { try store.load(for: url) },
                     url.resolvingSymlinksInPath().standardizedFileURL.path)
                }.value
                let loaded = listing.photos
                let restored: (photos: [Photo], selection: URL?, showsPreview: Bool)
                switch stored {
                case .success(let progress):
                    restored = progress?.restoring(loaded, in: url) ?? (loaded, nil, false)
                    eventGrouping = progress?.eventGrouping ?? PhotoEventGrouping()
                    savedProgress = PhotoFolderProgress(photos: restored.photos, selection: restored.selection,
                                                        showsPreview: restored.showsPreview, eventGrouping: eventGrouping,
                                                        folder: url, preservingSubfoldersFrom: progress)
                case .failure(let error):
                    restored = (loaded, nil, false)
                    eventGrouping = PhotoEventGrouping()
                    savedProgress = nil
                    notice = Notice(title: "Не удалось загрузить прогресс",
                                    message: "Изменения в этой папке не будут сохраняться. \(error.localizedDescription)")
                }
                photos = restored.photos
                folder = url
                includesSubfolders = false
                hasSubfolders = listing.hasSubfolders
                hiddenSubfolderProgress = nil
                collapsedSubfolders.removeAll()
                recentFolders.record(historyPath)
                saveRecentFolders()
                restoreFolderView(selection: restored.selection, showsPreview: restored.showsPreview, goal: goal)
            } catch {
                notice = Notice(title: "Не удалось открыть папку", message: error.localizedDescription)
            }
        }
    }

    private func setIncludesSubfolders(_ enabled: Bool) {
        guard enabled != includesSubfolders, let folder, !busy, !refreshInProgress,
              reviewSheet == nil, notice == nil else { return }
        if !enabled {
            disableSubfolderBrowsing()
            return
        }
        guard subfolderBrowsingEnabled, hasSubfolders else { return }
        let progress = progressSnapshot
        loading = true
        Task {
            defer { loading = false }
            do {
                let listing = try await Task.detached(priority: .userInitiated) {
                    try PhotoFolder.listing(folder, includingSubfolders: true)
                }.value
                hasSubfolders = listing.hasSubfolders
                guard subfolderBrowsingEnabled, hasSubfolders else { return }
                let restored = progress?.restoring(listing.photos, in: folder).photos ?? listing.photos
                photos = PhotoFolder.updates(from: restored, preserving: photos) ?? photos
                includesSubfolders = true
                hiddenSubfolderProgress = nil
                previewDetails = nil
                previewRevision += 1
                reconcileSearchSelection()
            } catch {
                notice = Notice(title: "Не удалось изменить просмотр подпапок", message: error.localizedDescription)
            }
        }
    }

    private func disableSubfolderBrowsing() {
        guard includesSubfolders else { return }
        hiddenSubfolderProgress = progressSnapshot
        photos = topLevelPhotos
        includesSubfolders = false
        reconcileSearchSelection()
    }

    @MainActor private func refreshAfterRedaction(_ copy: URL) async -> String? {
        guard let folder,
              let relativePath = PhotoFolder.relativePath(of: copy.resolvingSymlinksInPath(),
                                                         in: folder.resolvingSymlinksInPath()),
              includesSubfolders || relativePath == copy.lastPathComponent else { return nil }
        return await refreshFolder(folder, afterRedaction: true)
    }

    @discardableResult @MainActor
    private func refreshFolder(_ url: URL, afterRedaction: Bool = false) async -> String? {
        func sheetAllowsRefresh() -> Bool {
            if afterRedaction, case .redaction? = reviewSheet { return true }
            return !afterRedaction && reviewSheet == nil
        }
        guard !Task.isCancelled, !busy, !refreshInProgress, sheetAllowsRefresh(), notice == nil, folder == url else {
            return nil
        }
        refreshInProgress = true
        defer { refreshInProgress = false }
        let snapshot = photos
        let includesSubfolders = includesSubfolders
        let clock = ContinuousClock()
        let indicatorDeadline = clock.now + .milliseconds(500)

        do {
            let result = await Task.detached(priority: .userInitiated) {
                try PhotoFolder.listing(url, includingSubfolders: includesSubfolders)
            }.result
            if !afterRedaction { try await clock.sleep(until: indicatorDeadline) }
            let listing = try result.get()
            guard !Task.isCancelled, folder == url, !busy, sheetAllowsRefresh(), notice == nil else { return nil }
            // A file operation may finish while the read is in flight; don't apply an older listing.
            guard PhotoFolder.hasSameFiles(photos, as: snapshot) else { return nil }
            hasSubfolders = listing.hasSubfolders
            defer { if !hasSubfolders { disableSubfolderBrowsing() } }
            guard let updated = PhotoFolder.updates(from: listing.photos, preserving: photos) else { return nil }

            let previousIndex = browseSelectionIndex
            let selectedPhoto = selectedIndex.map { photos[$0] }
            if listSelection.ids.count > 1 {
                let versions = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0.fileVersion) })
                listSelection.reconcile(in: updated.filter { versions[$0.id] == $0.fileVersion }.map(\.id))
            }
            photos = updated
            restoreBrowseSelection(at: selectedPhoto?.id == selection ? previousIndex : nil)
            if let selectedPhoto, selectedPhoto.id == selection, let index = selectedIndex,
               selectedPhoto.fileVersion != photos[index].fileVersion {
                previewDetails = nil
                previewRevision += 1
            }
        } catch {
            guard !Task.isCancelled, folder == url else { return nil }
            if afterRedaction { return error.localizedDescription }
            if reviewSheet == nil, notice == nil {
                notice = Notice(title: "Не удалось обновить папку", message: error.localizedDescription)
            } else {
                Logger(subsystem: "local.photoselect.app", category: "FolderRefresh")
                    .error("Could not refresh the folder: \(error.localizedDescription, privacy: .private)")
            }
        }
        return nil
    }

    private func review() {
        guard !safeMode else { return }
        let batch = candidates
        guard !batch.isEmpty, activeRule != .unmarked || keptCount > 0 else { return }
        let challenge = SelectionCleanupChallenge(photoCount: batch.count, enabled: cleanupProtectionEnabled,
                                                  threshold: cleanupProtectionThreshold)
        reviewSheet = .cleanup(CleanupPlan(photos: batch, rule: activeRule, scope: cleanupScopeDescription,
                                           includingUnreviewed: includeUnreviewed), challenge: challenge)
    }

    private var cleanupScopeDescription: String {
        guard cleanupScope == .currentSection else { return "Область: \(folderScope), независимо от фильтра и поиска." }
        let searchDescription = searching ? " · поиск «\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))»" : ""
        if sidebarSection == .favorites {
            return "Область: избранное · \(folderScope)\(searchDescription)."
        }
        let title: String
        if case .ratingRange(let range) = filter {
            title = "\(range.lowerBound)–\(range.upperBound) ★"
        } else {
            title = filterTitle(filter)
        }
        return "Область: \(folderScope) · фильтр «\(title)»\(searchDescription)."
    }

    private func reviewSelectedPhotos() -> Bool {
        reviewPhotos(selectedPhotos)
    }

    private func reviewPhotos(_ targets: [Photo]) -> Bool {
        guard !safeMode, !busy, reviewSheet == nil, notice == nil else { return false }
        guard let first = targets.first else { return false }
        if targets.count == 1 {
            reviewSheet = .cleanup(CleanupPlan(singlePhoto: first))
        } else {
            let challenge = SelectionCleanupChallenge(photoCount: targets.count, enabled: cleanupProtectionEnabled,
                                                      threshold: cleanupProtectionThreshold)
            reviewSheet = .cleanup(CleanupPlan(selectedPhotos: targets), challenge: challenge)
        }
        return true
    }

    private func rotateSelectedPhoto(_ direction: PhotoRotation) {
        guard !busy, let index = selectedIndex else { return }
        if !savesRotation {
            photos[index].rotatePreview(direction)
            return
        }
        guard beginFileWrite(allowInSafeMode: true) else { return }
        let photo = photos[index]
        rotating = true
        Task {
            defer { rotating = false; fileWriteInProgress = false }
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

    private func prepareSimilarSearch() {
        let snapshot = photos
        runScan("Анализируем похожесть снимков…") {
            try PhotoMatches.prepareSimilarSearch(snapshot)
        } review: { .similarSearch($0) }
    }

    private func scanIntegrity() {
        let snapshot = photos
        runScan("Проверяем целостность снимков…") {
            try PhotoIntegrity.scan(snapshot)
        } review: { .integrity($0) }
    }

    private func prepareRename() {
        guard !safeMode, !busy, let folder else { return }
        let snapshot = topLevelPhotos
        guard !snapshot.isEmpty else { return }
        runScan("Читаем метаданные…", failureTitle: "Не удалось подготовить переименование") {
            try PhotoRenameFolder(folder: folder, photos: snapshot)
        } review: { .rename($0) }
    }

    private func confirmRename(_ plan: PhotoRenamePlan) {
        reviewSheet = nil
        guard beginFileWrite() else { return }
        renaming = true
        Task {
            defer { renaming = false; fileWriteInProgress = false }
            let result = await Task.detached(priority: .userInitiated) { plan.apply() }.value
            if !result.renamed.isEmpty {
                photos = photos.map { result.renamed[$0.id] ?? $0 }
                    .sorted(by: PhotoFolder.namePrecedes)
                remapFavoritesAndSelection(result.renamed.mapValues(\.id))
                changePhotoTags { $0.remap(result.renamed.mapValues(\.id)) }
                previewDetails = nil
                previewRevision += 1
            }
            let warning = recordMoves(result.moves, operation: .rename)
            reportBatch(summary: "Переименовано: \(result.renamed.count)." + warning.journalSuffix, failures: result.failures,
                        successTitle: "Переименование завершено", failureTitle: "Не все фото удалось переименовать")
        }
    }

    private func showJournal() {
        guard !busy, reviewSheet == nil else { return }
        if fileJournal == nil {
            do {
                fileJournal = try AppData.journal.load()
                journalIssue = nil
            } catch {
                journalIssue = "Не удалось открыть журнал: \(error.localizedDescription)"
            }
        }
        journalRefreshIssue = nil
        reviewSheet = .journal
    }

    private func saveJournal(_ journal: PhotoFileJournal) -> String? {
        fileJournal = journal
        do {
            try AppData.journal.save(journal)
            journalIssue = nil
        } catch {
            journalIssue = "Не удалось сохранить журнал на диск: \(error.localizedDescription)"
        }
        return journalIssue
    }

    private func recordMoves(_ moves: [PhotoFileMove], operation: PhotoFileJournal.Operation) -> String? {
        guard let journal = PhotoFileJournal(operation: operation, moves: moves) else { return nil }
        let issue = saveJournal(journal)
        let untrackedCount = moves.filter { !$0.canAttemptRestore }.count
        guard untrackedCount > 0 else { return issue }
        let warning = "Нет данных для восстановления файлов: \(untrackedCount). Подробности — в журнале."
        return warning + issue.journalSuffix
    }

    private func restoreJournal() {
        guard !busy, let journal = fileJournal, journal.moves.contains(where: \.canAttemptRestore),
              beginFileWrite() else { return }
        restoringFiles = true
        journalRefreshIssue = nil
        let openFolder = folder
        let includesSubfolders = includesSubfolders
        Task {
            defer { restoringFiles = false; fileWriteInProgress = false }
            let (updated, restored) = await Task.detached(priority: .userInitiated) {
                var updated = journal
                let restored = updated.restore()
                return (updated, restored)
            }.value
            _ = saveJournal(updated)
            guard !restored.isEmpty else { return }

            let previousIndex = browseSelectionIndex
            changePhotoTags { catalog in
                catalog.remap(Dictionary(uniqueKeysWithValues: restored.compactMap { move in
                    move.destination.map { ($0, move.original) }
                }))
            }
            let renames = journal.operation == .rename ? restored : []
            let replacements = Dictionary(uniqueKeysWithValues: renames.compactMap { move in
                move.destination.map { ($0, move.original) }
            })
            do {
                guard let openFolder else {
                    if !replacements.isEmpty { remapFavoritesAndSelection(replacements) }
                    return
                }
                let listing = try await Task.detached(priority: .userInitiated) {
                    try PhotoFolder.listing(openFolder, includingSubfolders: includesSubfolders)
                }.value
                hasSubfolders = listing.hasSubfolders
                defer { if !hasSubfolders { disableSubfolderBrowsing() } }
                var loaded = listing.photos
                if !renames.isEmpty {
                    let sources = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
                    let movesByOriginal = Dictionary(uniqueKeysWithValues: renames.map { ($0.original, $0) })
                    for index in loaded.indices {
                        guard let move = movesByOriginal[loaded[index].id], let destination = move.destination,
                              let source = sources[destination], move.matchesDestination(source) else { continue }
                        loaded[index].copyReview(from: source)
                    }
                    remapFavoritesAndSelection(replacements)
                }
                if let updated = PhotoFolder.updates(from: loaded, preserving: photos) {
                    photos = updated
                    previewDetails = nil
                    previewRevision += 1
                    restoreBrowseSelection(at: previousIndex)
                }
            } catch {
                journalRefreshIssue = "Файлы восстановлены, но не удалось обновить открытую папку: \(error.localizedDescription)"
            }
        }
    }

    private func remapFavoritesAndSelection(_ replacements: [URL: URL]) {
        var updatedFavorites = favoritePaths
        for (old, new) in replacements {
            updatedFavorites.remove(old.path)
            if favoritePaths.contains(old.path) {
                updatedFavorites.insert(new.path)
            } else {
                updatedFavorites.remove(new.path)
            }
        }
        saveFavorites(updatedFavorites)
        if let selection, let replacement = replacements[selection] {
            if retainedUnreviewedSelection == selection { retainedUnreviewedSelection = replacement }
            previewDetails = nil
        }
        listSelection.remap(replacements)
    }

    private func prepareConversion(only photoID: URL? = nil, from targets: [Photo]? = nil) {
        guard !safeMode, !busy, let folder else { return }
        let source: [Photo]
        let destination: URL
        if let photoID {
            guard let photo = photos.first(where: { $0.id == photoID }) else { return }
            source = [photo]
            destination = photo.url.deletingLastPathComponent()
        } else if let targets {
            guard let first = targets.first else { return }
            destination = first.url.deletingLastPathComponent()
            guard targets.allSatisfy({ $0.url.deletingLastPathComponent() == destination }) else { return }
            source = targets
        } else {
            source = topLevelPhotos
            destination = folder
        }
        let conversion = HEICConversion(folder: destination, photos: source, only: photoID)
        guard conversion.count > 0 else { return }
        reviewSheet = .convert(conversion)
    }

    private func confirmConversion(_ conversion: HEICConversion, keepingOriginals: Bool) {
        reviewSheet = nil
        guard beginFileWrite() else { return }
        converting = true
        Task {
            defer { converting = false; fileWriteInProgress = false }
            do {
                let previousIndex = browseSelectionIndex
                let result = try await Task.detached(priority: .userInitiated) {
                    try conversion.apply(keepingOriginals: keepingOriginals)
                }.value
                photos.removeAll { result.replacements[$0.id] != nil }
                photos.append(contentsOf: result.copies)
                photos.sort(by: PhotoFolder.namePrecedes)
                remapFavoritesAndSelection(result.replacements)
                changePhotoTags { $0.remap(result.replacements) }
                restoreBrowseSelection(at: previousIndex)
                var summary = "Создано копий JPEG: \(result.copies.count)."
                if !keepingOriginals { summary += " Оригиналов в Корзине: \(result.replacements.count)." }
                summary += recordMoves(result.moves, operation: .trash).journalSuffix
                reportBatch(summary: summary, failures: result.failures,
                            successTitle: "Конвертация завершена", failureTitle: "При конвертации возникли ошибки")
            } catch {
                notice = Notice(title: "Не удалось начать конвертацию", message: error.localizedDescription)
            }
        }
    }

    private func reportBatch(summary: String, failures: [String], successTitle: String, failureTitle: String) {
        if failures.isEmpty {
            notice = Notice(title: successTitle, message: summary)
        } else {
            let remainder = failures.count - 5
            var lines = [summary] + Array(failures.prefix(5))
            if remainder > 0 { lines.append("Ещё ошибок: \(remainder).") }
            notice = Notice(title: failureTitle, message: lines.joined(separator: "\n"))
        }
    }

    private func removeMetadata(_ targets: [Photo]) {
        reviewSheet = nil
        guard !busy, !refreshInProgress, !targets.isEmpty, beginFileWrite() else { return }
        removingMetadata = true
        Task {
            defer { removingMetadata = false; fileWriteInProgress = false }
            let result = await Task.detached(priority: .userInitiated) {
                PhotoMetadataRemoval.apply(targets)
            }.value
            if !result.updated.isEmpty {
                photos = photos.map { result.updated[$0.id] ?? $0 }
                previewDetails = nil
                previewRevision += 1
            }
            reportBatch(summary: "Файлов без метаданных: \(result.updated.count).",
                        failures: result.failures, successTitle: "Метаданные удалены",
                        failureTitle: "Не все файлы удалось обработать")
        }
    }

    private func exportPhotos(_ targets: [Photo], options: PhotoExportOptions) {
        guard !busy, !targets.isEmpty, beginFileWrite() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Экспортировать"
        panel.message = "Выберите папку для экспортируемых снимков."
        panel.directoryURL = folder?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destination = panel.url else {
            fileWriteInProgress = false
            return
        }
        reviewSheet = nil
        exporting = true
        Task {
            defer { exporting = false; fileWriteInProgress = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try PhotoCopies.export(targets, to: destination, options: options)
                }.value
                reportBatch(summary: "Экспортировано снимков: \(result.copies.count).",
                            failures: result.failures, successTitle: "Экспорт завершён",
                            failureTitle: "При экспорте возникли ошибки")
            } catch {
                notice = Notice(title: "Не удалось экспортировать снимки", message: error.localizedDescription)
            }
        }
    }

    private func queueResize(_ request: PendingResize) {
        reviewSheet = nil
        guard beginFileWrite() else { return }
        pendingResize = request
        resizing = true
    }

    private func startPendingResize() {
        guard let request = pendingResize else { return }
        pendingResize = nil
        Task {
            defer { resizing = false; fileWriteInProgress = false }
            switch request {
            case .single(let resize, let options, let keepingOriginal):
                await createResizedCopy(resize, options: options, keepingOriginal: keepingOriginal)
            case .batch(let targets, let preset, let keepingOriginals):
                let result = await Task.detached(priority: .userInitiated) {
                    PhotoCopies.compress(targets, using: preset)
                }.value
                photos.append(contentsOf: result.copies)
                photos.sort(by: PhotoFolder.namePrecedes)
                let summary = "Создано уменьшенных копий: \(result.copies.count). Оригиналы сохранены."
                guard !result.copies.isEmpty else {
                    reportBatch(summary: summary, failures: result.failures, successTitle: "Сжатие завершено",
                                failureTitle: "Не все фото удалось сжать")
                    return
                }
                let before = PhotoStorageSummary(photos: result.sources).sizeDescription
                let after = PhotoStorageSummary(photos: result.copies).sizeDescription
                reviewSheet = .resizeComparison(result, summary: "\(summary)\nРазмер этих файлов: \(before) → \(after).",
                                                keepingOriginals: keepingOriginals, singleResize: false)
            }
        }
    }

    private func prepareResize(_ photo: Photo) {
        guard !safeMode, !busy else { return }
        runScan("Читаем разрешение снимка…", failureTitle: "Не удалось открыть снимок для изменения разрешения") {
            try PhotoResize(photo: photo)
        } review: { .resize($0) }
    }

    private func createResizedCopy(_ resize: PhotoResize, options: PhotoResize.Options, keepingOriginal: Bool) async {
        do {
            let previousIndex = browseSelectionIndex
            let result = try await Task.detached(priority: .userInitiated) {
                try PhotoCopies.resize(resize, using: options, requiresSavings: !keepingOriginal)
            }.value
            photos.append(contentsOf: result.copies)
            photos.sort(by: PhotoFolder.namePrecedes)
            if keepingOriginal, sidebarSection == .folder, let copy = result.copies.first,
               filter.includes(copy, tagIDs: tagIDsForFilter(on: copy)) {
                listSelection.select(copy.id)
            }
            restoreBrowseSelection(at: previousIndex)

            var summary = "Копия сохранена рядом с оригиналом."
            if let target = resize.targetSize(for: options) {
                let original = resize.original
                summary += "\nРазрешение: \(original.width) × \(original.height) → \(target.width) × \(target.height) пикселей."
            }
            reviewSheet = .resizeComparison(result, summary: summary, keepingOriginals: keepingOriginal, singleResize: true)
        } catch {
            notice = Notice(title: "Не удалось изменить разрешение", message: error.localizedDescription)
        }
    }

    private func seriesQualityAction(for targets: [Photo]) -> some View {
        Button("Лучший кадр серии…") {
            guard targets.count >= 2, !busy, !refreshInProgress else { return }
            runScan("Анализируем резкость, экспозицию и смаз…", failureTitle: "Не удалось оценить кадры") {
                try PhotoSeriesQuality.analyze(targets)
            } review: { .seriesQuality($0) }
        }
        .disabled(targets.count < 2 || safeMode || busy || refreshInProgress)
    }

    private func runScan<Result: Sendable>(
        _ title: String,
        failureTitle: String = "Не удалось завершить поиск",
        work: @escaping @Sendable () throws -> Result,
        review: @escaping (Result) -> ReviewSheet
    ) {
        guard !safeMode else { return }
        let task = Task.detached(priority: .userInitiated, operation: work)
        scanActivity = ScanActivity(title: title, cancel: { task.cancel() })
        Task {
            defer { scanActivity = nil }
            do {
                let result = try await task.value
                if !task.isCancelled, !safeMode { reviewSheet = review(result) }
            } catch is CancellationError {
                return
            } catch {
                if !task.isCancelled { notice = Notice(title: failureTitle, message: error.localizedDescription) }
            }
        }
    }

    private func confirm(_ plan: CleanupPlan, destination: PhotoRemovalDestination) {
        reviewSheet = nil
        Task {
            guard let result = await clean(plan, destination: destination) else { return }
            if !result.failures.isEmpty {
                notice = Notice(title: "Не все фото удалось переместить",
                                message: result.failureMessage + result.journalWarning.journalSuffix)
            } else if !plan.isSinglePhoto || result.journalWarning != nil {
                notice = Notice(title: "Фото перемещены", message: result.movedDescription + result.journalWarning.journalSuffix)
            }
        }
    }

    private func beginFileWrite(allowInSafeMode: Bool = false) -> Bool {
        if safeMode && !allowInSafeMode {
            notice = Notice(title: "Безопасный режим", message: "Эта операция с файлами недоступна.")
            return false
        }
        if fileWriteInProgress {
            notice = Notice(title: "Дождитесь завершения операции", message: "Приложение уже выполняет операцию с файлами.")
            return false
        }
        fileWriteInProgress = true
        return true
    }

    private func clean(_ plan: CleanupPlan, destination: PhotoRemovalDestination) async -> CleanupResult? {
        guard beginFileWrite() else { return nil }
        cleaning = true
        defer { cleaning = false; fileWriteInProgress = false }
        let (moves, failures) = await Task.detached(priority: .userInitiated) {
            var moves: [PhotoFileMove] = []
            var failures: [String] = []
            for batch in plan.batches where !batch.photos.isEmpty {
                let result = batch.move(to: destination)
                moves.append(contentsOf: result.moves)
                failures.append(contentsOf: result.failures)
            }
            return (moves, failures)
        }.value
        let operation: PhotoFileJournal.Operation = switch destination {
        case .trash: .trash
        case .folder: .moveToFolder
        }
        let warning = recordMoves(moves, operation: operation)
        let moved = Set(moves.map(\.original))
        let result = CleanupResult(moved: moved, failures: failures,
                                   summary: PhotoStorageSummary(photos: plan.photos, including: moved),
                                   destination: destination, journalWarning: warning)
        let previousIndex = listSelection.ids.count <= 1 ? browseSelectionIndex : nil
        var tagCopies: [(original: URL, copy: URL)] = []
        if plan.replacementFailures != nil {
            let replacements = plan.batches.compactMap { batch -> (original: URL, copy: URL)? in
                guard let original = batch.photos.first, result.moved.contains(original.id),
                      let copy = batch.retained.first else { return nil }
                return (original.id, copy.id)
            }
            let originalsByCopy = Dictionary(uniqueKeysWithValues: replacements.map { ($0.copy, $0.original) })
            let originals = Dictionary(uniqueKeysWithValues: photos.filter { result.moved.contains($0.id) }.map { ($0.id, $0) })
            for index in photos.indices {
                if let originalID = originalsByCopy[photos[index].id], let original = originals[originalID] {
                    photos[index].copyReview(from: original)
                }
            }
            remapFavoritesAndSelection(Dictionary(uniqueKeysWithValues: replacements.map { ($0.original, $0.copy) }))
            tagCopies = replacements
        }
        changePhotoTags { catalog in
            for pair in tagCopies { catalog.copyAssignments(from: pair.original, to: pair.copy) }
            let destinations = Dictionary(uniqueKeysWithValues: moves.compactMap { move in
                move.destination.map { (move.original, $0) }
            })
            catalog.remap(destinations, removing: moved.subtracting(destinations.keys))
        }
        photos.removeAll { result.moved.contains($0.id) }
        saveFavorites(favoritePaths.subtracting(result.moved.map(\.path)))
        restoreBrowseSelection(at: previousIndex)
        return result
    }
}

private enum PendingResize {
    case single(PhotoResize, PhotoResize.Options, keepingOriginal: Bool)
    case batch([Photo], PhotoResize.Preset, keepingOriginals: Bool)
}

private enum ReviewSheet: Identifiable {
    case cleanup(CleanupPlan, challenge: SelectionCleanupChallenge? = nil)
    case matches(MatchKind, MatchResult)
    case similarSearch(SimilarPhotoSearch)
    case seriesQuality(PhotoSeriesQuality)
    case integrity(IntegrityResult)
    case info(Photo)
    case slideshowSetup
    case photoTags
    case removeMetadata([Photo])
    case redaction(Photo)
    case export([Photo], scope: PhotoExportSheet.Scope)
    case rename(PhotoRenameFolder)
    case journal
    case convert(HEICConversion)
    case resize(PhotoResize)
    case compress([Photo], scope: PhotoCompressionSheet.Scope)
    case resizeComparison(PhotoCopies, summary: String, keepingOriginals: Bool, singleResize: Bool)

    var id: String {
        switch self {
        case .cleanup: return "cleanup"
        case .matches(let kind, _): return kind.rawValue
        case .similarSearch: return "similarSearch"
        case .integrity: return "integrity"
        case .info: return "info"
        case .slideshowSetup: return "slideshowSetup"
        case .photoTags: return "photoTags"
        case .removeMetadata: return "removeMetadata"
        case .redaction: return "redaction"
        case .export: return "export"
        case .rename: return "rename"
        case .journal: return "journal"
        case .convert: return "convert"
        case .resize: return "resize"
        case .compress: return "compress"
        case .resizeComparison: return "resizeComparison"
        case .seriesQuality: return "seriesQuality"
        }
    }
}

struct CleanupPlan: Sendable {
    private(set) var batches: [TrashBatch]
    let explanation: String
    private(set) var isSinglePhoto = false
    private(set) var replacementFailures: [String]?
    var photos: [Photo] { batches.flatMap(\.photos) }

    func excludingFavorites(_ paths: Set<String>) -> Self {
        guard !isSinglePhoto else { return self }
        var plan = self
        plan.batches = batches.map { $0.excludingFavorites(paths) }
        return plan
    }

    init(photos: [Photo], rule: CleanupRule, scope: String, includingUnreviewed: Bool) {
        batches = [TrashBatch(photos: photos)]
        let details: String
        switch rule {
        case .unmarked:
            details = includingUnreviewed
                ? "В списке фото без отметки «Оставить», включая непросмотренные."
                : "В списке только просмотренные фото без отметки «Оставить»."
        case .ratedAtMost(let threshold):
            details = "В список вошли фото с оценкой не выше \(threshold) ★. Фото без оценок и фото с отметкой «Оставить» не затрагиваются."
        }
        explanation = "\(scope)\n\(details)"
    }

    init(singlePhoto photo: Photo) {
        batches = [TrashBatch(photos: [photo])]
        isSinglePhoto = true
        explanation = photo.keep
            ? "Снимок отмечен «Оставить». При подтверждении будет перемещён только этот снимок."
            : "Будет перемещён только текущий снимок."
    }

    init(selectedPhotos photos: [Photo]) {
        batches = [TrashBatch(photos: photos)]
        explanation = photos.contains(where: \.keep)
            ? "Будут перемещены только выбранные фото. Отметка «Оставить» не защищает при явном удалении."
            : "Будут перемещены только выбранные фото."
    }

    init(replacing result: PhotoCopies, summary: String, singlePhoto: Bool) {
        batches = result.replacementBatches
        replacementFailures = result.failures
        isSinglePhoto = singlePhoto
        explanation = "\(summary)\nПри замене оригиналы из списка попадут в Корзину. Копии сохранятся в любом случае."
    }

    init(matchGroup batch: TrashBatch) {
        batches = [batch]
        explanation = "Проверьте неотмеченные снимки текущей группы."
    }

    init(suspectPhotos: [Photo]) {
        batches = [TrashBatch(photos: suspectPhotos)]
        explanation = "В списке только подозрительные снимки, которые вы вручную отметили для переноса."
    }
}

struct CleanupResult: Sendable {
    let moved: Set<URL>
    let failures: [String]
    let summary: PhotoStorageSummary
    let destination: PhotoRemovalDestination
    let journalWarning: String?

    var movedDescription: String {
        "Перемещено: \(summary.count) · \(summary.sizeDescription).\n\(destination.locationDescription)"
    }

    var failureMessage: String {
        let details = failures.prefix(5).joined(separator: "\n")
        return "\(movedDescription)\nНе перемещено: \(failures.count).\n\n\(details)"
    }
}

private extension Optional where Wrapped == String {
    var journalSuffix: String { map { "\n\n\($0)" } ?? "" }
}

extension PhotoRemovalDestination {
    var actionTitle: String {
        switch self {
        case .trash: "В Корзину"
        case .folder: "Переместить в папку"
        }
    }

    var locationDescription: String {
        switch self {
        case .trash: "Куда: Корзина macOS"
        case .folder(let folder): "Куда: \(folder.path)"
        }
    }
}

extension PhotoStorageSummary {
    var sizeDescription: String {
        if count > 0 && unknownSizeCount == count { return "размер неизвестен" }
        let size = Self.formattedSize(bytes: bytes)
        if unknownSizeCount > 0 {
            return "\(size) по известным размерам; без размера: \(unknownSizeCount)"
        }
        return size
    }

    static func formattedSize(bytes: Decimal) -> String {
        let inMegabytes = bytes >= 1_000_000
        let value = bytes / (inMegabytes ? 1_000_000 : 1_000)
        let minimum = Decimal(1) / 100
        let belowMinimum = value > 0 && value < minimum
        let amount = (belowMinimum ? minimum : value).formatted(.number.precision(.fractionLength(0...2)))
        return "\(belowMinimum ? "< " : "")\(amount) \(inMegabytes ? "МБ" : "КБ")"
    }

    static let trashNote = "Перенос в Корзину не освобождает место; указаны размеры файлов, а не объём освобождённого места."
}

struct CleanupSheet: View {
    let plan: CleanupPlan
    let destination: PhotoRemovalDestination
    let favoritePaths: Set<String>
    var challenge: SelectionCleanupChallenge?
    var previouslyMoved: PhotoStorageSummary?
    var cancelTitle = "Отмена"
    let onConfirm: (CleanupPlan, PhotoRemovalDestination) -> Void
    let onCancel: () -> Void
    @State private var protectFavorites = true
    @State private var answer = ""
    @State private var confirmed = false

    private func canConfirm(photoCount: Int, challenge: SelectionCleanupChallenge?) -> Bool {
        !confirmed && photoCount > 0 && (challenge?.accepts(answer) ?? true)
    }

    private func confirm(_ finalPlan: CleanupPlan, destination: PhotoRemovalDestination,
                         challenge: SelectionCleanupChallenge?) {
        guard canConfirm(photoCount: finalPlan.photos.count, challenge: challenge) else { return }
        confirmed = true
        onConfirm(finalPlan, destination)
    }

    var body: some View {
        let isReplacingOriginals = plan.replacementFailures != nil
        let target: PhotoRemovalDestination = isReplacingOriginals ? .trash : destination
        let replacementTitle = plan.isSinglePhoto ? "Заменить оригинал копией?" : "Заменить оригиналы уменьшенными копиями?"
        let showSourceFolders = Set(plan.photos.map { $0.url.deletingLastPathComponent() }).count > 1
        VStack(alignment: .leading, spacing: 14) {
            Text(isReplacingOriginals ? replacementTitle : "Переместить фото?")
                .font(.title2.bold())
            Text(plan.explanation)
            let protectedPlan = plan.excludingFavorites(favoritePaths)
            let finalPlan = protectFavorites ? protectedPlan : plan
            let summary = PhotoStorageSummary(photos: finalPlan.photos)
            let favoriteCount = plan.photos.count - protectedPlan.photos.count
            let activeChallenge = challenge.flatMap { $0.isRequired(forPhotoCount: summary.count) ? $0 : nil }
            let confirmAction = { confirm(finalPlan, destination: target, challenge: activeChallenge) }
            if favoriteCount > 0 {
                FavoriteProtectionToggle(isOn: Binding(get: { protectFavorites }, set: {
                    answer = ""
                    protectFavorites = $0
                }), favoriteCount: favoriteCount)
            }
            Text("К переносу: \(summary.count) · \(summary.sizeDescription)").fontWeight(.semibold)
            let retainedCount = plan.batches.flatMap(\.retained).count
            if let failures = plan.replacementFailures {
                if !failures.isEmpty {
                    DisclosureGroup("Не удалось уменьшить: \(failures.count)") {
                        Text(failures.prefix(5).joined(separator: "\n"))
                        if failures.count > 5 { Text("Ещё: \(failures.count - 5).") }
                    }
                    .foregroundStyle(.secondary)
                }
            } else if retainedCount > 0 {
                Text("В группе останется фото: \(retainedCount + (protectFavorites ? favoriteCount : 0)).")
                    .foregroundStyle(.secondary)
            }
            if let previouslyMoved, previouslyMoved.count > 0 {
                Text("Уже перемещено в этом разборе: \(previouslyMoved.count) · \(previouslyMoved.sizeDescription)")
            }
            Text(target.locationDescription)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(target.locationDescription)
                .foregroundStyle(.secondary)
            if case .trash = target {
                Text(PhotoStorageSummary.trashNote).foregroundStyle(.secondary)
            }
            List(finalPlan.photos) { photo in
                HStack(spacing: 10) {
                    PhotoThumbnail(url: photo.url, width: 88, height: 66, quarterTurns: photo.previewQuarterTurns)
                        .id(photo.fileVersion)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(photo.name)
                        if showSourceFolders {
                            Text(photo.url.deletingLastPathComponent().path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo.url.path)
                    Spacer()
                    if let rating = photo.rating { Text("\(rating) ★").foregroundStyle(.secondary) }
                }
            }
            .frame(minHeight: 220)
            if let challenge = activeChallenge {
                LabeledContent("Решите пример: \(challenge.left) + \(challenge.right) =") {
                    TextField("Ответ", text: $answer)
                        .frame(width: 80)
                        .accessibilityLabel("Ответ на пример: \(challenge.left) плюс \(challenge.right)")
                        .onSubmit(confirmAction)
                }
            }
            HStack {
                Spacer()
                let keepTitle = plan.isSinglePhoto ? "Оставить оригинал" : "Оставить оригиналы"
                let replaceTitle = plan.isSinglePhoto ? "Заменить оригинал" : "Заменить оригиналы"
                Button(isReplacingOriginals ? keepTitle : cancelTitle, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(isReplacingOriginals ? replaceTitle : target.actionTitle, role: .destructive, action: confirmAction)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm(photoCount: summary.count, challenge: activeChallenge))
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

struct FavoriteProtectionToggle: View {
    @Binding var isOn: Bool
    let favoriteCount: Int

    var body: some View {
        Toggle("Защитить избранное", isOn: $isOn)
        if isOn {
            Text("Исключено избранных фото: \(favoriteCount)")
                .foregroundStyle(.secondary)
        }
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
    var usesViewingBackground = true
    var favoriteButton: PhotoFavoriteButton? = nil
    var onRotate: ((PhotoRotation) -> Void)? = nil
    var onInfo: (() -> Void)? = nil
    var onRevealInFinder: (() -> Void)? = nil
    var onSlideshow: (() -> Void)? = nil
    var onFullScreen: (() -> Void)? = nil
    var removeButton: PhotoRemoveButton? = nil
    var onDetails: ((PhotoPreviewMetadata?) -> Void)? = nil
    var onDisplayed: (() -> Void)? = nil
    var comparisonCamera: Binding<PhotoComparisonCamera>? = nil
    var onPhotoClick: (() -> Void)? = nil
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let image {
                    Group {
                        if let comparisonCamera {
                            PhotoComparisonViewport(image: image, name: photo.name, camera: comparisonCamera)
                        } else if allowsZoom {
                            ZoomablePhoto(image: image, name: photo.name, showsControls: showsZoomControls,
                                          usesViewingBackground: usesViewingBackground,
                                          favoriteButton: favoriteButton, onRotate: onRotate,
                                          onInfo: onInfo, onRevealInFinder: onRevealInFinder,
                                          onSlideshow: onSlideshow, onFullScreen: onFullScreen,
                                          removeButton: removeButton, onPhotoClick: onPhotoClick)
                        } else {
                            Image(decorative: image, scale: 1, orientation: .up)
                                .resizable()
                                .scaledToFit()
                                .accessibilityLabel(photo.name)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .photoViewingBackground(enabledForViewport: usesViewingBackground)
                        }
                    }
                    .onAppear { onDisplayed?() }
                } else if failed {
                    VStack(spacing: 8) {
                        Text("Не удалось показать фото").foregroundStyle(.secondary)
                            .frame(maxHeight: .infinity)
                        if favoriteButton != nil || onInfo != nil || onRevealInFinder != nil || removeButton != nil {
                            HStack {
                                if let favoriteButton { favoriteButton }
                                if let onInfo { PhotoInfoButton(action: onInfo) }
                                if let onRevealInFinder { PhotoFinderButton(action: onRevealInFinder) }
                                if let removeButton { removeButton }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsName { Text(photo.name).lineLimit(1).truncationMode(.middle) }
        }
        .padding(showsName ? 16 : 0)
        .task(id: photo.previewQuarterTurns) {
            let result = await Self.load(photo, maxPixels: maxPixels, readsDetails: onDetails != nil)
            guard !Task.isCancelled else { return }
            image = result.image
            failed = result.image == nil
            onDetails?(result.metadata)
        }
    }

    static func load(_ photo: Photo, maxPixels: Int, readsDetails: Bool = false) async
        -> (image: CGImage?, metadata: PhotoPreviewMetadata?) {
        await Task.detached(priority: .userInitiated) { () -> (image: CGImage?, metadata: PhotoPreviewMetadata?) in
            guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil) else { return (nil, nil) }
            let metadata = readsDetails ? PhotoPreviewMetadata(source: source) : nil
            let image = decodePhotoThumbnail(from: source, at: 0, maxPixels: maxPixels,
                                             quarterTurns: photo.previewQuarterTurns)
            return (image, metadata)
        }.value
    }
}

struct PhotoPreviewMetadata: Sendable {
    let resolution: String?
    let cameraModel: String?
    let captureDate: String?
    let focalLength: Double?

    init?(source: CGImageSource) {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        resolution = Self.resolution(in: properties)
        let primaryIndex = CGImageSourceGetPrimaryImageIndex(source)
        let primary = primaryIndex == 0 ? properties
            : CGImageSourceCopyPropertiesAtIndex(source, primaryIndex, nil) as? [String: Any]
        cameraModel = primary.flatMap(PhotoMetadata.cameraModel(in:))
        captureDate = primary.flatMap(PhotoMetadata.captureDate(in:))
            .map { $0.formatted(Date.FormatStyle(date: .numeric, time: .omitted, timeZone: .gmt)) }
        focalLength = primary.flatMap(PhotoMetadata.focalLength(in:))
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
