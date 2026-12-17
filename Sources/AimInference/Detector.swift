import COrt
import CoreGraphics
import CoreVideo
import Foundation

public enum Backend: String, Codable, CaseIterable, Sendable {
    case cpu, coreML
}

public struct ModelInfo: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let dynamic: Bool
    public let precision: String
    public let labels: [Int: String]
    public let backend: Backend
    public let outputShape: [Int]
    public let format: String
}

public struct ModelDetection: Codable, Equatable, Sendable {
    public let rect: CGRect
    public let confidence: Double
    public let classID: Int
    public let label: String

    public init(rect: CGRect, confidence: Double, classID: Int, label: String) {
        self.rect = rect
        self.confidence = confidence
        self.classID = classID
        self.label = label
    }
}

struct DetectionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
    init(_ buffer: [CChar]) { errorDescription = String(cString: buffer) }
}

/// Reuses a single pair of tensors. A lock covers prediction and decoding, including
/// the borrowed output buffer. Create separate detectors for concurrent inference.
public final class Detector: @unchecked Sendable {
    public static var runtimeVersion: String { String(cString: aim_version()) }
    public let info: ModelInfo

    private let session: OpaquePointer
    private let layout: Layout
    private let lock = NSLock()

    /// Opens a single-file .onnx model and validates its output with one warmup pass.
    /// A fixed-size model always controls its input shape.
    public init(model: URL, backend: Backend = .cpu, imageSize: Int = 640) throws {
        guard model.isFileURL, (1...4096).contains(imageSize) else {
            throw DetectionError("Choose a local model and an image size from 1 to 4096.")
        }
        let modelData = try Data(contentsOf: model, options: .mappedIfSafe)
        guard !modelData.isEmpty else { throw DetectionError("The ONNX file is empty.") }
        var input = AimInput()
        var error = [CChar](repeating: 0, count: 2048)
        let capacity = error.count
        let opened = modelData.withUnsafeBytes { data in
            aim_open(data.baseAddress, data.count, backend == .coreML, Int32(imageSize), &input, &error, capacity)
        }
        guard let opened else { throw DetectionError(error) }
        do {
            var output = AimOutput()
            guard aim_predict(opened, nil, 0, input.width, input.height, 0, 0, 0, 0, &output, &error, capacity) else {
                throw DetectionError(error)
            }
            let names = input.names.map { String(cString: $0) } ?? ""
            let parsed = Layout.names(names)
            let width = Int(input.width), height = Int(input.height)
            let layout = try Layout(output: output, width: width, height: height, names: parsed)
            if layout.yolox { aim_use_yolox(opened) }
            self.layout = layout
            self.session = opened
            self.info = ModelInfo(width: width, height: height, dynamic: input.dynamic,
                                  precision: input.half ? "FP16" : "FP32", labels: layout.labels,
                                  backend: backend, outputShape: [1, Int(output.rows), Int(output.columns)],
                                  format: layout.yolox ? "YOLOX" : "YOLOv8")
        } catch {
            aim_close(opened)
            throw error
        }
    }

    deinit { aim_close(session) }

    /// Output boxes and mask use top-left pixel coordinates relative to the clipped crop.
    /// A crop is rounded out to whole pixels. Set iou = 1 to preserve raw candidate order.
    public func detect(_ image: CVPixelBuffer, confidence: Double = 0.5, iou: Double = 0.55,
                       classID: Int? = nil, crop: CGRect? = nil, mask: CGRect? = nil) throws -> [ModelDetection] {
        try read(image, confidence: confidence, iou: iou, classID: classID, crop: crop, mask: mask,
                 live: false, training: false).detections
    }

    /// One unsuppressed output for live tracking plus (when requested) an all-class
    /// decode of the same tensor for training. AimCore handles clipping and NMS.
    public func detectLive(_ image: CVPixelBuffer, confidence: Double, classID: Int?, mask: CGRect?,
                           training: Bool) throws -> (detections: [ModelDetection], labels: [ModelDetection]) {
        try read(image, confidence: confidence, iou: 1, classID: classID, crop: nil, mask: mask,
                 live: true, training: training)
    }

    private func read(_ image: CVPixelBuffer, confidence: Double, iou: Double,
                      classID: Int?, crop: CGRect?, mask: CGRect?, live: Bool,
                      training: Bool) throws -> (detections: [ModelDetection], labels: [ModelDetection]) {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA else {
            throw DetectionError("Expected a 32-bit BGRA pixel buffer.")
        }
        guard CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else {
            throw DetectionError("Could not lock the capture buffer.")
        }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else {
            throw DetectionError("The capture buffer has no pixels.")
        }
        return try run(base, stride: CVPixelBufferGetBytesPerRow(image),
                       width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image),
                       confidence: confidence, iou: iou, classID: classID, crop: crop, mask: mask,
                       live: live, training: training)
    }

    public func detect(_ image: CGImage, confidence: Double = 0.5, iou: Double = 0.55,
                       classID: Int? = nil, crop: CGRect? = nil, mask: CGRect? = nil) throws -> [ModelDetection] {
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: bitmap), let base = context.data else {
            throw DetectionError("Could not allocate an image buffer.")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try withExtendedLifetime(context) {
            try run(base, stride: context.bytesPerRow, width: image.width, height: image.height,
                    confidence: confidence, iou: iou, classID: classID, crop: crop, mask: mask,
                    live: false, training: false).detections
        }
    }

    private func run(_ base: UnsafeRawPointer, stride: Int, width: Int, height: Int,
                     confidence: Double, iou: Double, classID: Int?, crop: CGRect?, mask: CGRect?, live: Bool,
                     training: Bool) throws -> (detections: [ModelDetection], labels: [ModelDetection]) {
        guard (0...1).contains(confidence), (0...1).contains(iou) else {
            throw DetectionError("Confidence and IoU must be between 0 and 1.")
        }
        if let classID, info.labels[classID] == nil {
            throw DetectionError("The loaded model has no class \(classID).")
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let area = bounds.intersection(crop?.integral ?? bounds)
        guard area.width > 0, area.height > 0, area.width <= CGFloat(Int32.max), area.height <= CGFloat(Int32.max),
              area.minX.isFinite, area.minY.isFinite else {
            throw DetectionError("The crop does not overlap this image.")
        }
        let relative = CGRect(origin: .zero, size: area.size)
        let overlap = relative.intersection(mask?.integral ?? .zero)
        let black = overlap.isEmpty ? CGRect.zero : overlap
        let pixels = base.advanced(by: Int(area.minY) * stride + Int(area.minX) * 4)
        var output = AimOutput()
        var error = [CChar](repeating: 0, count: 2048)
        let capacity = error.count
        lock.lock()
        defer { lock.unlock() }
        guard aim_predict(session, pixels.assumingMemoryBound(to: UInt8.self), stride, Int32(area.width), Int32(area.height),
                          Int32(black.minX), Int32(black.minY), Int32(black.width), Int32(black.height),
                          &output, &error, capacity) else { throw DetectionError(error) }
        let boxes = try layout.decode(output, bounds: relative, confidence: confidence, iou: iou,
                                      classID: classID, clip: !live)
        guard training else { return (boxes, []) }
        guard classID != nil else { return (boxes, boxes) }
        let labels = try layout.decode(output, bounds: relative, confidence: confidence, iou: 1,
                                       classID: nil, clip: false)
        return (boxes, labels)
    }
}
