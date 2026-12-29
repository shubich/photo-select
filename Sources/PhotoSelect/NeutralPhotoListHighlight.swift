import AppKit
import SwiftUI

struct NeutralPhotoListHighlight: NSViewRepresentable {
    let onClick: (() -> Void)?

    func makeNSView(context: Context) -> RowMarker { RowMarker() }

    func updateNSView(_ view: RowMarker, context: Context) {
        view.onClick = onClick
        view.disableSystemHighlight()
        view.updateClickMonitor()
    }

    static func dismantleNSView(_ view: RowMarker, coordinator: ()) { view.stopMonitoring() }

    final class RowMarker: NSView {
        var onClick: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            disableSystemHighlight()
            updateClickMonitor()
        }

        func disableSystemHighlight() {
            if let table, table.selectionHighlightStyle != .none {
                // Keep native selection and keyboard behavior; the row supplies the color.
                table.selectionHighlightStyle = .none
            }
        }

        func updateClickMonitor() {
            guard onClick != nil, window != nil else {
                stopMonitoring()
                return
            }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      let table = self.table,
                      event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty else {
                    return event
                }
                let point = table.convert(event.locationInWindow, from: nil)
                let row = table.row(for: self)
                if row >= 0, table.visibleRect.contains(point), table.row(at: point) == row {
                    // Let AppKit finish selecting the row before reopening its preview.
                    DispatchQueue.main.async { [weak self] in self?.onClick?() }
                }
                return event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private var table: NSTableView? {
            var ancestor = superview
            while let view = ancestor {
                if let table = view as? NSTableView { return table }
                ancestor = view.superview
            }
            return nil
        }
    }
}
