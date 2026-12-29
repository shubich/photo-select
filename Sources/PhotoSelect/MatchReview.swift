import AppKit
import PhotoSelection
import SwiftUI

struct MatchReview: View {
    let kind: MatchKind
    let result: MatchResult
    let destination: PhotoRemovalDestination
    let favoritePaths: Set<String>
    let onCleanGroup: (CleanupPlan, PhotoRemovalDestination) async -> CleanupResult?
    let onClose: () -> Void

    @State private var groupIndex = 0
    @State private var selection: Set<URL>?
    @State private var plan: CleanupPlan?
    @State private var enlargedIndex: Int?
    @State private var comparison: PhotoComparison?
    @State private var cleaningGroup = false
    @State private var partiallyCleanedGroup: PhotoGroup?
    @State private var groupFailure: String?
    @State private var journalWarning: String?
    @State private var movedSummary = PhotoStorageSummary()

    var body: some View {
        content.interactiveDismissDisabled(cleaningGroup || comparison != nil)
    }

    private var showsSummary: Bool { groupIndex == result.groups.count }

    @ViewBuilder private var content: some View {
        if cleaningGroup {
            ProgressView("Перемещаем снимки группы…")
                .frame(width: 500, height: 280)
        } else if let plan {
            CleanupSheet(plan: plan, destination: destination, favoritePaths: favoritePaths,
                         previouslyMoved: movedSummary, cancelTitle: "Назад",
                         onConfirm: confirm, onCancel: { self.plan = nil })
        } else if let enlargedIndex {
            enlargedPreview(partiallyCleanedGroup ?? result.groups[groupIndex], at: enlargedIndex)
        } else if let comparison {
            PhotoComparisonView(comparison: comparison, onStep: { self.comparison?.step($0) },
                                onSwap: { self.comparison?.swap() }, onClose: { self.comparison = nil })
                .frame(width: 1040, height: 640)
                .background(WindowKeyMonitor { key, isRepeat in
                    if let direction = photoStep(for: key) {
                        self.comparison?.step(direction)
                    } else if key == 0x1B {
                        if !isRepeat { self.comparison = nil }
                    } else {
                        return false
                    }
                    return true
                })
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title2.bold())
                if kind == .visualDuplicates {
                    Text("Ищем копии одного кадра, а не похожие кадры серии: в разных форматах (например, JPEG и HEIC), уменьшенные, повёрнутые или с однотонной рамкой на скриншоте.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let journalWarning { Text(journalWarning).foregroundStyle(.red) }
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
                if showsSummary {
                    Text(result.groups.isEmpty ? "Совпадений среди проверенных фото не найдено."
                         : "Группы просмотрены. Перемещено: \(movedSummary.count) · \(movedSummary.sizeDescription).")
                        .foregroundStyle(.secondary)
                    Button("Закрыть", action: onClose)
                        .keyboardShortcut(.cancelAction)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    groupContent(partiallyCleanedGroup ?? result.groups[groupIndex], id: result.groups[groupIndex].id)
                }
            }
            .padding(20)
            .frame(width: showsSummary ? 460 : 760, height: showsSummary ? nil : 550)
        }
    }

    private func enlargedPreview(_ group: PhotoGroup, at index: Int) -> some View {
        let photo = group.photos[index]
        return VStack {
            PhotoPreview(photo: photo, maxPixels: 3200, allowsZoom: true).id(photo.id)
            HStack {
                Button { stepPreview(by: -1, count: group.photos.count) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Предыдущий снимок")
                    .help("Предыдущий снимок (← / ↑)")
                    .disabled(index == 0)
                Text("\(index + 1) / \(group.photos.count)").monospacedDigit()
                Button { stepPreview(by: 1, count: group.photos.count) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Следующий снимок")
                    .help("Следующий снимок (→ / ↓)")
                    .disabled(index == group.photos.count - 1)
                Spacer()
                Button("К группе") { enlargedIndex = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 550)
        .background(WindowKeyMonitor { key, _ in
            guard let offset = photoStep(for: key) else { return false }
            stepPreview(by: offset, count: group.photos.count)
            return true
        })
    }

    private func stepPreview(by offset: Int, count: Int) {
        guard let index = enlargedIndex, (0..<count).contains(index + offset) else { return }
        enlargedIndex = index + offset
    }

    private func groupContent(_ group: PhotoGroup, id: URL) -> some View {
        let protected = group.protectedIDs
        let kept = selection ?? group.initialSelection(for: kind)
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
                Text("Группа \(groupIndex + 1) из \(result.groups.count) · фото: \(group.photos.count)")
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
                                    selection = updated
                                }
                            }
                            .disabled(kind == .duplicates && !protected.isEmpty)
                            HStack {
                                if kind != .duplicates {
                                    Button {
                                        comparison = PhotoComparison(photos: group.photos, reference: photo.id, selected: kept)
                                    } label: {
                                        Label("Сравнить", systemImage: "rectangle.split.2x1")
                                    }
                                    .accessibilityLabel("Сравнить: \(photo.name)")
                                }
                                Button {
                                    enlargedIndex = index
                                } label: {
                                    Label("Увеличить", systemImage: "magnifyingglass")
                                }
                                .accessibilityLabel("Увеличить: \(photo.name)")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .padding(2)
            }
            .id(id)
            HStack {
                Button("Пропустить группу") { advanceGroup() }
                Spacer()
                Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                Button("Проверить лишние снимки (\(batch?.photos.count ?? 0))") {
                    if let batch { plan = CleanupPlan(matchGroup: batch) }
                }
                .disabled(batch == nil)
            }
        }
    }

    private func confirm(_ plan: CleanupPlan, destination: PhotoRemovalDestination) {
        guard !cleaningGroup else { return }
        self.plan = nil
        cleaningGroup = true
        let group = partiallyCleanedGroup ?? result.groups[groupIndex]
        Task {
            defer { cleaningGroup = false }
            guard let cleanup = await onCleanGroup(plan, destination) else { return }
            movedSummary.add(cleanup.summary)
            journalWarning = cleanup.journalWarning
            if cleanup.failures.isEmpty {
                advanceGroup()
            } else {
                partiallyCleanedGroup = group.removingMovedPhotos(cleanup.moved)
                groupFailure = cleanup.failureMessage
            }
        }
    }

    private func advanceGroup() {
        selection = nil
        partiallyCleanedGroup = nil
        groupFailure = nil
        groupIndex += 1
    }

    private var instructions: String {
        switch kind {
        case .duplicates:
            return "Файлы совпадают побайтно. Выберите одну копию и проверьте лишние снимки. После подтверждения откроется следующая группа. Пометки «Оставить» защищены."
        case .visualDuplicates:
            return "Сравните найденные копии и отметьте, что оставить. Пометки «Оставить» защищены."
        case .similar:
            return "Отметьте лучшие снимки, затем проверьте лишние в этой группе. После подтверждения откроется следующая группа. Пометки «Оставить» защищены."
        }
    }

    private var title: String {
        switch kind {
        case .duplicates: return "Точные дубликаты"
        case .visualDuplicates: return "Визуальные дубликаты"
        case .similar: return "Похожие снимки"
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
