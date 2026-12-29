import PhotoSelection
import SwiftUI

struct IntegrityReview: View {
    let result: IntegrityResult
    let destination: PhotoRemovalDestination
    let favoritePaths: Set<String>
    let onConfirm: (CleanupPlan, PhotoRemovalDestination) -> Void
    let onClose: () -> Void

    @State private var selection: URL?
    @State private var marked: Set<URL> = []
    @State private var plan: CleanupPlan?

    var body: some View {
        if let plan {
            CleanupSheet(plan: plan, destination: destination, favoritePaths: favoritePaths, cancelTitle: "Назад",
                         onConfirm: onConfirm, onCancel: { self.plan = nil })
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Проверка целостности снимков").font(.title2.bold())
                Text("Подозрительных снимков: \(result.suspects.count)")
                    .fontWeight(.semibold)
                if !result.skipped.isEmpty {
                    DisclosureGroup("Не удалось проверить: \(result.skipped.count)") {
                        ScrollView {
                            Text(result.skipped.joined(separator: "\n"))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 65)
                    }
                    .foregroundStyle(.secondary)
                }
                if result.suspects.isEmpty {
                    Text("Среди проверенных снимков признаки повреждения не найдены.")
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text("Просмотрите снимки и отметьте только те, которые хотите переместить. Превью может открываться даже у повреждённого файла.")
                        .fixedSize(horizontal: false, vertical: true)
                    HSplitView {
                        List(selection: $selection) {
                            ForEach(result.suspects) { suspect in
                                HStack {
                                    if suspect.photo.keep {
                                        Image(systemName: "lock").accessibilityLabel("Защищено")
                                    } else if marked.contains(suspect.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .accessibilityLabel("Выбрано для перемещения")
                                    }
                                    Text(suspect.photo.name).lineLimit(1).truncationMode(.middle)
                                }
                                .tag(suspect.id)
                            }
                        }
                        .frame(minWidth: 210, idealWidth: 240)
                        if let suspect = result.suspects.first(where: { $0.id == selection }) {
                            detail(suspect)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                    Button("Проверить список (\(marked.count))") {
                        let photos = result.selectedForTrash(marked)
                        if !photos.isEmpty { plan = CleanupPlan(suspectPhotos: photos) }
                    }
                    .disabled(marked.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 760, height: 550)
            .onAppear {
                if selection == nil { selection = result.suspects.first?.id }
            }
        }
    }

    private func detail(_ suspect: SuspectPhoto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PhotoPreview(photo: suspect.photo).id(suspect.id)
            Text(suspect.reason)
                .fixedSize(horizontal: false, vertical: true)
            if suspect.photo.keep {
                Label("Защищено отметкой «Оставить»", systemImage: "lock")
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Выбрать для перемещения", isOn: Binding(
                    get: { marked.contains(suspect.id) },
                    set: { value in
                        if value { marked.insert(suspect.id) } else { marked.remove(suspect.id) }
                    }
                ))
            }
        }
        .padding(.leading, 10)
        .frame(minWidth: 320, maxWidth: .infinity)
    }
}
