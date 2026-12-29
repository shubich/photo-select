import AppKit
import SwiftUI

struct PhotoZoomMonitor: NSViewRepresentable {
    enum Wheel {
        case command, mouse
    }

    var wheel: Wheel = .command
    let zoom: (Double) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.wheel = wheel
        view.zoom = isEnabled ? zoom : nil
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stopMonitoring() }

    static func mouseWheelFactor(for event: NSEvent) -> Double? {
        let delta = event.scrollingDeltaY
        guard !event.hasPreciseScrollingDeltas, delta != 0 else { return nil }
        return pow(1.12, min(max(delta, -3), 3))
    }

    final class MonitorView: NSView {
        var wheel: Wheel = .command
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
                } else if self.wheel == .mouse {
                    guard let factor = PhotoZoomMonitor.mouseWheelFactor(for: event) else { return event }
                    zoom(factor)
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
