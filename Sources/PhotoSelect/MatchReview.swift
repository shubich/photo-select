import AppKit
import PhotoSelection
import SwiftUI

struct MatchReview: View {
    let kind: MatchKind
    let result: MatchResult
    let onConfirm: (CleanupPlan) -> Void
    let onCleanGroup: (CleanupPlan) async -> CleanupResult
    let onClose: () -> Void

    @State private var groupIndex = 0
    @State private var selections: [URL: Set<URL>] = [:]
    @State private var staged: [URL: TrashBatch] = [:]
    @State private var plan: CleanupPlan?
    @State private var enlargedIndex: Int?
    @State private var cleaningGroup = false
    @State private var partiallyCleanedGroup: PhotoGroup?
    @State private var groupFailure: String?
    @State private var movedCount = 0

    var body: some View {
        content.interactiveDismissDisabled(cleaningGroup)
    }

    private struct PreviewArrowKeys: NSViewRepresentable {
        let step: (Int) -> Void

        func makeNSView(context: Context) -> MonitorView { MonitorView() }

        func updateNSView(_ view: MonitorView, context: Context) { view.step = step }

        static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stopMonitoring() }

        final class MonitorView: NSView {
            var step: ((Int) -> Void)?
            private var monitor: Any?

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                stopMonitoring()
                guard window != nil else { return }
                // Intercept before the zoom scroll view can handle unmodified arrows.
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, let window = self.window, event.window === window,
                          let step = self.step,
                          event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                          let key = event.charactersIgnoringModifiers?.unicodeScalars.first else { return event }
                    switch Int(key.value) {
                    case NSLeftArrowFunctionKey: step(-1)
                    case NSRightArrowFunctionKey: step(1)
                    default: return event
                    }
                    return nil
                }
            }

            func stopMonitoring() {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
        }
    }

    @ViewBuilder private var content: some View {
        if cleaningGroup {
            ProgressView("Переносим снимки группы в Корзину…")
                .frame(width: 500, height: 280)
        } else if let plan {
            CleanupSheet(plan: plan, cancelTitle: "Назад", onConfirm: { confirm(plan) }, onCancel: { self.plan = nil })
        } else if let enlargedIndex {
            enlargedPreview(partiallyCleanedGroup ?? result.groups[groupIndex], at: enlargedIndex)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(kind == .duplicates ? "Точные дубликаты" : "Похожие снимки")
                    .font(.title2.bold())
                if !result.failures.isEmpty {
                    DisclosureGroup("Не удалось проверить фото: \(result.failures.count)") {
                        ScrollView {
                            Text(result.failures.joined(separator: "\n"))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 65)
                    }
                    .foregroundStyle(.secondary)
                }
                if result.groups.isEmpty || groupIndex == result.groups.count {
                    Text(result.groups.isEmpty ? "Совпадений среди проверенных фото не найдено."
                         : "Группы просмотрены. Перемещено в Корзину: \(movedCount).")
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack {
                        Spacer()
                        Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                    }
                } else {
                    groupContent(partiallyCleanedGroup ?? result.groups[groupIndex], id: result.groups[groupIndex].id)
                }
            }
            .padding(20)
            .frame(width: 760, height: 550)
        }
    }

    private func enlargedPreview(_ group: PhotoGroup, at index: Int) -> some View {
        let photo = group.photos[index]
        return VStack {
            PhotoPreview(photo: photo, maxPixels: 3200, allowsZoom: true).id(photo.id)
            HStack {
                Button { stepPreview(by: -1, count: group.photos.count) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Предыдущий снимок")
                    .help("Предыдущий снимок (←)")
                    .disabled(index == 0)
                Text("\(index + 1) / \(group.photos.count)").monospacedDigit()
                Button { stepPreview(by: 1, count: group.photos.count) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Следующий снимок")
                    .help("Следующий снимок (→)")
                    .disabled(index == group.photos.count - 1)
                Spacer()
                Button("К группе") { enlargedIndex = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 550)
        .background(PreviewArrowKeys { stepPreview(by: $0, count: group.photos.count) })
    }

    private func stepPreview(by offset: Int, count: Int) {
        guard let index = enlargedIndex, (0..<count).contains(index + offset) else { return }
        enlargedIndex = index + offset
    }

    private func groupContent(_ group: PhotoGroup, id: URL) -> some View {
        let protected = group.protectedIDs
        let kept = selections[id] ?? group.initialSelection(for: kind)
        let batch = group.cleanup(keeping: kept, for: kind)
        return VStack(alignment: .leading, spacing: 12) {
            Text(instructions)
                .fixedSize(horizontal: false, vertical: true)
            if let groupFailure {
                DisclosureGroup("Не все снимки группы удалось переместить") {
                    ScrollView {
                        Text(groupFailure)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 65)
                }
                .foregroundStyle(.secondary)
            }
            HStack {
                if kind == .similar {
                    Text("Группа \(groupIndex + 1) из \(result.groups.count) · фото: \(group.photos.count)")
                } else {
                    Button { groupIndex -= 1 } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Предыдущая группа")
                        .disabled(groupIndex == 0)
                    Picker("Группа", selection: $groupIndex) {
                        ForEach(result.groups.indices, id: \.self) { index in
                            let count = result.groups[index].photos.count
                            Text("\(index + 1) из \(result.groups.count) · фото: \(count)").tag(index)
                        }
                    }
                    .fixedSize()
                    Button { groupIndex += 1 } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Следующая группа")
                        .disabled(groupIndex == result.groups.count - 1)
                }
                Spacer()
                Text("Оставить: \(kept.count)").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(group.photos.indices, id: \.self) { index in
                        let photo = group.photos[index]
                        VStack(alignment: .trailing, spacing: 4) {
                            card(photo, kept: kept.contains(photo.id), protected: protected.contains(photo.id)) {
                                var updated = kept
                                if kind == .duplicates {
                                    updated = [photo.id]
                                } else if updated.remove(photo.id) == nil {
                                    updated.insert(photo.id)
                                }
                                if updated != kept {
                                    selections[id] = updated
                                    staged.removeValue(forKey: id)
                                }
                            }
                            .disabled(kind == .duplicates && !protected.isEmpty)
                            Button {
                                enlargedIndex = index
                            } label: {
                                Label("Увеличить", systemImage: "magnifyingglass")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Увеличить: \(photo.name)")
                        }
                    }
                }
                .padding(2)
            }
            .id(id)
            HStack {
                if kind == .similar {
                    Button("Пропустить группу") { advanceGroup() }
                    Spacer()
                    Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                    Button("Проверить лишние снимки (\(batch?.photos.count ?? 0))") {
                        if let batch { plan = CleanupPlan(similarGroup: batch) }
                    }
                    .disabled(batch == nil)
                } else {
                    if staged[id] != nil {
                        Button("Убрать группу из списка") { staged.removeValue(forKey: id) }
                    } else {
                        Button("Добавить лишние фото (\(batch?.photos.count ?? 0))") {
                            if let batch { staged[id] = batch }
                        }
                        .disabled(batch == nil)
                    }
                    Spacer()
                    Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                    Button("Проверить список (\(staged.values.reduce(0) { $0 + $1.photos.count }))") {
                        plan = CleanupPlan(matchBatches: result.groups.compactMap { staged[$0.id] })
                    }
                    .disabled(staged.isEmpty)
                }
            }
        }
    }

    private func confirm(_ plan: CleanupPlan) {
        guard kind == .similar else { onConfirm(plan); return }
        guard !cleaningGroup else { return }
        self.plan = nil
        cleaningGroup = true
        let group = partiallyCleanedGroup ?? result.groups[groupIndex]
        Task {
            let cleanup = await onCleanGroup(plan)
            cleaningGroup = false
            movedCount += cleanup.moved.count
            if cleanup.failures.isEmpty {
                advanceGroup()
            } else {
                partiallyCleanedGroup = group.removingMovedPhotos(cleanup.moved)
                groupFailure = cleanup.failureMessage
            }
        }
    }

    private func advanceGroup() {
        selections.removeValue(forKey: result.groups[groupIndex].id)
        partiallyCleanedGroup = nil
        groupFailure = nil
        groupIndex += 1
    }

    private var instructions: String {
        switch kind {
        case .duplicates:
            return "Файлы совпадают побайтно. Выберите одну копию. Снимки, уже отмеченные «Оставить», защищены."
        case .similar:
            return "Отметьте лучшие снимки, затем проверьте лишние в этой группе. После подтверждения откроется следующая группа. Пометки «Оставить» защищены."
        }
    }

    private func card(_ photo: Photo, kept: Bool, protected: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 6) {
                PhotoPreview(photo: photo, maxPixels: 800, showsName: false)
                    .frame(height: 170)
                Text(photo.name).lineLimit(1).truncationMode(.middle)
                HStack {
                    Label(protected ? "Защищено" : kept ? "Оставить" : "Не выбрано",
                          systemImage: protected ? "lock" : kept ? "checkmark.circle.fill" : "circle")
                    Spacer()
                    if let rating = photo.rating { Text("\(rating) ★") }
                }
                .foregroundStyle(kept ? Color.accentColor : .secondary)
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if kept { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
        }
        .buttonStyle(.plain)
        .disabled(protected)
    }
}
