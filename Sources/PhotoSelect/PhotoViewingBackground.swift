import AppKit
import SwiftUI

enum PhotoViewingBackground: String {
    case black, gray, system

    static let enabledKey = "photoViewingBackgroundEnabled"
    static let styleKey = "photoViewingBackgroundStyle"
    static let defaultStyle: Self = .gray

    fileprivate var color: Color {
        switch self {
        case .black: .black
        case .gray: Color(white: 0.18)
        case .system: Color(nsColor: .windowBackgroundColor)
        }
    }
}

private struct PhotoViewingBackgroundModifier: ViewModifier {
    let fullScreen: Bool
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PhotoViewingBackground.enabledKey) private var enabled = false
    @AppStorage(PhotoViewingBackground.styleKey) private var style = PhotoViewingBackground.defaultStyle

    func body(content: Content) -> some View {
        let customStyle = enabled ? style : nil
        if fullScreen {
            content
                .environment(\.colorScheme, customStyle == .system ? colorScheme : .dark)
                .background { customStyle?.color ?? .black }
        } else {
            content.background { customStyle?.color ?? .clear }
        }
    }
}

extension View {
    @ViewBuilder func photoViewingBackground(fullScreen: Bool = false, enabledForViewport: Bool = true) -> some View {
        if enabledForViewport {
            modifier(PhotoViewingBackgroundModifier(fullScreen: fullScreen))
        } else {
            self
        }
    }
}
