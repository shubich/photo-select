import AppKit
import PhotoSelection
import SwiftUI

struct PhotoGrid<Actions: View>: View {
    let photos: [Photo]
    let selection: PhotoListSelection
    let tileWidth: CGFloat
    let onSelect: (URL, NSEvent.ModifierFlags) -> Void
    @ViewBuilder let actions: (Photo) -> Actions

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: tileWidth, maximum: tileWidth), spacing: 8)]
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(photos) { photo in
                        tile(photo)
                            .id(photo.id)
                    }
                }
                .padding(8)
            }
            .onAppear {
                if let id = selection.preview { proxy.scrollTo(id) }
            }
            .onChange(of: selection.preview) { id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: photos.map(\.id)) { ids in
                if let id = selection.preview, ids.contains(id) { proxy.scrollTo(id) }
            }
        }
    }

    private func tile(_ photo: Photo) -> some View {
        let selected = selection.ids.contains(photo.id)
        let current = selection.preview == photo.id
        let shape = RoundedRectangle(cornerRadius: 6)
        let status = photo.keep ? "Оставить" : photo.isReviewed ? "Просмотрено" : "Не просмотрено"
        let rating = photo.rating.map { "Оценка: \($0) из 5" } ?? "Без оценки"
        return Button {
            onSelect(photo.id, NSApp.currentEvent?.modifierFlags ?? [])
        } label: {
            PhotoThumbnail(url: photo.url, width: tileWidth - 8, height: (tileWidth - 8) * 0.75)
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
