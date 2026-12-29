import PhotoSelection
import SwiftUI

extension PhotoTag.Color {
    var tint: SwiftUI.Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        }
    }

    var title: String {
        switch self {
        case .red: "Красный"
        case .orange: "Оранжевый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .blue: "Синий"
        case .purple: "Фиолетовый"
        }
    }
}

struct PhotoTagBadges: View {
    let tags: [PhotoTag]

    var body: some View {
        if !tags.isEmpty {
            let names = tags.map(\.name).joined(separator: ", ")
            HStack(spacing: 3) {
                ForEach(tags.prefix(3)) { tag in
                    Circle()
                        .fill(tag.color.tint)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1) }
                        .frame(width: 8, height: 8)
                }
                if tags.count > 3 {
                    Text("+\(tags.count - 3)").font(.caption2.monospacedDigit())
                }
            }
            .fixedSize()
            .help(names)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Теги: \(names)"))
        }
    }
}

struct PhotoTagsSheet: View {
    let catalog: PhotoTags
    let onSave: (PhotoTags) throws -> Void
    let onClose: () -> Void
    @State private var definitions: [PhotoTag]
    @State private var issue: String?
    @FocusState private var editedTag: UUID?

    init(catalog: PhotoTags, onSave: @escaping (PhotoTags) throws -> Void, onClose: @escaping () -> Void) {
        self.catalog = catalog
        self.onSave = onSave
        self.onClose = onClose
        _definitions = State(initialValue: catalog.definitions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Пользовательские теги").font(.title2.bold())
            Text("Имена и цвета меняются сразу у всех снимков с этим тегом. Удаление тега снимает его со всех снимков, но не трогает файлы.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { proxy in
                List {
                    ForEach($definitions) { $tag in
                        HStack(spacing: 10) {
                            Circle().fill(tag.color.tint).frame(width: 10, height: 10).accessibilityHidden(true)
                            TextField("Имя тега", text: $tag.name)
                                .focused($editedTag, equals: tag.id)
                            Picker("Цвет", selection: $tag.color) {
                                ForEach(PhotoTag.Color.allCases) { color in
                                    Text(verbatim: color.title).tag(color)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 125)
                            Button {
                                let id = tag.id
                                definitions.removeAll { $0.id == id }
                            } label: {
                                Label("Удалить тег", systemImage: "minus.circle").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                        }
                        .id(tag.id)
                    }
                }
                .frame(height: 220)
                .onChange(of: definitions.last?.id) { id in
                    if let id, editedTag == id { proxy.scrollTo(id) }
                }
            }
            if let issue {
                Text(verbatim: issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button {
                    let tag = PhotoTag(name: "", color: .blue)
                    definitions.append(tag)
                    editedTag = tag.id
                } label: {
                    Label("Новый тег", systemImage: "plus")
                }
                Spacer()
                Button("Отмена", action: onClose).keyboardShortcut(.cancelAction)
                Button("Сохранить", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 490)
    }

    private func save() {
        var updated = catalog
        do {
            try updated.updateDefinitions(definitions)
            try onSave(updated)
            onClose()
        } catch {
            issue = error.localizedDescription
        }
    }
}
