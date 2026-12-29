import PhotoSelection
import SwiftUI

struct PhotoRenameSheet: View {
    let folder: PhotoRenameFolder
    let onConfirm: (PhotoRenamePlan) -> Void
    let onCancel: () -> Void

    @State private var order = PhotoNamePart.allCases
    @State private var enabled: Set<PhotoNamePart> = [.date, .camera]
    @State private var customText = ""

    var body: some View {
        let plan = folder.plan(parts: order.filter(enabled.contains), text: customText)
        let count = plan.entries.filter { $0.newName != nil }.count
        VStack(alignment: .leading, spacing: 12) {
            Text("Массовое переименование").font(.title2.bold())
            Text("Выберите части имени и поменяйте их порядок стрелками. Действие применяется ко всей открытой папке, без подпапок.")
                .foregroundStyle(.secondary)

            VStack(spacing: 4) {
                ForEach(order, id: \.self) { part in
                    let index = order.firstIndex(of: part)
                    HStack {
                        Toggle(part.title, isOn: Binding(
                            get: { enabled.contains(part) },
                            set: { value in
                                if value { enabled.insert(part) } else { enabled.remove(part) }
                            }
                        ))
                        if part == .text {
                            TextField("Например, Отпуск", text: $customText)
                                .textFieldStyle(.roundedBorder)
                                .disabled(!enabled.contains(part))
                        }
                        Spacer()
                        if let index {
                            moveButton(part, at: index, by: -1)
                            moveButton(part, at: index, by: 1)
                        }
                    }
                }
            }
            Text("Части разделяются знаком «_». Если данных нет, часть пропускается. Расширения сохраняются, совпадения получают суффиксы _2, _3 и далее.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("Предпросмотр").font(.headline)
                Spacer()
                Text("Изменится: \(count) из \(plan.entries.count)").foregroundStyle(.secondary)
            }
            List(plan.entries) { entry in
                HStack {
                    Text(entry.photo.name)
                        .foregroundStyle(.secondary)
                        .help(entry.photo.name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    if let name = entry.newName {
                        Text(name)
                            .help(name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("Без изменений")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .listStyle(.inset)
            Divider()
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Переименовать") { onConfirm(plan) }
                    .disabled(count == 0)
            }
        }
        .padding(20)
        .frame(width: 660, height: 560)
    }

    private func moveButton(_ part: PhotoNamePart, at index: Int, by offset: Int) -> some View {
        let target = index + offset
        let title = offset < 0 ? "Переместить выше" : "Переместить ниже"
        return Button {
            guard order.indices.contains(target) else { return }
            order.swapAt(index, target)
        } label: {
            Label("\(title): \(part.title)", systemImage: offset < 0 ? "chevron.up" : "chevron.down")
                .labelStyle(.iconOnly)
        }
        .help(title)
        .disabled(!order.indices.contains(target))
    }
}

private extension PhotoNamePart {
    var title: String {
        switch self {
        case .date: "Дата съёмки"
        case .camera: "Модель камеры"
        case .text: "Свой текст"
        case .originalName: "Исходное имя"
        case .sequence: "Порядковый номер"
        }
    }
}
