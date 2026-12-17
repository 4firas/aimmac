import Foundation
import CoreVideo

/// Display bounds use global Quartz points (origin at the upper left of the main display).
public struct CaptureDisplay: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let bounds: CGRect
    public let scale: CGFloat

    public init(id: UInt32, name: String, bounds: CGRect, scale: CGFloat) {
        self.id = id
        self.name = name
        self.bounds = bounds
        self.scale = scale
    }

    var pixels: CGRect {
        CGRect(x: 0, y: 0, width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }
}

/// Immutable BGRA capture. Hold the frame while reading the buffer. Do not mutate the buffer.
public struct CaptureFrame: @unchecked Sendable {
    public let buffer: CVPixelBuffer
    public let display: CaptureDisplay
    /// Global Quartz points. May extend beyond the display when following the cursor.
    public let region: CGRect
    /// Top-left in display-local backing pixels.
    public let origin: CGPoint
    /// ROI-local backing pixels. The cursor can be outside the region.
    public let cursor: CGPoint
    public let visible: CGRect
    /// Monotonic capture time in seconds.
    public let time: Double

    /// Project a fresh Quartz pointer location into the same crop as the detection.
    public func localPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - region.minX) * display.scale, y: (point.y - region.minY) * display.scale)
    }

    public init(buffer: CVPixelBuffer, display: CaptureDisplay, region: CGRect, cursor: CGPoint, time: Double) {
        self.buffer = buffer
        self.display = display
        self.region = region
        self.origin = CGPoint(x: ((region.minX - display.bounds.minX) * display.scale).rounded(),
                              y: ((region.minY - display.bounds.minY) * display.scale).rounded())
        self.cursor = cursor
        self.time = time
        self.visible = CGRect(origin: origin, size: CGSize(width: CVPixelBufferGetWidth(buffer),
                                                          height: CVPixelBufferGetHeight(buffer)))
            .intersection(display.pixels)
            .offsetBy(dx: -origin.x, dy: -origin.y)
    }
}

enum PlatformError: LocalizedError {
    case screenAccess, inputAccess, missingDisplay, missingApplication, displayChanged
    case invalidSize, frameUnavailable, invalidBinding
    var errorDescription: String? {
        switch self {
        case .screenAccess: return "Allow Screen Recording for Aimmy in Privacy & Security, then reopen it."
        case .inputAccess: return "Allow Input Monitoring for Aimmy in Privacy & Security, then reopen it."
        case .missingDisplay: return "The selected display is unavailable. Choose a connected display."
        case .missingApplication: return "ScreenCaptureKit couldn’t exclude Aimmy. Reopen the app and try again."
        case .displayChanged: return "Display settings changed. Check your selection and restart capture."
        case .invalidSize: return "Choose a capture size between 1 and 4096 pixels."
        case .frameUnavailable: return "Couldn’t read the screen capture buffer. Restart capture."
        case .invalidBinding: return "Select a valid key for each binding."
        }
    }
}

/// Centered captures normally crop in ScreenCaptureKit. When following the pointer,
/// copy the visible square from the latest display surface, padding all edges in black.
/// This avoids asynchronous stream reconfiguration on each cursor movement.
struct FrameCrop {
    let display: CaptureDisplay
    let size: Int
    let follow: Bool
    let streamRect: CGRect
    private let pool: CVPixelBufferPool?

    init(display: CaptureDisplay, size: Int, follow: Bool) throws {
        guard size > 0, size <= 4096 else { throw PlatformError.invalidSize }
        self.display = display
        self.size = size
        self.follow = follow
        let centered = Self.square(display: display, size: size, focus: nil)
        if !follow && display.pixels.contains(centered) {
            streamRect = centered
            pool = nil
        } else {
            streamRect = display.pixels
            var created: CVPixelBufferPool?
            let settings: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: size,
                kCVPixelBufferHeightKey: size
            ]
            guard CVPixelBufferPoolCreate(nil, nil, settings as CFDictionary, &created) == kCVReturnSuccess
            else { throw PlatformError.frameUnavailable }
            pool = created
        }
    }

    static func square(display: CaptureDisplay, size: Int, focus: CGPoint?) -> CGRect {
        let point = focus.flatMap { display.bounds.contains($0) ? $0 : nil }
        let x = point.map { ($0.x - display.bounds.minX) * display.scale } ?? display.pixels.midX
        let y = point.map { ($0.y - display.bounds.minY) * display.scale } ?? display.pixels.midY
        return CGRect(x: floor(x) - CGFloat(size / 2), y: floor(y) - CGFloat(size / 2),
                      width: CGFloat(size), height: CGFloat(size))
    }

    func makeFrame(source: CVPixelBuffer, cursor: CGPoint, time: Double) throws -> CaptureFrame {
        guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(source) == Int(streamRect.width),
              CVPixelBufferGetHeight(source) == Int(streamRect.height)
        else { throw PlatformError.frameUnavailable }
        let roi = Self.square(display: display, size: size, focus: follow ? cursor : nil)
        let region = roi.applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
            .offsetBy(dx: display.bounds.minX, dy: display.bounds.minY)
        let position = CGPoint(x: (cursor.x - region.minX) * display.scale,
                               y: (cursor.y - region.minY) * display.scale)
        let buffer = try pool.map { try copyRegion(source, $0, roi) } ?? source
        return CaptureFrame(buffer: buffer, display: display, region: region, cursor: position, time: time)
    }

    private func copyRegion(_ source: CVPixelBuffer, _ pool: CVPixelBufferPool, _ roi: CGRect) throws -> CVPixelBuffer {
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess,
              let output, CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
        else { throw PlatformError.frameUnavailable }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { throw PlatformError.frameUnavailable }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let src = CVPixelBufferGetBaseAddress(source),
              let dst = CVPixelBufferGetBaseAddress(output) else { throw PlatformError.frameUnavailable }
        let srcStride = CVPixelBufferGetBytesPerRow(source)
        let dstStride = CVPixelBufferGetBytesPerRow(output)
        let overlap = roi.intersection(streamRect)
        if overlap != roi { memset(dst, 0, dstStride * size) }
        let from = src.advanced(by: Int(overlap.minY) * srcStride + Int(overlap.minX) * 4)
        let to = dst.advanced(by: Int(overlap.minY - roi.minY) * dstStride + Int(overlap.minX - roi.minX) * 4)
        for row in 0..<Int(overlap.height) {
            memcpy(to.advanced(by: row * dstStride), from.advanced(by: row * srcStride), Int(overlap.width) * 4)
        }
        return output
    }
}
