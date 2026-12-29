import PhotoSelection
import SwiftUI

struct PhotoFileLabel: View {
    let photo: Photo
    var showsSize = true

    var body: some View {
        let size = showsSize ? photo.byteCount.map { PhotoStorageSummary.formattedSize(bytes: Decimal($0)) } : nil
        HStack(spacing: 4) {
            Text(verbatim: photo.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if let size {
                Text("· \(size)")
                    .fixedSize()
            }
        }
        .help(size.map { "\(photo.name) · \($0)" } ?? photo.name)
        .accessibilityElement(children: .combine)
    }
}
