import AppKit
import SwiftUI

enum PhotoShortcut {
    static let openFolder = KeyboardShortcut("o", modifiers: .command)
    static let closeFolder = KeyboardShortcut("w", modifiers: [.command, .shift])
    static let keep = KeyboardShortcut(.space, modifiers: [])
    static let ratings = 1...5
    static let clearRating = KeyboardShortcut("0", modifiers: [])

    static func rating(_ value: Int) -> KeyboardShortcut {
        KeyboardShortcut(KeyEquivalent(Character(String(value))), modifiers: [])
    }

    static let copyKey: Character = "c"
    static let viewingControlsKeys = Set("hр".unicodeScalars.map { Int($0.value) })
    static let enterKeys = [NSCarriageReturnCharacter, NSEnterCharacter]
    static let space = 0x20
    static let escape = 0x1B
    static let deleteKeys = [NSBackspaceCharacter, NSDeleteCharacter, NSDeleteFunctionKey]
    static let arrowSteps = [
        NSLeftArrowFunctionKey: -1, NSUpArrowFunctionKey: -1,
        NSRightArrowFunctionKey: 1, NSDownArrowFunctionKey: 1,
    ]

    static func label(for shortcut: KeyboardShortcut) -> String {
        let modifiers = shortcut.modifiers
        let prefix = (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
        let key = shortcut.key.character
        return prefix + (key == " " ? "Пробел" : String(key).uppercased())
    }
}

enum PhotoShortcutMode: String, CaseIterable, Identifiable {
    case welcome = "Начальный экран"
    case grid = "Сетка миниатюр"
    case preview = "Просмотр снимка"
    case fullScreen = "Полноэкранный просмотр"
    case slideshow = "Слайд-шоу"
    case comparison = "Сравнение снимков"
    case matches = "Группы совпадений"
    case matchPreview = "Увеличенный снимок группы"
    case series = "Лучший кадр серии"
    case similarSearch = "Поиск похожих снимков"
    case cleanup = "Подтверждение переноса или замены"
    case dialog = "Диалог"
    case working = "Выполняется операция"

    var id: Self { self }

    struct Row: Identifiable {
        let keys: String
        let action: String
        var id: String { keys }

        init(_ keys: String, _ action: String) {
            self.keys = keys
            self.action = action
        }

        init(_ shortcut: KeyboardShortcut, _ action: String) {
            self.init(PhotoShortcut.label(for: shortcut), action)
        }
    }

    var rows: [Row] {
        let arrows = "← ↑ ↓ →"
        let escape = "Esc"
        let enter = "Return / Enter"
        let previousOrNext = Row(arrows, "Предыдущий или следующий снимок")
        let viewingControls = Row("H / Р", "Показать или скрыть нижнюю панель")
        let remove = Row("⌫ / ⌦", "Открыть подтверждение удаления (вне безопасного режима)")
        let copy = Row(KeyboardShortcut(KeyEquivalent(PhotoShortcut.copyKey), modifiers: .command),
                       "Скопировать выбранные файлы для вставки в Finder")
        let open = Row(PhotoShortcut.openFolder, "Открыть папку…")
        let folder = [open, Row(PhotoShortcut.closeFolder, "Закрыть папку")]
        let selection = [
            copy,
            Row(PhotoShortcut.keep, "Поставить или снять отметку «Оставить» (вне безопасного режима)"),
            Row("\(PhotoShortcut.ratings.lowerBound)–\(PhotoShortcut.ratings.upperBound)", "Поставить оценку"),
            Row(PhotoShortcut.clearRating, "Снять оценку"),
            remove,
        ]
        switch self {
        case .welcome:
            return [open]
        case .grid:
            return [Row(arrows, "Переместить выделение по сетке"), Row(enter, "Открыть выделенный снимок"),
                    Row(escape, "Снять выделение")] + selection + folder
        case .preview:
            return [previousOrNext, Row(escape, "Вернуться к миниатюрам")] + selection + folder
        case .fullScreen:
            return [previousOrNext, viewingControls, Row(escape, "Выйти из полноэкранного просмотра"), copy, remove]
        case .slideshow:
            return [previousOrNext, viewingControls, Row("Пробел", "Пауза или продолжение"),
                    Row(escape, "Вернуться к отбору")]
        case .comparison:
            return [Row(arrows, "Сменить сравниваемый снимок"), Row(escape, "Закрыть сравнение")]
        case .matches, .dialog:
            return [Row(escape, "Закрыть диалог")]
        case .matchPreview:
            return [previousOrNext, Row(escape, "Вернуться к группе")]
        case .series:
            return [Row("↑ ↓", "Выбрать кадр, когда список в фокусе"), remove, Row(escape, "Закрыть разбор серии")]
        case .similarSearch:
            return [Row(enter, "Открыть результаты, если они доступны"), Row(escape, "Закрыть поиск")]
        case .cleanup:
            return [Row(enter, "Подтвердить, если кнопка доступна"), Row(escape, "Отменить или вернуться назад")]
        case .working:
            return []
        }
    }
}

struct PhotoShortcutsView: View {
    let mode: PhotoShortcutMode
    @State private var showsOtherModes = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Текущий режим").font(.subheadline).foregroundStyle(.secondary)
                    section(mode)
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation { showsOtherModes.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showsOtherModes ? "chevron.down" : "chevron.right")
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                                .accessibilityHidden(true)
                            Text("Другие режимы")
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsOtherModes ? "Раскрыто" : "Свёрнуто")

                    if showsOtherModes {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(PhotoShortcutMode.allCases.filter { $0 != mode && $0 != .working }) { mode in
                                section(mode)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 460, minHeight: 380)
    }

    private func section(_ mode: PhotoShortcutMode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(mode.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
            if mode.rows.isEmpty {
                Text("В этом режиме нет сочетаний клавиш.").foregroundStyle(.secondary)
            }
            ForEach(mode.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.action)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(row.keys)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
