import PhotoSelection
import SwiftUI

struct MatchReview: View {
    let kind: MatchKind
    let result: MatchResult
    let onConfirm: (CleanupPlan) -> Void
    let onClose: () -> Void

    @State private var groupIndex = 0
    @State private var selections: [URL: Set<URL>] = [:]
    @State private var staged: [URL: TrashBatch] = [:]
    @State private var plan: CleanupPlan?
    @State private var enlargedIndex: Int?

    var body: some View {
        if let plan {
            CleanupSheet(plan: plan, cancelTitle: "Назад", onConfirm: { onConfirm(plan) }, onCancel: { self.plan = nil })
        } else if let enlargedIndex {
            enlargedPreview(result.groups[groupIndex], at: enlargedIndex)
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
                if result.groups.isEmpty {
                    Text("Совпадений среди проверенных фото не найдено.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack {
                        Spacer()
                        Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                    }
                } else {
                    groupContent(result.groups[groupIndex])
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
                Button { enlargedIndex = index - 1 } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Предыдущий снимок")
                    .help("Предыдущий снимок (←)")
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(index == 0)
                Text("\(index + 1) / \(group.photos.count)").monospacedDigit()
                Button { enlargedIndex = index + 1 } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Следующий снимок")
                    .help("Следующий снимок (→)")
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(index == group.photos.count - 1)
                Spacer()
                Button("К группе") { enlargedIndex = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 550)
    }

    private func groupContent(_ group: PhotoGroup) -> some View {
        let kept = selections[group.id] ?? group.initialSelection(for: kind)
        let protected = group.protectedIDs
        let batch = group.cleanup(keeping: kept, for: kind)
        return VStack(alignment: .leading, spacing: 12) {
            Text(instructions)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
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
                                    selections[group.id] = updated
                                    staged.removeValue(forKey: group.id)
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
            .id(group.id)
            HStack {
                if staged[group.id] != nil {
                    Button("Убрать группу из списка") { staged.removeValue(forKey: group.id) }
                } else {
                    Button("Добавить лишние фото (\(batch?.photos.count ?? 0))") {
                        if let batch { staged[group.id] = batch }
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

    private var instructions: String {
        switch kind {
        case .duplicates:
            return "Файлы совпадают побайтно. Выберите одну копию. Снимки, уже отмеченные «Оставить», защищены."
        case .similar:
            return "Группы подобраны по содержимому и могут ошибаться. Нажмите на один или несколько лучших снимков, чтобы оставить их. Уже отмеченные «Оставить» защищены."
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
