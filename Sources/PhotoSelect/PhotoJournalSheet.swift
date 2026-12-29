import PhotoSelection
import SwiftUI

struct PhotoJournalSheet: View {
    @Binding var journal: PhotoFileJournal?
    @Binding var issue: String?
    @Binding var refreshIssue: String?
    @Binding var restoring: Bool
    @Binding var safeMode: Bool
    let onRestore: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Журнал файловых операций").font(.title2.bold())
            if let issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
            if let refreshIssue { Text(refreshIssue).foregroundStyle(.red).textSelection(.enabled) }
            if let journal {
                Text("Последняя операция: \(title(for: journal.operation)) · \(journal.date.formatted(date: .abbreviated, time: .shortened))")
                let restored = journal.moves.filter(\.restored).count
                let failed = journal.moves.filter { $0.failure != nil }.count
                Text("Файлов: \(journal.moves.count) · Восстановлено: \(restored) · Не удалось: \(failed)")
                    .foregroundStyle(.secondary)
                List(journal.moves) { move in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(move.original.lastPathComponent).font(.headline)
                        Text("Исходный путь: \(move.original.path)")
                        if let destination = move.destination { Text("Новый путь: \(destination.path)") }
                        if move.restored { Text("Восстановлено").foregroundStyle(.secondary) }
                        if let failure = move.failure { Text(failure).foregroundStyle(.red) }
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 160, idealHeight: 230)
                Text("Занятые пути не перезаписываются. Созданные копии остаются на месте.")
                    .foregroundStyle(.secondary)
                if safeMode {
                    Text("Восстановление недоступно в безопасном режиме.").foregroundStyle(.secondary)
                }
            } else if issue == nil {
                Text("Пока нет записей. Здесь появится последнее переименование или перемещение снимков.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if restoring { ProgressView().controlSize(.small) }
                Spacer()
                Button("Закрыть", action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .disabled(restoring)
                if let journal {
                    Button("Восстановить файлы", action: onRestore)
                        .disabled(safeMode || restoring || !journal.moves.contains(where: \.canAttemptRestore))
                }
            }
        }
        .padding(20)
        .frame(width: 610)
        .interactiveDismissDisabled(restoring)
    }

    private func title(for operation: PhotoFileJournal.Operation) -> String {
        switch operation {
        case .rename: "переименование"
        case .trash: "перемещение в Корзину"
        case .moveToFolder: "перемещение в папку"
        }
    }
}
