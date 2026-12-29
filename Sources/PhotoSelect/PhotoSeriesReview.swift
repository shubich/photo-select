import AppKit
import PhotoSelection
import SwiftUI

struct PhotoSeriesReview: View {
    let destination: PhotoRemovalDestination
    let favoritePaths: Set<String>
    let canRemove: Bool
    @Binding var shortcutMode: PhotoShortcutMode?
    let onClean: (CleanupPlan, PhotoRemovalDestination) async -> CleanupResult?
    let onClose: () -> Void
    @State private var result: PhotoSeriesQuality
    @State private var selection: URL?
    @State private var pendingRemoval: Photo?
    @State private var moving = false
    @State private var movedCount = 0
    @State private var removalIssue: String?

    init(result: PhotoSeriesQuality, destination: PhotoRemovalDestination, favoritePaths: Set<String>,
         canRemove: Bool, shortcutMode: Binding<PhotoShortcutMode?>,
         onClean: @escaping (CleanupPlan, PhotoRemovalDestination) async -> CleanupResult?,
         onClose: @escaping () -> Void) {
        self.destination = destination
        self.favoritePaths = favoritePaths
        self.canRemove = canRemove
        _shortcutMode = shortcutMode
        self.onClean = onClean
        self.onClose = onClose
        _result = State(initialValue: result)
        _selection = State(initialValue: result.ranked.first?.id)
    }

    var body: some View {
        Group {
            if moving {
                ProgressView("Перемещаем снимок…").frame(minHeight: 360)
            } else if let pendingRemoval {
                CleanupSheet(plan: CleanupPlan(singlePhoto: pendingRemoval), destination: destination,
                             favoritePaths: favoritePaths, cancelTitle: "Назад",
                             onConfirm: confirmRemoval, onCancel: { self.pendingRemoval = nil })
            } else {
                review
            }
        }
        .frame(minWidth: 800)
        .interactiveDismissDisabled(moving)
        .onAppear { shortcutMode = activeShortcutMode }
        .onChange(of: activeShortcutMode) { shortcutMode = $0 }
    }

    private var activeShortcutMode: PhotoShortcutMode {
        if moving { return .working }
        return pendingRemoval == nil ? .series : .cleanup
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Лучший кадр серии").font(.title2.bold())
            Text(outcome)
            if let recommendationReason {
                Text(recommendationReason)
            }
            Text("Подсказка сравнивает резкость, экспозицию и признаки смаза. Лучше всего она работает для похожих кадров и не оценивает сюжет.")
                .foregroundStyle(.secondary)
            if let removalIssue {
                Text(removalIssue).foregroundStyle(.red)
            }
            if !result.ranked.isEmpty {
                HStack(spacing: 12) {
                    ScrollViewReader { proxy in
                        List(selection: $selection) {
                            ForEach(Array(result.ranked.enumerated()), id: \.element.id) { index, entry in
                                HStack(spacing: 8) {
                                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    PhotoThumbnail(url: entry.photo.url)
                                    Text(entry.photo.name)
                                        .lineLimit(1).truncationMode(.middle).help(entry.photo.name)
                                    if entry.id == result.recommended?.id {
                                        Image(systemName: "sparkles").accessibilityLabel("Рекомендуемый кадр")
                                    }
                                }
                                .tag(entry.id)
                                .id(entry.id)
                            }
                        }
                        .onAppear { if let selection { proxy.scrollTo(selection) } }
                    }
                    .frame(width: 260)
                    if let entry = selectedEntry {
                        VStack(alignment: .leading, spacing: 8) {
                            PhotoPreview(photo: entry.photo, showsName: false, allowsZoom: true,
                                         removeButton: PhotoRemoveButton(canRemove: canRemove, action: requestRemoval))
                                .id(entry.id)
                            Text(entry.photo.name).font(.headline).lineLimit(1).truncationMode(.middle)
                            PhotoQualityDetails(entry: entry)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("Выберите кадр для просмотра").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minHeight: 360)
            }
            if !result.failures.isEmpty {
                DisclosureGroup("Не удалось проверить: \(result.failures.count)") {
                    ScrollView {
                        Text(result.failures.joined(separator: "\n"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 84)
                }
            }
            HStack {
                Spacer()
                Button("Готово", action: onClose).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .background(WindowKeyMonitor { key, repeatKey in
            guard PhotoShortcut.deleteKeys.contains(key) else { return false }
            if !repeatKey { requestRemoval() }
            return true
        })
    }

    private var selectedEntry: PhotoSeriesQuality.Entry? {
        result.ranked.first { $0.id == selection }
    }

    private func requestRemoval() {
        guard canRemove, !moving, pendingRemoval == nil else { return }
        pendingRemoval = selectedEntry?.photo
    }

    private func confirmRemoval(_ plan: CleanupPlan, destination: PhotoRemovalDestination) {
        guard canRemove, !moving, let pendingRemoval,
              let index = result.ranked.firstIndex(where: { $0.id == pendingRemoval.id }) else { return }
        self.pendingRemoval = nil
        moving = true
        removalIssue = nil
        Task {
            defer { moving = false }
            guard let cleanup = await onClean(plan, destination) else {
                removalIssue = "Не удалось начать перенос снимка."
                return
            }
            if cleanup.moved.contains(pendingRemoval.id) {
                result = result.excluding(cleanup.moved)
                movedCount += 1
                selection = result.ranked.isEmpty ? nil : result.ranked[min(index, result.ranked.count - 1)].id
            }
            let warnings = cleanup.failures + [cleanup.journalWarning].compactMap { $0 }
            removalIssue = warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        }
    }

    private var outcome: String {
        if let recommended = result.recommended {
            return "Рекомендуемый кадр: \(recommended.photo.name)"
        }
        switch result.ranked.count {
        case 0: return movedCount > 0 ? "В списке не осталось кадров." : "Не удалось проанализировать ни одного кадра."
        case 1: return movedCount > 0 ? "В списке остался один кадр." : "Для сравнения удалось прочитать только один кадр."
        default: return "Кадры в начале списка близки по качеству. Явного лидера нет."
        }
    }

    private var recommendationReason: String? {
        guard let best = result.recommended, let next = result.ranked.dropFirst().first else { return nil }
        var reasons: [String] = []
        if best.sharpness - next.sharpness > 0.03 { reasons.append("более резкие детали") }
        if best.exposure - next.exposure > 0.03 { reasons.append("более сбалансированная экспозиция") }
        if let bestBlur = best.blur, let nextBlur = next.blur, nextBlur - bestBlur > 0.03 {
            reasons.append("меньше признаков смаза")
        }
        guard !reasons.isEmpty else { return "Кадр лидирует по совокупности признаков." }
        return "Преимущества перед следующим кадром: \(reasons.joined(separator: ", "))."
    }
}

struct PhotoQualityDetails: View {
    let entry: PhotoSeriesQuality.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Резкость: \(percent(entry.sharpness)) · Экспозиция: \(percent(entry.exposure))")
            Text(entry.blur.map { "Признаки смаза: \(level($0))." }
                 ?? "Признаки смаза: недостаточно контуров для оценки.")
            Text("Почти чёрные участки: \(percent(entry.darkFraction)) · Почти белые: \(percent(entry.brightFraction))")
                .foregroundStyle(.secondary)
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    private func level(_ value: Double) -> String {
        if value < 0.33 { return "слабые" }
        if value < 0.67 { return "умеренные" }
        return "заметные"
    }
}
