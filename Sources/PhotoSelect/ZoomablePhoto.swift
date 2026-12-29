import AppKit
import PhotoSelection
import SwiftUI

struct ZoomablePhoto: View {
    let image: CGImage
    let name: String
    var showsControls = true
    var usesViewingBackground = true
    var favoriteButton: PhotoFavoriteButton? = nil
    var onRotate: ((PhotoRotation) -> Void)? = nil
    var onInfo: (() -> Void)? = nil
    var onRevealInFinder: (() -> Void)? = nil
    var onSlideshow: (() -> Void)? = nil
    var onFullScreen: (() -> Void)? = nil
    var removeButton: PhotoRemoveButton? = nil
    var onPhotoClick: (() -> Void)? = nil
    @State private var request: ZoomRequest?

    var body: some View {
        VStack(spacing: 0) {
            NativePhotoViewport(image: image, name: name, request: request, onPhotoClick: onPhotoClick)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .photoViewingBackground(enabledForViewport: usesViewingBackground)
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
            if let removeButton { removeButton }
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
            if let onSlideshow {
                PhotoSlideshowButton(action: onSlideshow)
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

struct PhotoRemoveButton: View {
    let canRemove: Bool
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label("Удалить", systemImage: "trash")
        }
        .help("Проверить перенос выбранного снимка (Delete / Backspace)")
        .disabled(!canRemove)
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
    let onPhotoClick: (() -> Void)?

    final class Coordinator {
        var lastRequest: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PhotoZoomScrollView {
        PhotoZoomScrollView(image: image, name: name)
    }

    func updateNSView(_ view: PhotoZoomScrollView, context: Context) {
        view.onPhotoClick = onPhotoClick
        guard let request, request.id != context.coordinator.lastRequest else { return }
        context.coordinator.lastRequest = request.id
        if let multiplier = request.multiplier {
            view.zoom(by: multiplier)
        } else {
            view.resetZoom()
        }
    }
}

private final class PhotoZoomScrollView: NSScrollView, NSGestureRecognizerDelegate {
    private var dragPoint: CGPoint?
    private lazy var photoClick = NSClickGestureRecognizer(target: self, action: #selector(handlePhotoClick))
    var onPhotoClick: (() -> Void)? {
        didSet {
            if (oldValue == nil) != (onPhotoClick == nil) {
                photoClick.isEnabled = onPhotoClick != nil
            }
        }
    }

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
        photoView.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(dragPhoto(_:))))
        photoClick.delegate = self
        photoClick.isEnabled = false
        photoView.addGestureRecognizer(photoClick)
        documentView = photoView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: NSGestureRecognizer) -> Bool {
        guard gestureRecognizer === photoClick, otherGestureRecognizer.view === photoClick.view else { return false }
        return otherGestureRecognizer is NSPanGestureRecognizer ||
            (otherGestureRecognizer as? NSClickGestureRecognizer)?.numberOfClicksRequired == 2
    }

    @objc private func handlePhotoClick() {
        onPhotoClick?()
    }

    override func tile() {
        super.tile()
        guard let documentView, documentView.frame.size != contentView.frame.size else { return }
        // The unscaled document fills the viewport so a magnification of 1 always fits the photo.
        documentView.setFrameSize(contentView.frame.size)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let factor = PhotoZoomMonitor.mouseWheelFactor(for: event) else {
            super.scrollWheel(with: event)
            return
        }
        let point = contentView.convert(event.locationInWindow, from: nil)
        setMagnification(magnification * factor, centeredAt: point)
    }

    @objc private func dragPhoto(_ gesture: NSPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            dragPoint = point
        case .changed:
            if let dragPoint, magnification > minMagnification {
                pan(from: dragPoint, to: point)
            }
            dragPoint = point
        default:
            dragPoint = nil
        }
    }

    private func pan(from start: CGPoint, to end: CGPoint) {
        let clip = contentView
        // Convert both points against the current viewport so scrolling doesn't affect the drag delta.
        let from = clip.convert(start, from: self)
        let to = clip.convert(end, from: self)
        var proposed = clip.bounds
        proposed.origin.x += from.x - to.x
        proposed.origin.y += from.y - to.y
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(clip)
    }

    func zoom(by multiplier: CGFloat) {
        let bounds = contentView.bounds
        setMagnification(magnification * multiplier, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    @objc func resetZoom() {
        magnification = minMagnification
    }
}
