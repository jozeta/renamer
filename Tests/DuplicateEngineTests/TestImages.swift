import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Generated pictures for perceptual tests: two unrelated scenes, any size, PNG or JPEG.
enum TestImages {
    enum Scene { case harbour, forest }

    static func draw(_ scene: Scene, width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let scaleX = CGFloat(width) / 400, scaleY = CGFloat(height) / 300
        context.scaleBy(x: scaleX, y: scaleY)
        let space = CGColorSpaceCreateDeviceRGB()
        switch scene {
        case .harbour:
            let colors = [CGColor(red: 0.05, green: 0.1, blue: 0.4, alpha: 1), CGColor(red: 0.9, green: 0.8, blue: 0.5, alpha: 1)]
            let gradient = try XCTUnwrap(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 400, y: 0), options: [])
            context.setFillColor(CGColor(red: 1, green: 1, blue: 0.9, alpha: 1))
            context.fillEllipse(in: CGRect(x: 40, y: 170, width: 110, height: 110))
            context.setFillColor(CGColor(red: 0.1, green: 0.05, blue: 0.05, alpha: 1))
            context.fill(CGRect(x: 230, y: 20, width: 140, height: 90))
        case .forest:
            let colors = [CGColor(red: 0.9, green: 0.95, blue: 0.9, alpha: 1), CGColor(red: 0.0, green: 0.25, blue: 0.05, alpha: 1)]
            let gradient = try XCTUnwrap(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]))
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 300), end: .zero, options: [])
            context.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1))
            for index in 0..<4 { context.fill(CGRect(x: 30 + index * 95, y: 0, width: 28, height: 220)) }
            context.setFillColor(CGColor(red: 1, green: 0.4, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 290, y: 200, width: 70, height: 70))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// The image turned 90° counter-clockwise, as a camera stores a photo with EXIF orientation 6.
    static func storedForOrientation6(_ upright: CGImage) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: upright.height, height: upright.width, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // (x, y) → (height − y, x): the upright top-left corner lands bottom left.
        context.translateBy(x: CGFloat(upright.height), y: 0)
        context.rotate(by: .pi / 2)
        context.draw(upright, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height))
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL, type: UTType = .png, quality: Double? = nil,
                      orientation: Int? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
