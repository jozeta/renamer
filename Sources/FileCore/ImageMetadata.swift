import Foundation
import ImageIO

/// What an image file says about itself: capture date, camera, pixel size.
public struct ImageMetadata: Equatable, Sendable {
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(captureDate: Date? = nil, cameraMake: String? = nil, cameraModel: String? = nil,
                pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.captureDate = captureDate
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public enum ImageMetadataReader {
    /// Reads image metadata without decoding pixels. Returns nil for files that aren't images.
    /// Never throws: unreadable or odd metadata simply leaves fields empty.
    public static func read(_ url: URL) -> ImageMetadata? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        return ImageMetadata(
            captureDate: exifDate(exif[kCGImagePropertyExifDateTimeOriginal] as? String,
                                  offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String),
            cameraMake: trimmed(tiff[kCGImagePropertyTIFFMake] as? String),
            cameraModel: trimmed(tiff[kCGImagePropertyTIFFModel] as? String),
            pixelWidth: properties[kCGImagePropertyPixelWidth] as? Int,
            pixelHeight: properties[kCGImagePropertyPixelHeight] as? Int
        )
    }

    /// EXIF dates look like "2024:06:21 14:05:09"; the optional offset like "+02:00".
    /// Without an offset the date is read in the Mac's current time zone, as cameras record local time.
    static func exifDate(_ text: String?, offset: String?) -> Date? {
        guard let text = trimmed(text) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        if let offset = trimmed(offset) {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let date = formatter.date(from: text + offset) { return date }
        }
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
              !value.isEmpty else { return nil }
        return value
    }
}
