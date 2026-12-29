import AppKit
import PhotoSelection
import SwiftUI

struct PhotoRedactionSheet: View {
    let photo: Photo
    @Binding var fileWriteInProgress: Bool
    let onSaved: (URL) async -> String?
    let onClose: () -> Void

    @State private var preview: Preview?
    @State private var regions: [PhotoRedaction.Region] = []
    @State private var selection: UUID?
    @State private var zoom: CGFloat = 1
    @State private var copyFormat: PhotoRedaction.CopyFormat = .jpeg
    @State private var detection: Detection?
    @State private var completedDetections: Set<Detection> = []
    @State private var saving = false
    @State private var error: String?
    @State private var savedCopy: URL?

    private struct Preview: Sendable {
        let image: CGImage
        let blurred: CGImage
    }

    private enum Detection: Hashable, Sendable {
        case faces, licensePlates
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Скрыть детали").font(.title2.bold())
            Text(verbatim: photo.name).lineLimit(1).truncationMode(.middle)
            Text("Тяните область за середину, за синие точки меняйте размер, а чуть снаружи углов — поворачивайте. Для конфиденциальных деталей лучше использовать непрозрачную заливку.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let preview {
                RedactionCanvas(image: preview.image, blurred: preview.blurred, zoom: zoom,
                                regions: $regions, selection: $selection)
                    .background {
                        PhotoZoomMonitor(wheel: .mouse, zoom: changeZoom)
                            .allowsHitTesting(false)
                    }
                    .disabled(saving)
                    .allowsHitTesting(!saving)
                viewControls
                tools
            } else {
                Group {
                    if error == nil { ProgressView("Открываем снимок…") }
                    else { Text("Редактор недоступен для этого снимка.") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if !completedDetections.isEmpty {
                Text("Проверьте снимок перед сохранением: распознавание может пропустить детали.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let savedCopy {
                HStack {
                    Text("Копия сохранена: \(savedCopy.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                    Button("Показать в Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([savedCopy])
                    }
                }
            }
            HStack {
                Picker("Формат копии", selection: $copyFormat) {
                    Text("JPEG (меньше файл)").tag(PhotoRedaction.CopyFormat.jpeg)
                    Text("PNG (без потерь)").tag(PhotoRedaction.CopyFormat.png)
                }
                .fixedSize()
                .disabled(saving)
                .help("Без метаданных съёмки. Оригинал не изменяется.")
                Spacer()
                Button("Закрыть", action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .disabled(saving)
                Button("Сохранить копию…", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(preview == nil || regions.isEmpty || saving || detection != nil)
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 860, minHeight: 540, idealHeight: 660)
        .interactiveDismissDisabled(saving)
        .task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let image = try PhotoRedaction.load(photo, maxPixels: 1800)
                    return Preview(image: image, blurred: try PhotoRedaction.blurred(image))
                }.value
                guard !Task.isCancelled else { return }
                preview = result
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .task(id: detection) {
            if let detection, let preview { await find(detection, in: preview.image) }
        }
    }

    private var viewControls: some View {
        HStack {
            Button { changeZoom(by: 1 / 1.5) } label: {
                Label("Уменьшить снимок", systemImage: "minus.magnifyingglass").labelStyle(.iconOnly)
            }
            .disabled(zoom == 1)
            Button { changeZoom(by: 1.5) } label: {
                Label("Увеличить снимок", systemImage: "plus.magnifyingglass").labelStyle(.iconOnly)
            }
            .disabled(zoom == 4)
            Button("По размеру окна") { zoom = 1 }
                .disabled(zoom == 1)
            Text("\(Int((zoom * 100).rounded()))%").monospacedDigit()
            Spacer()
            if let index = regions.firstIndex(where: { $0.id == selection }) {
                Slider(value: $regions[index].angle, in: PhotoRedaction.Region.angleRange, step: 1) { Text("Угол области") }
                    .frame(width: 220)
                Text("\(Int(regions[index].angle.rounded()))°")
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
                Button("Сбросить угол") { regions[index].angle = 0 }
                    .disabled(regions[index].angle == 0)
            }
        }
        .disabled(saving)
    }

    private func changeZoom(by factor: Double) {
        zoom = min(max(zoom * factor, 1), 4)
    }

    private var tools: some View {
        HStack {
            Button("Добавить область") {
                let region = PhotoRedaction.Region(rect: CGRect(x: 0.35, y: 0.4, width: 0.3, height: 0.2))
                regions.append(region)
                selection = nil
            }
            Button(detection == .faces ? "Ищем лица…" : "Найти лица") { detection = .faces }
                .disabled(detection != nil || completedDetections.contains(.faces))
            Button(detection == .licensePlates ? "Ищем номера…" : "Найти номера") { detection = .licensePlates }
                .disabled(detection != nil || completedDetections.contains(.licensePlates))
                .help("Локальный поиск российских и белорусских автомобильных номеров")
            Spacer()
            if !regions.isEmpty {
                Picker("Область", selection: $selection) {
                    Text("Не выбрана").tag(nil as UUID?)
                    ForEach(Array(regions.enumerated()), id: \.element.id) { index, region in
                        Text("\(index + 1)").tag(Optional(region.id))
                    }
                }
                .fixedSize()
            }
            if let index = regions.firstIndex(where: { $0.id == selection }) {
                Picker("Эффект", selection: $regions[index].effect) {
                    Text("Заливка").tag(PhotoRedaction.Effect.cover)
                    Text("Размытие").tag(PhotoRedaction.Effect.blur)
                }
                .fixedSize()
                Button {
                    regions.removeAll { $0.id == selection }
                    selection = nil
                } label: {
                    Label("Удалить область", systemImage: "trash").labelStyle(.iconOnly)
                }
                .help("Удалить область")
            }
        }
        .disabled(saving)
    }

    private func find(_ kind: Detection, in image: CGImage) async {
        error = nil
        defer { detection = nil }
        let photo = photo
        do {
            let suggestions = try await Task.detached(priority: .userInitiated) {
                switch kind {
                case .faces: try PhotoRedaction.faces(in: image)
                case .licensePlates: try PhotoRedaction.licensePlates(in: photo)
                }
            }.value
            guard !Task.isCancelled else { return }
            completedDetections.insert(kind)
            regions.append(contentsOf: suggestions)
            if suggestions.isEmpty {
                error = kind == .faces ? "Лица не найдены. Области можно добавить вручную."
                    : "Номера не найдены. Области можно добавить вручную."
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = kind == .faces ? "Не удалось найти лица: \(error.localizedDescription)"
                : "Не удалось найти номера: \(error.localizedDescription)"
        }
    }

    private func save() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = photo.url.deletingLastPathComponent()
        panel.prompt = "Сохранить копию"
        panel.message = "Выберите папку для копии без метаданных съёмки. Оригинал не изменится."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let areas = regions
        let format = copyFormat
        saving = true
        fileWriteInProgress = true
        error = nil
        Task {
            defer { saving = false; fileWriteInProgress = false }
            do {
                let copy = try await Task.detached(priority: .userInitiated) {
                    try PhotoRedaction.saveCopy(of: photo, regions: areas, in: folder, format: format)
                }.value
                savedCopy = copy
                if let issue = await onSaved(copy) {
                    error = "Копия сохранена, но не удалось обновить открытую папку: \(issue)"
                }
            } catch {
                self.error = "Не удалось сохранить копию: \(error.localizedDescription)"
            }
        }
    }
}

private struct RedactionCanvas: View {
    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }
    }

    let image: CGImage
    let blurred: CGImage
    let zoom: CGFloat
    @Binding var regions: [PhotoRedaction.Region]
    @Binding var selection: UUID?
    @State private var pending: CGRect?
    @State private var original: CGRect?

    private let coordinateSpace = "redactionCanvas"

    var body: some View {
        GeometryReader { geometry in
            let ratio = min(geometry.size.width / CGFloat(image.width), geometry.size.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * ratio * zoom, height: CGFloat(image.height) * ratio * zoom)
            if size.width > 0, size.height > 0 {
                ScrollView([.horizontal, .vertical], showsIndicators: zoom > 1) {
                    canvas(size)
                        .frame(width: max(size.width, geometry.size.width),
                               height: max(size.height, geometry.size.height))
                }
                .clipped()
            }
        }
        .background(.black)
    }

    private func canvas(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1, orientation: .up)
                .resizable()
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(drawGesture(size))
                .accessibilityLabel("Снимок: области редактирования")
            Image(decorative: blurred, scale: 1, orientation: .up)
                .resizable()
                .frame(width: size.width, height: size.height)
                .mask {
                    ZStack(alignment: .topLeading) {
                        ForEach(regions.filter { $0.effect == .blur }) { region in
                            shape(for: region, in: size)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                }
                .allowsHitTesting(false)
            ZStack(alignment: .topLeading) {
                ForEach(regions.filter { $0.effect == .cover }) { region in
                    shape(for: region, in: size)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .allowsHitTesting(false)
            ForEach(regions) { region in
                let rect = region.rect(in: size)
                Rectangle()
                    .strokeBorder(region.id == selection ? Color.accentColor : .clear, lineWidth: 1)
                    .frame(width: rect.width, height: rect.height)
                    .contentShape(Rectangle())
                    .gesture(moveGesture(region, size))
                    .rotationEffect(.degrees(region.angle))
                    .position(x: rect.midX, y: rect.midY)
            }
            if let pending {
                let rect = pending.applying(.init(scaleX: size.width, y: size.height))
                Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
            if let region = regions.first(where: { $0.id == selection }) {
                let rect = region.rect(in: size)
                let rotation = region.rotation
                ForEach(Corner.allCases, id: \.self) { corner in
                    let point = cornerPosition(corner, of: rect, rotation: rotation)
                    let offset = CGPoint(x: corner.isLeft ? -20 : 20, y: corner.isTop ? -20 : 20).applying(rotation)
                    let handle = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
                    RedactionRotationHandle(centerOffset: CGSize(width: rect.midX - handle.x,
                                                                 height: rect.midY - handle.y)) { previous, current in
                        if let index = regions.firstIndex(where: { $0.id == region.id }) {
                            regions[index].rotate(from: previous, to: current)
                        }
                    }
                    .frame(width: 18, height: 18)
                    .position(handle)
                }
                .id(region.id)
                ForEach(Corner.allCases, id: \.self) { corner in
                    let point = cornerPosition(corner, of: rect, rotation: rotation)
                    Circle().fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                        .gesture(resizeGesture(region, corner, size))
                        .position(point)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: coordinateSpace)
    }

    private func shape(for region: PhotoRedaction.Region, in size: CGSize) -> some View {
        let rect = region.rect(in: size)
        return Rectangle().fill(.black)
            .frame(width: rect.width, height: rect.height)
            .rotationEffect(.degrees(region.angle))
            .position(x: rect.midX, y: rect.midY)
    }

    private func cornerPosition(_ corner: Corner, of rect: CGRect, rotation: CGAffineTransform) -> CGPoint {
        let offset = CGPoint(x: corner.isLeft ? -rect.width / 2 : rect.width / 2,
                             y: corner.isTop ? -rect.height / 2 : rect.height / 2)
            .applying(rotation)
        return CGPoint(x: rect.midX + offset.x, y: rect.midY + offset.y)
    }

    private func clamped(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }

    private func drawGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
            .onChanged { value in
                let x1 = clamped(value.startLocation.x / size.width, 0, 1)
                let y1 = clamped(value.startLocation.y / size.height, 0, 1)
                let x2 = clamped(value.location.x / size.width, 0, 1)
                let y2 = clamped(value.location.y / size.height, 0, 1)
                pending = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
            }
            .onEnded { _ in
                defer { pending = nil }
                selection = nil
                guard let pending, pending.width * size.width >= 5, pending.height * size.height >= 5 else { return }
                let region = PhotoRedaction.Region(rect: pending)
                regions.append(region)
            }
    }

    private func moveGesture(_ region: PhotoRedaction.Region, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
            .onChanged { value in
                let start = original ?? region.rect(in: size)
                original = start
                selection = region.id
                let rotated = start.applying(region.rotation)
                let insetX = min(rotated.width, size.width) / 2
                let insetY = min(rotated.height, size.height) / 2
                let x = clamped(start.midX + value.translation.width, min(insetX, start.midX),
                                max(size.width - insetX, start.midX))
                let y = clamped(start.midY + value.translation.height, min(insetY, start.midY),
                                max(size.height - insetY, start.midY))
                update(region.id, rect: start.offsetBy(dx: x - start.midX, dy: y - start.midY), in: size)
            }
            .onEnded { _ in original = nil }
    }

    private func resizeGesture(_ region: PhotoRedaction.Region, _ corner: Corner, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpace))
            .onChanged { value in
                let start = original ?? region.rect(in: size)
                original = start
                let rotation = region.rotation
                let handle = cornerPosition(corner, of: start, rotation: rotation)
                let x = clamped(handle.x + value.translation.width, min(0, handle.x), max(size.width, handle.x))
                let y = clamped(handle.y + value.translation.height, min(0, handle.y), max(size.height, handle.y))
                let local = CGPoint(x: x - handle.x, y: y - handle.y).applying(rotation.inverted())
                let widthChange = max(corner.isLeft ? -local.x : local.x, min(0, 5 - start.width))
                let heightChange = max(corner.isTop ? -local.y : local.y, min(0, 5 - start.height))
                let width = start.width + widthChange
                let height = start.height + heightChange
                let offset = CGPoint(x: (corner.isLeft ? -widthChange : widthChange) / 2,
                                     y: (corner.isTop ? -heightChange : heightChange) / 2).applying(rotation)
                let center = CGPoint(x: start.midX + offset.x, y: start.midY + offset.y)
                guard (0...size.width).contains(center.x), (0...size.height).contains(center.y) else { return }
                update(region.id, rect: CGRect(x: center.x - width / 2, y: center.y - height / 2,
                                              width: width, height: height), in: size)
            }
            .onEnded { _ in original = nil }
    }

    private func update(_ id: UUID, rect: CGRect, in size: CGSize) {
        if let index = regions.firstIndex(where: { $0.id == id }) {
            regions[index].rect = rect.applying(.init(scaleX: 1 / size.width, y: 1 / size.height))
        }
    }
}

private struct RedactionRotationHandle: NSViewRepresentable {
    let centerOffset: CGSize
    let rotate: (CGVector, CGVector) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> HandleView { HandleView() }

    func updateNSView(_ view: HandleView, context: Context) {
        view.centerOffset = centerOffset
        view.rotate = rotate
        if view.isEnabled != isEnabled {
            view.isEnabled = isEnabled
            view.window?.invalidateCursorRects(for: view)
        }
    }

    final class HandleView: NSView {
        override var isFlipped: Bool { true }

        var centerOffset: CGSize = .zero
        var rotate: ((CGVector, CGVector) -> Void)?
        var isEnabled = true
        private var drag: (pivot: CGPoint, previous: CGPoint)?

        private static let rotationCursor = NSCursor(
            image: NSImage(size: NSSize(width: 22, height: 22), flipped: false) { _ in
                let arrow = NSBezierPath()
                arrow.appendArc(withCenter: NSPoint(x: 11, y: 11), radius: 6,
                                startAngle: 45, endAngle: 330, clockwise: false)
                arrow.move(to: NSPoint(x: 12, y: 7))
                arrow.line(to: NSPoint(x: 16, y: 8))
                arrow.line(to: NSPoint(x: 17, y: 3.5))
                arrow.lineCapStyle = .round
                arrow.lineJoinStyle = .round
                NSColor.black.setStroke()
                arrow.lineWidth = 3.5
                arrow.stroke()
                NSColor.white.setStroke()
                arrow.lineWidth = 1.5
                arrow.stroke()
                return true
            },
            hotSpot: NSPoint(x: 11, y: 11)
        )

        override func hitTest(_ point: NSPoint) -> NSView? {
            isEnabled ? super.hitTest(point) : nil
        }

        override func resetCursorRects() {
            if isEnabled, !visibleRect.isEmpty {
                addCursorRect(visibleRect, cursor: Self.rotationCursor)
            }
        }

        override func mouseDown(with event: NSEvent) {
            let pivot = convert(CGPoint(x: bounds.midX + centerOffset.width,
                                        y: bounds.midY + centerOffset.height), to: nil)
            drag = (pivot, event.locationInWindow)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let drag else { return }
            let point = event.locationInWindow
            guard point != drag.pivot else { return }
            Self.rotationCursor.set()
            self.drag = (drag.pivot, point)
            func direction(_ point: CGPoint) -> CGVector {
                CGVector(dx: point.x - drag.pivot.x, dy: drag.pivot.y - point.y)
            }
            rotate?(direction(drag.previous), direction(point))
        }

        override func mouseUp(with event: NSEvent) {
            drag = nil
            if !visibleRect.contains(convert(event.locationInWindow, from: nil)) {
                NSCursor.arrow.set()
            }
        }
    }
}
