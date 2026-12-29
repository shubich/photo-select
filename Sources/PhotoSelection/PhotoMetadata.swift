import Foundation
import ImageIO

public enum PhotoMetadata {
    public static func cameraModel(in properties: [String: Any]) -> String? {
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        guard let model = (tiff?[kCGImagePropertyTIFFModel as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else { return nil }
        return model
    }

    package static func focalLength(in properties: [String: Any]) -> Double? {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        guard let value = exif?[kCGImagePropertyExifFocalLength as String] as? Double,
              value.isFinite, value > 0 else { return nil }
        return value
    }

    public static func captureDate(in properties: [String: Any]) -> Date? {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        guard let timestamp = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }

        // EXIF records the camera's local date; don't shift it to the viewer's time zone.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: timestamp), formatter.string(from: date) == timestamp else { return nil }
        return date
    }
}
