import Foundation
import ImageIO
import PhotoSelection
import SwiftUI
import UniformTypeIdentifiers

struct PhotoInfoButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "info.circle") }
            .help("Информация о снимке")
            .accessibilityLabel("Информация о снимке")
    }
}

struct PhotoInfo: View {
    let photo: Photo
    let onClose: () -> Void
    @State private var result: Result<PhotoInfoSnapshot, Error>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Информация о снимке").font(.title2.bold())
            Text(verbatim: photo.name)
                .font(.headline)
                .textSelection(.enabled)
            if case .success(let snapshot) = result {
                Text("Камера: \(snapshot.cameraModel ?? "не указана")")
                    .textSelection(.enabled)
            }
            Divider()
            switch result {
            case .success(let snapshot):
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        fields(snapshot.file, title: "Файл")
                        if let warning = snapshot.warning {
                            Text(verbatim: warning).foregroundStyle(.secondary)
                        }
                        fields(snapshot.image, title: "Изображение")
                        if !snapshot.container.isEmpty {
                            DisclosureGroup("Метаданные файла") {
                                rows(snapshot.container)
                            }
                        }
                        ForEach(snapshot.metadata) { section in
                            DisclosureGroup {
                                rows(section.fields)
                            } label: {
                                Text(verbatim: section.id)
                            }
                        }
                        if let xmp = snapshot.xmp {
                            DisclosureGroup("XMP (XML)") {
                                Text(verbatim: xmp)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.trailing, 12)
                    .textSelection(.enabled)
                }
            case .failure(let error):
                Text("Не удалось прочитать сведения: \(error.localizedDescription)")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case nil:
                ProgressView("Читаем сведения о снимке…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Spacer()
                Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 660, height: 530)
        .task {
            let url = photo.url
            let loaded = await Task.detached(priority: .userInitiated) {
                try PhotoInfoSnapshot(url: url)
            }.result
            guard !Task.isCancelled else { return }
            result = loaded
        }
    }

    @ViewBuilder private func fields(_ fields: [PhotoInfoSnapshot.Field], title: String) -> some View {
        if !fields.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.headline)
                rows(fields)
            }
        }
    }

    private func rows(_ fields: [PhotoInfoSnapshot.Field]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
            ForEach(fields.indices, id: \.self) { index in
                let field = fields[index]
                GridRow {
                    Text(verbatim: field.name)
                        .foregroundStyle(.secondary)
                        .frame(width: 180, alignment: .leading)
                    Text(verbatim: field.value)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PhotoInfoSnapshot: Sendable {
    struct Field: Sendable {
        let name: String
        let value: String
    }

    struct Section: Identifiable, Sendable {
        let id: String
        let fields: [Field]
    }

    let file: [Field]
    var image: [Field] = []
    var container: [Field] = []
    var metadata: [Section] = []
    var cameraModel: String?
    var xmp: String?
    var warning: String?

    init(url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        var file = [Field(name: "Путь", value: url.path)]
        if let size = attributes[.size] as? NSNumber {
            file.append(Field(name: "Размер", value: "\(size.uint64Value.formatted()) байт"))
        }
        for (key, label) in [(FileAttributeKey.creationDate, "Файл создан"), (.modificationDate, "Файл изменён")] {
            if let date = attributes[key] as? Date {
                file.append(Field(name: label, value: date.formatted(date: .abbreviated, time: .standard)))
            }
        }
        self.file = file

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            warning = "Не удалось прочитать метаданные изображения."
            return
        }
        if let type = CGImageSourceGetType(source) as String? {
            let name = UTType(type)?.localizedDescription
            image.append(Field(name: "Формат", value: name.map { "\($0) (\(type))" } ?? type))
        }
        let count = CGImageSourceGetCount(source)
        image.append(Field(name: "Кадров", value: count.formatted()))
        if let properties = CGImageSourceCopyProperties(source, nil) as? [String: Any] {
            container = Self.fields(in: properties)
        }
        guard count > 0 else {
            warning = "В файле не удалось прочитать ни одного кадра."
            return
        }
        let index = min(CGImageSourceGetPrimaryImageIndex(source), count - 1)
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] {
            cameraModel = PhotoMetadata.cameraModel(in: properties)
            for (key, label) in [(kCGImagePropertyPixelWidth, "Ширина, px"),
                                 (kCGImagePropertyPixelHeight, "Высота, px"),
                                 (kCGImagePropertyColorModel, "Цветовая модель"),
                                 (kCGImagePropertyProfileName, "Цветовой профиль"),
                                 (kCGImagePropertyDepth, "Глубина, бит"),
                                 (kCGImagePropertyOrientation, "Ориентация EXIF")] {
                if let value = properties[key as String] {
                    image.append(Field(name: label, value: Self.describe(value)))
                }

            }
            let fields = properties.filter { !($0.value is [String: Any]) }
            if !fields.isEmpty {
                metadata.append(Section(id: "Свойства основного кадра", fields: Self.fields(in: fields)))
            }
            for key in properties.keys.sorted() {
                guard let group = properties[key] as? [String: Any], !group.isEmpty else { continue }
                let title = key.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
                metadata.append(Section(id: title, fields: Self.fields(in: group)))
            }
        } else {
            warning = "Не удалось прочитать свойства основного кадра."
        }
        if let tags = CGImageSourceCopyMetadataAtIndex(source, index, nil),
           let data = CGImageMetadataCreateXMPData(tags, nil) {
            xmp = String(data: data as Data, encoding: .utf8)
        }
    }

    private static func fields(in values: [String: Any], prefix: String = "") -> [Field] {
        values.keys.sorted().flatMap { key -> [Field] in
            guard let value = values[key] else { return [] }
            let name = prefix + key
            if let group = value as? [String: Any] {
                return fields(in: group, prefix: name + " / ")
            }
            return [Field(name: name, value: describe(value))]
        }
    }

    private static func describe(_ value: Any) -> String {
        switch value {
        case let array as [Any]:
            return array.map(describe).joined(separator: ", ")
        case let data as Data:
            return "Двоичные данные (\(data.count.formatted()) байт)"
        default:
            return String(describing: value)
        }
    }
}

enum PhotoMetadata {
    static func cameraModel(in properties: [String: Any]) -> String? {
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        guard let model = (tiff?[kCGImagePropertyTIFFModel as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else { return nil }
        return model
    }

    static func captureDate(in properties: [String: Any]) -> String? {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        guard let timestamp = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }

        // EXIF records the camera's local date; don't shift it to the viewer's time zone.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: timestamp), formatter.string(from: date) == timestamp else { return nil }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, timeZone: .gmt))
    }
}
