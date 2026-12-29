import AppKit
import SwiftUI

struct PhotoSearchField: NSViewRepresentable {
    @Binding var text: String
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> NSSearchField {
        let field = PaddedSearchField()
        field.controlSize = .large
        field.placeholderString = "Поиск по фото"
        field.toolTip = "Имя файла, камера, объектив, дата съёмки или формат"
        field.setAccessibilityLabel("Поиск по имени и метаданным")
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        field.isEnabled = isEnabled
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    private final class PaddedSearchField: NSSearchField {
        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            size.height += 4
            return size
        }
    }

    final class Coordinator: NSObject {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        @objc func searchChanged(_ field: NSSearchField) {
            let value = field.stringValue
            if text.wrappedValue != value { text.wrappedValue = value }
        }
    }
}
