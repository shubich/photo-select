import AppKit
import SwiftUI

struct WindowFullScreen: NSViewRepresentable {
    @Binding var isFullScreen: Bool
    let request: UUID?

    func makeNSView(context: Context) -> WindowView { WindowView() }

    func updateNSView(_ view: WindowView, context: Context) {
        view.onChange = { isFullScreen = $0 }
        if let request { view.toggle(for: request) }
    }

    final class WindowView: NSView {
        var onChange: ((Bool) -> Void)?
        private var lastRequest: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else { return }
            center.addObserver(self, selector: #selector(fullScreenChanged(_:)), name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(fullScreenChanged(_:)), name: NSWindow.didExitFullScreenNotification, object: window)
            DispatchQueue.main.async { [weak self] in self?.updateFullScreen() }
        }

        func toggle(for request: UUID) {
            guard request != lastRequest, let window else { return }
            lastRequest = request
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.toggleFullScreen(nil)
            }
        }

        @objc private func fullScreenChanged(_ notification: Notification) {
            updateFullScreen()
        }

        private func updateFullScreen() {
            guard let window else { return }
            onChange?(window.styleMask.contains(.fullScreen))
        }
    }
}
