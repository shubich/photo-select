import AppKit
import PhotoSelection
import SwiftUI

struct ZoomablePhoto: View {
    let image: CGImage
    let name: String
    var showsControls = true
    var favoriteButton: PhotoFavoriteButton? = nil
    var onRotate: ((PhotoRotation) -> Void)? = nil
    var onInfo: (() -> Void)? = nil
    var onRevealInFinder: (() -> Void)? = nil
    var onFullScreen: (() -> Void)? = nil
    @State private var request: ZoomRequest?

    var body: some View {
        VStack(spacing: 0) {
            NativePhotoViewport(image: image, name: name, request: request)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsControls { controls.padding(.vertical, 8) }
        }
    }

    private var controls: some View {
        HStack {
            if let favoriteButton { favoriteButton }
            Button {
                request = ZoomRequest(multiplier: 1 / 1.5)
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("Уменьшить снимок")
            .accessibilityLabel("Уменьшить снимок")
            Button {
                request = ZoomRequest(multiplier: 1.5)
            } label: {
                Label("Увеличить", systemImage: "plus.magnifyingglass")
                    .labelStyle(.iconOnly)
            }
            .help("Увеличить снимок")
            Button("По размеру окна") {
                request = ZoomRequest(multiplier: nil)
            }
            if let onRotate {
                Divider().frame(height: 16)
                PhotoRotationButtons(onRotate: onRotate)
            }
            if let onInfo {
                Divider().frame(height: 16)
                PhotoInfoButton(action: onInfo)
            }
            if let onRevealInFinder {
                PhotoFinderButton(action: onRevealInFinder)
            }
            if let onFullScreen {
                Button(action: onFullScreen) {
                    Label("На весь экран", systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly)
                }
                .help("На весь экран")
            }
        }
    }
}

struct PhotoFinderButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Показать в Finder", systemImage: "folder")
                .labelStyle(.iconOnly)
        }
        .help("Показать в Finder")
    }
}

struct PhotoFavoriteButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        let title = isFavorite ? "Убрать из избранного" : "Добавить в избранное"
        Button(action: action) {
            Label(title, systemImage: isFavorite ? "star.fill" : "star")
                .labelStyle(.iconOnly)
                .foregroundStyle(isFavorite ? Color.yellow : Color.primary)
        }
        .help(title)
    }
}

struct PhotoRotationButtons: View {
    let onRotate: (PhotoRotation) -> Void

    var body: some View {
        Group {
            Button {
                onRotate(.left)
            } label: {
                Image(systemName: "rotate.left")
            }
            .help("Повернуть исходный файл влево на 90°")
            .accessibilityLabel("Повернуть снимок влево на 90°")
            Button {
                onRotate(.right)
            } label: {
                Image(systemName: "rotate.right")
            }
            .help("Повернуть исходный файл вправо на 90°")
            .accessibilityLabel("Повернуть снимок вправо на 90°")
        }
    }
}

private struct ZoomRequest: Identifiable {
    let id = UUID()
    let multiplier: CGFloat?
}

private struct NativePhotoViewport: NSViewRepresentable {
    let image: CGImage
    let name: String
    let request: ZoomRequest?

    final class Coordinator {
        var lastRequest: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PhotoZoomScrollView {
        PhotoZoomScrollView(image: image, name: name)
    }

    func updateNSView(_ view: PhotoZoomScrollView, context: Context) {
        guard let request, request.id != context.coordinator.lastRequest else { return }
        context.coordinator.lastRequest = request.id
        if let multiplier = request.multiplier {
            view.zoom(by: multiplier)
        } else {
            view.resetZoom()
        }
    }
}

private final class PhotoZoomScrollView: NSScrollView {
    init(image: CGImage, name: String) {
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = true
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 5

        let photoView = NSImageView(image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
        photoView.imageScaling = .scaleProportionallyUpOrDown
        photoView.setAccessibilityLabel(name)
        let reset = NSClickGestureRecognizer(target: self, action: #selector(resetZoom))
        reset.numberOfClicksRequired = 2
        photoView.addGestureRecognizer(reset)
        documentView = photoView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func tile() {
        super.tile()
        guard let documentView, documentView.frame.size != contentView.frame.size else { return }
        // The unscaled document fills the viewport so a magnification of 1 always fits the photo.
        documentView.setFrameSize(contentView.frame.size)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard !event.hasPreciseScrollingDeltas, delta != 0 else {
            super.scrollWheel(with: event)
            return
        }
        let step = min(max(delta, -3), 3)
        let point = contentView.convert(event.locationInWindow, from: nil)
        setMagnification(magnification * pow(1.12, step), centeredAt: point)
    }

    func zoom(by multiplier: CGFloat) {
        let bounds = contentView.bounds
        setMagnification(magnification * multiplier, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    @objc func resetZoom() {
        magnification = minMagnification
    }
}
