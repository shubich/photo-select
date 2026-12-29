import AppKit
import SwiftUI

func photoStep(for key: Int) -> Int? {
    switch key {
    case NSLeftArrowFunctionKey, NSUpArrowFunctionKey: return -1
    case NSRightArrowFunctionKey, NSDownArrowFunctionKey: return 1
    default: return nil
    }
}

struct WindowKeyMonitor: NSViewRepresentable {
    var copy: (() -> Bool)? = nil
    let handle: (_ key: Int, _ isRepeat: Bool) -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handle = handle
        view.copy = copy
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stopMonitoring() }

    final class MonitorView: NSView {
        var handle: ((Int, Bool) -> Bool)?
        var copy: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            // Handle shortcuts before the focused list or scroll view consumes them.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !(window.firstResponder is NSTextView) else { return event }
                let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
                if modifiers == .command,
                   [event.characters, event.charactersIgnoringModifiers].contains(where: {
                       $0?.lowercased() == "c" || $0?.lowercased() == "с"
                   }), self.copy?() == true {
                    return nil
                }
                guard modifiers.isEmpty,
                      let key = event.charactersIgnoringModifiers?.unicodeScalars.first,
                      self.handle?(Int(key.value), event.isARepeat) == true else { return event }
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
