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
    let tileWidth: CGFloat
    let columnCount: Int
    let isVisible: Bool
    let onOpen: (URL) -> Void
    let onSelect: (URL, NSEvent.ModifierFlags) -> URL?
    @ViewBuilder let actions: (Photo) -> Actions

    @State private var lastVisibleSelection: URL?

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(tileWidth), spacing: PhotoGridLayout.spacing), count: columnCount)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: PhotoGridLayout.spacing) {
                    ForEach(photos) { photo in
                        tile(photo)
                            .id(photo.id)
                    }
                }
                .padding(PhotoGridLayout.padding)
            }
            .onAppear {
                if isVisible { scrollToSelection(using: proxy) }
            }
            .onChange(of: isVisible) { visible in
                if visible, lastVisibleSelection != selection.preview { scrollToSelection(using: proxy) }
            }
            .onChange(of: selection.preview) { id in
                if isVisible, lastVisibleSelection != id { scrollToSelection(using: proxy) }
            }
            .onChange(of: photos.map(\.id)) { ids in
                if isVisible, let id = selection.preview, ids.contains(id) { proxy.scrollTo(id) }
            }
        }
    }

    private func scrollToSelection(using proxy: ScrollViewProxy) {
        lastVisibleSelection = selection.preview
        if let id = selection.preview { proxy.scrollTo(id) }
    }

    private func tile(_ photo: Photo) -> some View {
        let selected = selection.ids.contains(photo.id)
        let current = selection.preview == photo.id
        let shape = RoundedRectangle(cornerRadius: 6)
        let status = photo.keep ? "Оставить" : photo.isReviewed ? "Просмотрено" : "Не просмотрено"
        let rating = photo.rating.map { "Оценка: \($0) из 5" } ?? "Без оценки"
        return Button {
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
            PhotoThumbnail(url: photo.url, width: tileWidth - 8, height: (tileWidth - 8) * 0.75,
                           quarterTurns: photo.previewQuarterTurns)
                .id(photo.fileVersion)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) {
                        Image(systemName: photo.keep ? "checkmark.circle.fill" : photo.isReviewed ? "circle" : "circle.dotted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(photo.keep ? Color.accentColor : .gray)
                            .frame(width: 18, height: 18)
                        Spacer(minLength: 0)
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
        .help(photo.name)
        .accessibilityLabel(photo.name)
        .accessibilityValue("\(status), \(rating)")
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
