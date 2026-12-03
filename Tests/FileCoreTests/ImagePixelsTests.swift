import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import FileCore

final class ImagePixelsTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    /// Writes a PNG whose stored pixels have a black top half and a white bottom half.
    private func halves(_ name: String, width: Int = 120, height: Int = 80, orientation: Int? = nil) throws -> URL {
        let url = temp.url.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        // CoreGraphics' origin is bottom left: the top half is y from height/2 up.
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func mean(_ pixels: [Float], side: Int, columns: Range<Int>) -> Float {
        var sum: Float = 0
        for row in 0..<side { for column in columns { sum += pixels[row * side + column] } }
        return sum / Float(side * columns.count)
    }

    private func mean(_ pixels: [Float], side: Int, rows: Range<Int>) -> Float {
        var sum: Float = 0
        for row in rows { for column in 0..<side { sum += pixels[row * side + column] } }
        return sum / Float(side * rows.count)
    }

    func testReturnsSideBySidePixelsFromTopToBottom() throws {
        let pixels = try ImagePixels.grayscale(try halves("a.png"), side: 32)
        XCTAssertEqual(pixels.count, 32 * 32)
        XCTAssertLessThan(mean(pixels, side: 32, rows: 0..<14), 0.1, "top rows are the black half")
        XCTAssertGreaterThan(mean(pixels, side: 32, rows: 18..<32), 0.9)
    }

    func testAppliesTheOrientationTheFileAsksFor() throws {
        // Orientation 6: shown turned 90° clockwise, so the stored top ends up on the right.
        let pixels = try ImagePixels.grayscale(try halves("turned.png", orientation: 6), side: 32)
        XCTAssertLessThan(mean(pixels, side: 32, columns: 18..<32), 0.1)
        XCTAssertGreaterThan(mean(pixels, side: 32, columns: 0..<14), 0.9)
    }

    func testRefusesAFileThatIsNotAnImage() {
        let url = temp.file("photo.jpg", bytes: 0)
        try? Data("not an image".utf8).write(to: url)
        XCTAssertThrowsError(try ImagePixels.grayscale(url, side: 32)) { error in
            XCTAssertEqual(error as? ImagePixelsError, .notAnImage(url))
        }
    }

    func testReportsAFileThatCannotBeRead() {
        let url = temp.url.appendingPathComponent("gone.png")
        XCTAssertThrowsError(try ImagePixels.grayscale(url, side: 32)) { error in
            XCTAssertEqual(error as? ImagePixelsError, .unreadable(url))
        }
    }
}
