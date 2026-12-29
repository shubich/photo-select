import AppKit
import SwiftUI

struct NeutralPhotoListHighlight: NSViewRepresentable {
    func makeNSView(context: Context) -> RowMarker { RowMarker() }

    func updateNSView(_ view: RowMarker, context: Context) {
        view.disableSystemHighlight()
    }

    final class RowMarker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            disableSystemHighlight()
        }

        func disableSystemHighlight() {
            var ancestor = superview
            while let view = ancestor {
                if let table = view as? NSTableView {
                    if table.selectionHighlightStyle != .none {
                        // Keep native selection and keyboard behavior; the row supplies the color.
                        table.selectionHighlightStyle = .none
                    }
                    return
                }
                ancestor = view.superview
            }
        }
    }
}
