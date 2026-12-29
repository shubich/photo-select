import AppKit
import SwiftUI

struct PhotoAppCommands: Commands {
    static let guideWindowID = "guide"
    static let shortcutsWindowID = "shortcuts"
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("О программе «Фотоотбор»", action: showAbout)
        }
        CommandGroup(replacing: .help) {
            Button("Руководство по «Фотоотбору»") { openWindow(id: Self.guideWindowID) }
            Button("Все горячие клавиши") { openWindow(id: Self.shortcutsWindowID) }
        }
    }

    private func showAbout() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: """
                Фотоотбор помогает разобрать серию похожих снимков: сравните кадры, отметьте удачные и решите, что делать с остальными.

                Прогресс сохраняется для каждой папки. Снимки обрабатываются на Mac и не отправляются в сеть.
                """,
            attributes: [.paragraphStyle: paragraph, .foregroundColor: NSColor.labelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Фотоотбор", .credits: credits])
    }
}

struct PhotoGuideView: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Отмечайте то, что хотите оставить")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    section("1. Откройте папку", """
                        На стартовом экране «Отобрать лучшие» подскажет, как отмечать удачные снимки, а «Освободить место» предложит поиск точных дубликатов. «Продолжить последнюю сессию» восстановит сохранённый прогресс последней папки. Можно открыть папку и через ⌘O. Двойной клик по миниатюре открывает снимок, стрелки листают кадры.
                        """)
                    section("2. Отберите удачные снимки", """
                        Пробел ставит или снимает отметку «Оставить». Клавиши 1–5 ставят оценку, 0 её снимает. Чтобы применить отметку или оценку к нескольким фото, выделите диапазон с ⇧ или добавьте отдельные кадры с ⌘.
                        """)
                    section("3. Сравните похожие кадры", """
                        Выделите два фото и выберите «Для выбранных… → Сравнить снимки…». Зум и сдвиг синхронизированы. Кнопка «Разница», если она включена в настройках, подсвечивает изменения поверх эталона. В меню «Найти…» можно поискать дубликаты и похожие снимки во всей открытой папке.
                        """)
                    section("4. Проверьте список перед удалением", """
                        Выберите отбор без отметки «Оставить» или по оценке, затем нажмите «Проверить перед удалением». Отбор по умолчанию не затрагивает непросмотренные снимки без отметки и защищает все отмеченные «Оставить». При явном удалении выбранных фото отметка не защищает. Проверьте список и место назначения: по умолчанию это Корзина.
                        """)
                    section("Экспорт и восстановление", """
                        «Для выбранных… → Экспорт…» создаёт копии в другой папке. Можно выбрать сжатие и отключить встроенные метаданные для копий. В «Действия… → Журнал файловых операций…» можно восстановить доступные файлы после последнего переименования или перемещения.
                        """)
                    section("Слайд-шоу", """
                        Выберите «Действия… → Слайд-шоу…» или нажмите кнопку рядом с полноэкранным режимом. Можно показать текущую подборку, только выделенные снимки, всю папку или одну событийную стопку, если стопки включены. Пробел ставит показ на паузу, стрелки листают кадры, Esc возвращает к отбору. Показ не меняет отметки, оценки или статус «Просмотрено».
                        """)
                    section("Если хотите только просматривать и оценивать", """
                        Откройте настройки (⌘,) и включите «Безопасный режим». Чтобы поворот тоже не менял исходник, отдельно отключите «Сохранять поворот в файл».
                        """)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            Button("Все горячие клавиши") { openWindow(id: PhotoAppCommands.shortcutsWindowID) }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(12)
        }
        .frame(minWidth: 460, minHeight: 400)
    }

    private func section(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(description).fixedSize(horizontal: false, vertical: true)
        }
    }
}
