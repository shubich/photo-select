import AppKit
import ImageIO
import PhotoSelection
import SwiftUI

@main
struct PhotoSelectApp: App {
    var body: some Scene {
        Window("Фотоотбор", id: "main") {
            ContentView()
                .frame(minWidth: 760, minHeight: 500)
        }
        .defaultSize(width: 1050, height: 700)
    }
}

private struct ContentView: View {
    private enum CleanupMode: Hashable { case unmarked, rating }

    @State private var folder: URL?
    @State private var photos: [Photo] = []
    @State private var selection: URL?
    @State private var mode: CleanupMode = .unmarked
    @State private var threshold = 2
    @State private var plan: CleanupPlan?
    @State private var notice: Notice?
    @State private var loading = false
    @State private var cleaning = false

    private var selectedIndex: Int? { photos.firstIndex { $0.id == selection } }
    private var activeRule: CleanupRule { mode == .unmarked ? .unmarked : .ratedAtMost(threshold) }
    private var candidates: [Photo] { activeRule.candidates(in: photos) }
    private var keptCount: Int { photos.filter(\.keep).count }
    private var busy: Bool { loading || cleaning }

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
        .sheet(item: $plan) { plan in
            CleanupSheet(plan: plan, onConfirm: {
                self.plan = nil
                clean(plan)
            }, onCancel: { self.plan = nil })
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
        if busy {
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
        plan = CleanupPlan(photos: batch, rule: activeRule)
    }

    private func clean(_ plan: CleanupPlan) {
        cleaning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                var moved = Set<URL>()
                var failures: [String] = []
                for photo in plan.photos {
                    do {
                        try photo.moveToTrash()
                        moved.insert(photo.id)
                    } catch {
                        failures.append("\(photo.name): \(error.localizedDescription)")
                    }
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

private struct CleanupPlan: Identifiable, Sendable {
    let id = UUID()
    let photos: [Photo]
    let rule: CleanupRule

    var explanation: String {
        switch rule {
        case .unmarked:
            return "В список вошли все фото без отметки «Оставить», в том числе те, которые вы могли ещё не просмотреть."
        case .ratedAtMost(let threshold):
            return "В список вошли фото с оценкой не выше \(threshold) ★. Фото без оценок и фото с отметкой «Оставить» не затрагиваются."
        }
    }
}

private struct CleanupSheet: View {
    let plan: CleanupPlan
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
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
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

private struct PhotoPreview: View {
    let photo: Photo
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1, orientation: .up)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(photo.name)
                } else if failed {
                    Text("Не удалось показать фото").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(photo.name).lineLimit(1).truncationMode(.middle)
        }
        .padding(16)
        .task {
            let url = photo.url
            let thumbnail = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400,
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
