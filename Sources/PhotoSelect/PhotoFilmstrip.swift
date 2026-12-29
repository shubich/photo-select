import PhotoSelection
import SwiftUI

struct PhotoFilmstrip: View {
    let photos: [Photo]
    let current: URL
    let onOpen: (URL) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(photos) { photo in
                        tile(photo).id(photo.id)
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(height: 78)
            .accessibilityLabel("Фотолента")
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { proxy.scrollTo($0, anchor: .center) }
            .onChange(of: photos.map(\.id)) { _ in proxy.scrollTo(current, anchor: .center) }
        }
    }

    private func tile(_ photo: Photo) -> some View {
        let isCurrent = photo.id == current
        let shape = RoundedRectangle(cornerRadius: 6)
        return Button {
            onOpen(photo.id)
        } label: {
            PhotoThumbnail(url: photo.url, width: 80, height: 60, quarterTurns: photo.previewQuarterTurns)
                .id(photo.fileVersion)
                .padding(3)
                .background(isCurrent ? Color.accentColor.opacity(0.15) : .clear, in: shape)
                .overlay { shape.strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 2) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(photo.name)
        .accessibilityLabel(Text(verbatim: photo.name))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
