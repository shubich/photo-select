import AppKit
import ImageIO
import PhotoSelection
import SwiftUI

struct PhotoComparisonView: View {
    let comparison: PhotoComparison
    let onStep: (Int) -> Void
    let onSwap: () -> Void
    let onClose: () -> Void
    var showsQuality = false
    var showsFileSize = false
    @AppStorage(ComparisonSettings.differenceEnabledKey) private var differenceEnabled = true
    @State private var showsDifference = false
    @State private var camera = PhotoComparisonCamera()
    @State private var difference: (request: DifferenceRequest, result: Result<PhotoDifference.Images, Error>)?

    var body: some View {
        let request = differenceEnabled && showsDifference ? DifferenceRequest(comparison) : nil
        VStack(spacing: 12) {
            HStack {
                Text("Сравнение снимков").font(.headline)
                Spacer()
                zoomButton("Уменьшить оба снимка", icon: "minus.magnifyingglass", by: 1 / 1.5)
                    .disabled(camera.zoom <= 1)
                Button("Вписать в окно") { camera = PhotoComparisonCamera() }
                    .disabled(camera.zoom <= 1)
                zoomButton("Увеличить оба снимка", icon: "plus.magnifyingglass", by: 1.5)
                    .disabled(camera.zoom >= 5)
                Spacer()
                if differenceEnabled {
                    Toggle("Разница", isOn: $showsDifference)
                        .toggleStyle(.button)
                        .help("Подсветить отличия поверх эталона")
                }
                Button("Готово", action: onClose)
            }
            HStack(spacing: 12) {
                pane(comparison.reference, request: request, isReference: true) {
                    Label(request == nil ? "Эталон" : "Разница на эталоне", systemImage: "pin.fill")
                        .font(.headline)
                    Spacer()
                }
                Divider()
                pane(comparison.candidate, request: request, isReference: false) {
                    Text("Кадр для сравнения").font(.headline)
                    Spacer()
                    Button("Сделать эталоном", action: onSwap)
                    navigationButton(-1)
                    navigationButton(1)
                }
            }
            Text(request == nil
                 ? "Стрелки меняют правый кадр. Колёсико или щипок меняют масштаб обоих снимков. Перетаскивайте фото, чтобы сравнить детали."
                 : "Оранжевым выделены отличия. Кадры совмещаются по центру без выравнивания по деталям; сдвиг камеры тоже даст подсветку.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(minWidth: 850, minHeight: 400)
        .onChange(of: differenceEnabled) { enabled in
            if !enabled { showsDifference = false }
        }
        .task(id: request) {
            guard !Task.isCancelled else { return }
            guard let request else {
                difference = nil
                return
            }
            let worker = Task.detached(priority: .userInitiated) { try request.render() }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            difference = (request, result)
        }
    }

    private func pane(_ photo: Photo, request: DifferenceRequest?, isReference: Bool,
                      @ViewBuilder controls: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(content: controls)
                .frame(minHeight: 24)
            PhotoFileLabel(photo: photo, showsSize: showsFileSize)
                .foregroundStyle(.secondary)
            comparisonImage(photo, request: request, isReference: isReference)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsQuality {
                ComparisonQualityDetails(photo: photo)
                    .font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    @ViewBuilder
    private func comparisonImage(_ photo: Photo, request: DifferenceRequest?, isReference: Bool) -> some View {
        if let request {
            if let difference, difference.request == request {
                switch difference.result {
                case .success(let images):
                    PhotoComparisonViewport(image: isReference ? images.overlay : images.candidate,
                                            name: isReference ? "Разница на эталоне: \(photo.name)" : photo.name,
                                            camera: $camera)
                        .id(request)
                case .failure(let error):
                    if isReference {
                        Text(error.localizedDescription)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    } else {
                        originalPreview(photo)
                    }
                }
            } else if isReference {
                ProgressView("Вычисляем разницу…")
            } else {
                ProgressView()
            }
        } else {
            originalPreview(photo)
        }
    }

    private func originalPreview(_ photo: Photo) -> some View {
        PhotoPreview(photo: photo, maxPixels: 3200, showsName: false, comparisonCamera: $camera)
            .id(photo.id)
    }

    private func zoomButton(_ title: String, icon: String, by multiplier: CGFloat) -> some View {
        Button {
            camera.magnify(by: multiplier)
        } label: {
            Label(title, systemImage: icon).labelStyle(.iconOnly)
        }
        .help(title)
    }

    private struct DifferenceRequest: Hashable, Sendable {
        private let reference: PhotoSortMetadata.Key
        private let candidate: PhotoSortMetadata.Key
        private let referenceTurns: Int
        private let candidateTurns: Int

        init(_ comparison: PhotoComparison) {
            reference = .init(comparison.reference)
            candidate = .init(comparison.candidate)
            referenceTurns = comparison.reference.previewQuarterTurns
            candidateTurns = comparison.candidate.previewQuarterTurns
        }

        func render() throws -> PhotoDifference.Images {
            let baseline = try load(reference.photo)
            let other = try load(candidate.photo)
            return try PhotoDifference.render(reference: baseline, candidate: other)
        }

        private func load(_ photo: Photo) throws -> CGImage {
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
                  let image = decodePhotoThumbnail(from: source, at: 0, maxPixels: PhotoDifference.maximumEdge,
                                                   quarterTurns: photo.previewQuarterTurns) else {
                throw UnreadablePhoto(name: photo.name)
            }
            return image
        }

        private struct UnreadablePhoto: LocalizedError {
            let name: String
            var errorDescription: String? { "Не удалось загрузить «\(name)» для наложения." }
        }
    }

    private func navigationButton(_ direction: Int) -> some View {
        let title = direction < 0 ? "Предыдущий кадр" : "Следующий кадр"
        return Button { onStep(direction) } label: {
            Label(title, systemImage: direction < 0 ? "chevron.left" : "chevron.right").labelStyle(.iconOnly)
        }
        .help(title)
        .disabled(!comparison.canStep(direction))
    }
}

private struct ComparisonQualityDetails: View {
    let photo: Photo
    @State private var analysis: (key: PhotoSortMetadata.Key, result: Result<PhotoSeriesQuality.Entry, Error>)?

    var body: some View {
        let key = PhotoSortMetadata.Key(photo)
        Group {
            if let analysis, analysis.key == key {
                switch analysis.result {
                case .success(let entry):
                    PhotoQualityDetails(entry: entry)
                case .failure(let error):
                    Text("Не удалось оценить качество: \(error.localizedDescription)")
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView("Оцениваем качество…")
                    .controlSize(.small)
            }
        }
        .task(id: key) {
            guard analysis?.key != key else { return }
            let worker = Task.detached(priority: .userInitiated) { try PhotoSeriesQuality.measure(key.photo) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            analysis = (key, result)
        }
    }
}

struct PhotoComparisonViewport: View {
    let image: CGImage
    let name: String
    @Binding var camera: PhotoComparisonCamera

    var body: some View {
        NativePhotoComparisonViewport(image: image, name: name, camera: $camera)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .photoViewingBackground()
    }
}

private struct NativePhotoComparisonViewport: NSViewRepresentable {
    let image: CGImage
    let name: String
    @Binding var camera: PhotoComparisonCamera

    func makeNSView(context: Context) -> Canvas {
        Canvas(image: image, name: name)
    }

    func updateNSView(_ view: Canvas, context: Context) {
        view.camera = $camera
        view.needsDisplay = true
    }

    final class Canvas: NSView {
        private let image: NSImage
        var camera: Binding<PhotoComparisonCamera>?
        private var dragPoint: CGPoint?

        init(image: CGImage, name: String) {
            self.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            super.init(frame: .zero)
            setAccessibilityRole(.image)
            setAccessibilityLabel(name)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func setFrameSize(_ newSize: NSSize) {
            let resized = newSize != frame.size
            super.setFrameSize(newSize)
            if resized { needsDisplay = true }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let camera, !bounds.isEmpty else { return }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: bounds).addClip()
            NSGraphicsContext.current?.imageInterpolation = camera.wrappedValue.actualSize ? .none : .high
            image.draw(in: camera.wrappedValue.imageRect(in: bounds, imageSize: image.size, backingScale: backingScale))
            NSGraphicsContext.restoreGraphicsState()
        }

        private var backingScale: CGFloat { window?.backingScaleFactor ?? 1 }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsDisplay = true
        }

        override func scrollWheel(with event: NSEvent) {
            if event.hasPreciseScrollingDeltas {
                // Scroll deltas use a downward Y axis; the AppKit canvas draws with Y pointing up.
                pan(by: CGSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY))
            } else if let factor = PhotoZoomMonitor.mouseWheelFactor(for: event) {
                magnify(by: factor, with: event)
            }
        }

        override func magnify(with event: NSEvent) {
            magnify(by: 1 + event.magnification, with: event)
        }

        override func mouseDown(with event: NSEvent) {
            dragPoint = convert(event.locationInWindow, from: nil)
            if event.clickCount == 2, let camera {
                camera.wrappedValue = PhotoComparisonCamera(actualSize: camera.wrappedValue.actualSize)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let previous = dragPoint {
                pan(by: CGSize(width: point.x - previous.x, height: point.y - previous.y))
            }
            dragPoint = point
        }

        override func mouseUp(with event: NSEvent) {
            dragPoint = nil
        }

        private func pan(by delta: CGSize) {
            guard let camera, !bounds.isEmpty else { return }
            camera.wrappedValue.pan(by: delta, in: bounds, imageSize: image.size, backingScale: backingScale)
        }

        private func magnify(by multiplier: CGFloat, with event: NSEvent) {
            guard let camera, !bounds.isEmpty else { return }
            camera.wrappedValue.magnify(by: multiplier, around: convert(event.locationInWindow, from: nil),
                                        in: bounds, imageSize: image.size)
        }
    }
}
