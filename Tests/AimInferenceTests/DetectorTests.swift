import CoreVideo
import CoreGraphics
import ImageIO
import XCTest
@testable import AimInference

final class DetectorTests: XCTestCase {
    // Two tiny single-box ONNX test graphs (opset 11). For dynamic RGB input
    // [1,3,h,w], GlobalAveragePool → Flatten → Concat([2,2,4,4], means) → Unsqueeze.
    // The axis differs so we exercise both output layouts through real ORT.
    private let fp32 = "CAg66wEKIAoGcGl4ZWxzEgNhdmciEUdsb2JhbEF2ZXJhZ2VQb29sChMKA2F2ZxIDcmdiIgdGbGF0dGVuCicKA2JveAoDcmdiEgZzY29yZXMiBkNvbmNhdCoLCgRheGlzGAGgAQIKJQoGc2NvcmVzEgNvdXQiCVVuc3F1ZWV6ZSoLCgRheGVzQAKgAQcSBHRlc3QqHQgBCAQQAUIDYm94ShAAAABAAAAAQAAAgEAAAIBAWiIKBnBpeGVscxIYChYIARISCgIIAQoCCAMKAxIBaAoDEgF3YhkKA291dBISChAIARIMCgIIAQoCCAcKAggBQgIQC3IqCgVuYW1lcxIhezA6ICdyZWQnLCAxOiAnZ3JlZW4nLCAyOiAnYmx1ZSd9"
    private let fp16 = "CAg64wEKIAoGcGl4ZWxzEgNhdmciEUdsb2JhbEF2ZXJhZ2VQb29sChMKA2F2ZxIDcmdiIgdGbGF0dGVuCicKA2JveAoDcmdiEgZzY29yZXMiBkNvbmNhdCoLCgRheGlzGAGgAQIKJQoGc2NvcmVzEgNvdXQiCVVuc3F1ZWV6ZSoLCgRheGVzQAGgAQcSBHRlc3QqFQgBCAQQCkIDYm94SggAQABAAEQARFoiCgZwaXhlbHMSGAoWCAoSEgoCCAEKAggDCgMSAWgKAxIBd2IZCgNvdXQSEgoQCAoSDAoCCAEKAggBCgIIB0ICEAtyKgoFbmFtZXMSIXswOiAncmVkJywgMTogJ2dyZWVuJywgMjogJ2JsdWUnfQ=="

