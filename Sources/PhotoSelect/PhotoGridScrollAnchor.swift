import AppKit
import SwiftUI

struct PhotoGridScrollAnchor: NSViewRepresentable {
    struct Request {
        let id = UUID()
        let row: Int
    }

    let request: Request?
    let rowHeight: CGFloat
    let rowSpacing: CGFloat

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.requestID = request?.id
        guard let request, view.handledRequestID != request.id else { return }
        let height = rowHeight
        let top = CGFloat(request.row) * (height + rowSpacing)
        DispatchQueue.main.async { [weak view] in
            guard let view, view.requestID == request.id, view.handledRequestID != request.id,
                  let scrollView = view.enclosingScrollView else { return }
            scrollView.layoutSubtreeIfNeeded()
            let clip = scrollView.contentView
            let viewport = view.convert(clip.bounds, from: clip)
            guard viewport.height > 0 else { return }
            view.handledRequestID = request.id

            let bottom = top + height
            var target = viewport
            if top < viewport.minY {
                target.origin.y = top
            } else if bottom > viewport.maxY {
                target.origin.y = min(top, bottom - viewport.height)
            }
            guard target.origin != viewport.origin else { return }
            let bounds = clip.constrainBoundsRect(clip.convert(target, from: view))
            clip.scroll(to: bounds.origin)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    final class AnchorView: NSView {
        var requestID: UUID?
        var handledRequestID: UUID?
        override var isFlipped: Bool { true }
    }
}
