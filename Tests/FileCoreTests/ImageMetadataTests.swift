import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import FileCore

final class ImageMetadataTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    /// Writes a small solid image, optionally with EXIF and TIFF properties.
    private func writeImage(_ name: String, type: UTType, width: Int = 4, height: Int = 3,
                            properties: [CFString: Any] = [:]) throws -> URL {
        let url = temp.url.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testReadsExifDateCameraAndSize() throws {
        let url = try writeImage("photo.jpg", type: .jpeg, properties: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:06:21 14:05:09"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Canon ", kCGImagePropertyTIFFModel: "EOS R6"],
        ])
        let metadata = try XCTUnwrap(ImageMetadataReader.read(url))
        let date = try XCTUnwrap(metadata.captureDate)
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second],
                       [2024, 6, 21, 14, 5, 9])
        XCTAssertEqual(metadata.cameraMake, "Canon")
        XCTAssertEqual(metadata.cameraModel, "EOS R6")
        XCTAssertEqual(metadata.pixelWidth, 4)
        XCTAssertEqual(metadata.pixelHeight, 3)
    }

    func testAppliesExifTimeZoneOffset() throws {
        let url = try writeImage("tz.jpg", type: .jpeg, properties: [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2024:06:21 14:05:09",
                kCGImagePropertyExifOffsetTimeOriginal: "+02:00",
            ],
        ])
        let date = try XCTUnwrap(ImageMetadataReader.read(url)?.captureDate)
        XCTAssertEqual(date, ISO8601DateFormatter().date(from: "2024-06-21T12:05:09Z"))
    }

    func testImageWithoutExifHasSizeOnly() throws {
        let url = try writeImage("plain.png", type: .png, width: 7, height: 5)
        let metadata = try XCTUnwrap(ImageMetadataReader.read(url))
        XCTAssertNil(metadata.captureDate)
        XCTAssertNil(metadata.cameraMake)
        XCTAssertEqual(metadata.pixelWidth, 7)
        XCTAssertEqual(metadata.pixelHeight, 5)
    }

    func testNonImageGivesNil() {
        XCTAssertNil(ImageMetadataReader.read(temp.file("notes.txt", bytes: 20)))
    }

    func testMalformedDateIsIgnored() throws {
        let url = try writeImage("bad.jpg", type: .jpeg, properties: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "0000:00:00 00:00:00"],
        ])
        XCTAssertNil(ImageMetadataReader.read(url)?.captureDate)
    }
}
