import AppKit
import PhotoSelection
import SwiftUI

enum PhotoGridLayout {
    static let spacing: CGFloat = 8
    static let padding: CGFloat = 8

    static func tileWidth(for columns: Int, in viewportWidth: CGFloat) -> CGFloat {
        let contentWidth = viewportWidth - 2 * padding - CGFloat(columns - 1) * spacing
        return floor(contentWidth / CGFloat(columns))
    }

    static func columnCount(for tileWidth: CGFloat, in viewportWidth: CGFloat) -> Int {
        let contentWidth = viewportWidth - 2 * padding
        return max(1, Int(floor((contentWidth + spacing) / (tileWidth + spacing))))
    }
}

struct PhotoGrid<Actions: View>: View {
    let photos: [Photo]
    let selection: PhotoListSelection
    let tags: PhotoTags?
    let tileWidth: CGFloat
    let columnCount: Int
    let isVisible: Bool
    let onOpen: (URL) -> Void
    let onSelect: (URL, NSEvent.ModifierFlags) -> URL?
    @ViewBuilder let actions: (Photo) -> Actions

    @State private var lastVisibleSelection: URL?
    @State private var scrollRequest: PhotoGridScrollAnchor.Request?

    private var tileHeight: CGFloat { (tileWidth - 8) * 0.75 + 8 }

    var body: some View {
        let spacing = PhotoGridLayout.spacing
        let rowWidth = CGFloat(columnCount) * (tileWidth + spacing) - spacing
        let rowCount = (photos.count + columnCount - 1) / columnCount
        let gridHeight = CGFloat(rowCount) * tileHeight + CGFloat(max(0, rowCount - 1)) * spacing
        ScrollView {
            LazyVStack(spacing: spacing) {
                ForEach(0..<rowCount, id: \.self) { row in
                    let start = row * columnCount
                    let end = min(start + columnCount, photos.count)
                    HStack(spacing: spacing) {
                        ForEach(photos[start..<end]) { photo in
                            tile(photo)
                        }
                    }
                    .frame(width: rowWidth, height: tileHeight, alignment: .leading)
                }
            }
            .frame(height: gridHeight, alignment: .top)
            .background(alignment: .topLeading) {
                PhotoGridScrollAnchor(
                    request: isVisible ? scrollRequest : nil,
                    rowHeight: tileHeight,
                    rowSpacing: spacing
                )
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .padding(PhotoGridLayout.padding)
        }
        .onAppear {
            if isVisible { scrollToSelection(selection.preview) }
        }
        .onChange(of: isVisible) { visible in
            if !visible {
                scrollRequest = nil
            } else if lastVisibleSelection != selection.preview {
                scrollToSelection(selection.preview)
            }
        }
        .onChange(of: selection.preview) { id in
            // The callback carries the new selection; the captured view can still hold the previous one.
            if isVisible, lastVisibleSelection != id { scrollToSelection(id) }
        }
        .onChange(of: photos.map(\.id)) { _ in
            if isVisible { scrollToSelection(selection.preview) }
        }
    }

    private func scrollToSelection(_ id: URL?) {
        lastVisibleSelection = id
        let index = id.flatMap { selected in photos.firstIndex(where: { $0.id == selected }) }
        scrollRequest = index.map { PhotoGridScrollAnchor.Request(row: $0 / columnCount) }
    }

    private func tile(_ photo: Photo) -> some View {
        let selected = selection.ids.contains(photo.id)
        let current = selection.preview == photo.id
        let shape = RoundedRectangle(cornerRadius: 6)
        let status = photo.keep ? "Оставить" : photo.isReviewed ? "Просмотрено" : "Не просмотрено"
        let rating = photo.rating.map { "Оценка: \($0) из 5" } ?? "Без оценки"
        let photoTags = tags?.tags(for: photo.url) ?? []
        let tagNames = photoTags.map(\.name).joined(separator: ", ")
        return Button {
            scrollRequest = nil
            let event = NSApp.currentEvent
            let modifiers = event?.modifierFlags ?? []
            if let event, (event.type == .leftMouseUp || event.type == .leftMouseDown), event.clickCount == 2,
               modifiers.intersection([.shift, .command, .option, .control]).isEmpty {
                lastVisibleSelection = photo.id
                onOpen(photo.id)
            } else {
                // A click started in the grid; keep its scroll position even when the active tile changes.
                lastVisibleSelection = onSelect(photo.id, modifiers)
            }
        } label: {
            PhotoThumbnail(url: photo.url, width: tileWidth - 8, height: tileHeight - 8,
                           quarterTurns: photo.previewQuarterTurns)
                .id(photo.fileVersion)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) {
                        Image(systemName: photo.keep ? "checkmark.circle.fill" : photo.isReviewed ? "circle" : "circle.dotted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(photo.keep ? Color.accentColor : .gray)
                            .frame(width: 18, height: 18)
                        Spacer(minLength: 0)
                        if !photoTags.isEmpty {
                            PhotoTagBadges(tags: photoTags)
                                .modifier(PhotoGridBadge())
                                .accessibilityHidden(true)
                        }
                        if let stars = photo.rating {
                            Text("\(stars) ★").monospacedDigit().modifier(PhotoGridBadge())
                        }
                    }
                    .padding(3)
                }
                .padding(4)
                .background(selected ? Color.primary.opacity(0.16) : Color.clear, in: shape)
                .overlay { shape.strokeBorder(Color.accentColor.opacity(current ? 1 : selected ? 0.45 : 0),
                                              lineWidth: current ? 2 : 1) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu { actions(photo) }
        .help(photoTags.isEmpty ? photo.name : "\(photo.name)\nТеги: \(tagNames)")
        .accessibilityLabel(photo.name)
        .accessibilityValue(photoTags.isEmpty ? "\(status), \(rating)" : "\(status), \(rating). Теги: \(tagNames)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PhotoGridBadge: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(.black.opacity(0.75), in: Capsule())
    }
}