    private func detector(_ encoded: String, size: Int = 4) throws -> Detector {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".onnx")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(Data(base64Encoded: encoded)).write(to: url)
        return try Detector(model: url, imageSize: size)
    }

    func testDynamicPrecisionsLayoutsCropMaskAndClass() throws {
        var image: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 8, 4, kCVPixelFormatType_32BGRA, nil, &image), kCVReturnSuccess)
        let buffer = try XCTUnwrap(image)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, []), kCVReturnSuccess)
        let pixels = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        for y in 0..<4 {
            for x in 0..<8 {
                let pixel = pixels.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4)
                pixel.storeBytes(of: UInt32(x < 4 ? 0xffFF8000 : 0xff0000FF), as: UInt32.self)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for model in [fp32, fp16] {
            let d = try detector(model)
            XCTAssertTrue(d.info.dynamic)
            XCTAssertEqual(d.info.width, 4)
            XCTAssertEqual(d.info.precision, model == fp32 ? "FP32" : "FP16")
            XCTAssertEqual(d.info.outputShape, model == fp32 ? [1, 7, 1] : [1, 1, 7])
            let left = CGRect(x: 0, y: 0, width: 4, height: 4)
            let right = left.offsetBy(dx: 4, dy: 0)
            let half = CGRect(x: 0, y: 2, width: 4, height: 2)
            let red = try XCTUnwrap(d.detect(buffer, crop: left).first)
            XCTAssertEqual(red.rect, left)
            XCTAssertEqual(red.label, "red")
            XCTAssertEqual(red.confidence, 1)
            let green = try XCTUnwrap(d.detect(buffer, classID: 1, crop: left).first)
            XCTAssertEqual(green.label, "green")
            XCTAssertEqual(green.confidence, 128 / 255.0, accuracy: 0.001)
            let blue = try XCTUnwrap(d.detect(buffer, crop: right, mask: half).first)
            XCTAssertEqual(blue.rect, left)
            XCTAssertEqual(blue.label, "blue")
            XCTAssertEqual(blue.confidence, 0.5)
            XCTAssertTrue(try d.detect(buffer, confidence: 0.51, crop: right, mask: half).isEmpty)
            let live = try d.detectLive(buffer, confidence: 0.05, classID: 1, mask: right, training: true)
            XCTAssertEqual(live.detections.first?.label, "green")
            XCTAssertEqual(live.labels.first?.label, "red")
            XCTAssertEqual(live.detections.first?.rect, CGRect(x: 0, y: -2, width: 8, height: 8))
            XCTAssertThrowsError(try d.detect(buffer, classID: -1))
            XCTAssertThrowsError(try d.detect(buffer, crop: left.offsetBy(dx: 9, dy: 0)))
            XCTAssertThrowsError(try d.detect(buffer, iou: .nan))
        }
    }

    func testCGImageLetterboxAndOrientation() throws {
        let d = try detector(fp32)
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 4, width: 16, height: 4))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 4))
        let image = try XCTUnwrap(context.makeImage())
        let top = try XCTUnwrap(d.detect(image, crop: CGRect(x: 0, y: 0, width: 4, height: 4)).first)
        XCTAssertEqual(top.label, "red")
        let b = try XCTUnwrap(d.detect(image, confidence: 0.05).first)
        XCTAssertEqual(b.rect, CGRect(x: 0, y: 0, width: 16, height: 8))
        XCTAssertEqual(b.confidence, 0.25, accuracy: 0.02)
    }

    func testInvalidModelsAndMetadata() {
        XCTAssertThrowsError(try detector(""))
        XCTAssertThrowsError(try detector(Data("invalid".utf8).base64EncodedString()))
        XCTAssertEqual(Layout.names(#"{0: 'Enemy', 1: "player's head", 2: 'a,b'}"#),
                       [0: "Enemy", 1: "player's head", 2: "a,b"])
        XCTAssertEqual(Layout.names(#"{"0":"one","1":"two"}"#), [0:"one", 1:"two"])
        XCTAssertEqual(Layout.names(#"["head","body"]"#), [0:"head", 1:"body"])
    }

    func testClassAwareStableNMS() {
        func box(_ x: Int, _ confidence: Double, _ id: Int = 0) -> ModelDetection {
            ModelDetection(rect: CGRect(x: x, y: 0, width: 20, height: 20), confidence: confidence, classID: id, label: "label")
        }
        let a = box(0, 0.7), b = box(1, 0.7), c = box(0, 0.9, 1), d = box(50, 1)
        XCTAssertEqual(Layout.suppress([a,b,c,d], threshold: 0.55), [a,c,d])
        let e = box(3, 0.8)
        XCTAssertEqual(Layout.suppress([a,b,c,d,e], threshold: 0.55), [c,d,e])
    }

    func testReferenceModel() throws {
        let env = ProcessInfo.processInfo.environment
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = env["AIMMY_TEST_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? package.appendingPathComponent("Resources/AIOv10.onnx")
        for backend in Backend.allCases {
            let d = try Detector(model: model, backend: backend, imageSize: 320)
            if env["AIMMY_TEST_MODEL"] == nil {
                XCTAssertEqual(d.info.outputShape, [1, 5, 8400])
                XCTAssertEqual(d.info.width, 640)
                XCTAssertEqual(d.info.labels, [0: "Enemy"])
            }
            guard let image = env["AIMMY_TEST_IMAGE"] else { continue }
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: image) as CFURL, nil))
            let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let boxes = try d.detect(frame, confidence: 0.1)
            XCTAssertFalse(boxes.isEmpty)
            for box in boxes {
                XCTAssertTrue(CGRect(x: 0, y: 0, width: frame.width, height: frame.height).contains(box.rect))
            }
        }
    }
}
