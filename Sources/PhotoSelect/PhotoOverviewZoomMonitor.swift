import AppKit
import SwiftUI

struct PhotoOverviewZoomMonitor: NSViewRepresentable {
    let zoom: (Double) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) { view.zoom = zoom }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stopMonitoring() }

    final class MonitorView: NSView {
        var zoom: ((Double) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      self.visibleRect.contains(self.convert(event.locationInWindow, from: nil)),
                      let zoom = self.zoom else { return event }
                if event.type == .magnify {
                    zoom(1 + event.magnification)
                } else {
                    guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
                          event.scrollingDeltaY != 0 else { return event }
                    if event.momentumPhase.isEmpty {
                        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.02 : 1)
                        zoom(pow(1.12, step))
                    }
                }
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
