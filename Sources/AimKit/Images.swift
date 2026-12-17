import CoreVideo
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AimInference
import AimCore

public enum Images {
    public static func load(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 8192
              ] as CFDictionary) else { throw AimError("Could not decode \(url.lastPathComponent) as an image.") }
        return image
    }
    public static func save(_ image: CGImage, to url: URL, jpeg: Bool = false) throws {
        let type = jpeg ? UTType.jpeg : .png
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw AimError("Cannot write to \(url.path).") }
        CGImageDestinationAddImage(dst, image, nil)
        guard CGImageDestinationFinalize(dst) else { throw AimError("Could not finish writing \(url.path).") }
        try (data as Data).write(to: url, options: .withoutOverwriting)
    }
    public static func draw(_ image: CGImage, boxes: [ModelDetection]) throws -> CGImage {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AimError("Could not allocate a drawing surface.")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(red: 0, green: 1, blue: 0.84, alpha: 1)
        context.setLineWidth(max(2, CGFloat(image.width) / 360))
        boxes.forEach { context.stroke($0.rect) }
        guard let output = context.makeImage() else { throw AimError("Could not render the detections.") }
        return output
    }
}

public extension ModelDetection {
    var core: Detection { Detection(rect: rect, confidence: confidence, classID: classID, className: label) }
}

public struct Benchmark: Codable, Identifiable {
    public let size: Int
    public let backend: String
    public let frames: Int
    public let fps, median, p95: Double
    public var id: Int { size }
    public var cap: Int { max(1, min(240, Int(fps * 0.9))) }

    public static func measure(_ model: Detector, frames: Int = 30) throws -> Self {
        let size = model.info.width
        var input: CVPixelBuffer?
        guard frames > 0, frames <= 10000,
              CVPixelBufferCreate(nil, size, model.info.height, kCVPixelFormatType_32BGRA, nil, &input) == kCVReturnSuccess,
              let input else { throw AimError("Invalid benchmark dimensions or frame count.") }
        guard CVPixelBufferLockBaseAddress(input, []) == kCVReturnSuccess else {
            throw AimError("Could not lock the benchmark image.")
        }
        if let ptr = CVPixelBufferGetBaseAddress(input) { memset(ptr, 100, CVPixelBufferGetDataSize(input)) }
        CVPixelBufferUnlockBaseAddress(input, [])
        var ms = [Double]()
        for i in -4..<frames {
            try Task.checkCancellation()
            let start = ProcessInfo.processInfo.systemUptime
            _ = try model.detect(input)
            if i >= 0 { ms.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        }
        ms.sort()
        return Self(size: size, backend: model.info.backend.rawValue, frames: frames,
                    fps: 1000 * Double(frames) / max(0.0001, ms.reduce(0, +)),
                    median: (ms[frames / 2] + ms[(frames - 1) / 2]) / 2, p95: ms[Int(ceil(Double(frames) * 0.95)) - 1])
    }
}
