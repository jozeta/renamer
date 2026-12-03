import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum ImagePixelsError: Error, Equatable, Sendable {
    /// The file can't be opened (gone, or no permission).
    case unreadable(URL)
    /// The file opens but isn't an image ImageIO can decode (damaged, or misnamed).
    case notAnImage(URL)
}

/// Small grayscale versions of images, for comparing what they show.
public enum ImagePixels {
    /// The image types ImageIO can decode on this Mac (SVG, for one, is an image type it can't).
    private static let decodable: [UTType] = ((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []).compactMap(UTType.init)
    private static let decodableIDs = Set(decodable.map(\.identifier))

    /// Whether files of this type can be read as pixels at all; others aren't images to compare.
    public static func canRead(_ type: UTType) -> Bool {
        decodableIDs.contains(type.identifier) || decodable.contains { type.conforms(to: $0) }
    }

    /// The image as `side`×`side` brightness values from 0 (black) to 1 (white), row by row from the
    /// top. The image is shown the way the file asks (EXIF orientation applied). ImageIO makes a
    /// thumbnail of at most 256 pixels first, so a large photo is never decoded in full.
    /// Don't call this for cloud placeholders: reading the file would download it.
    public static func grayscale(_ url: URL, side: Int) throws(ImagePixelsError) -> [Float] {
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw .unreadable(url) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw .notAnImage(url) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw .notAnImage(url)
        }
        var bytes = [UInt8](repeating: 0, count: side * side)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { throw .notAnImage(url) }
        return bytes.map { Float($0) / 255 }
    }
}
