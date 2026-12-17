import XCTest
import CoreVideo
import AimPlatform
import AimCore
import AimInference
import AimKit
@testable import AimLive

final class LiveTests: XCTestCase {
    func testOfflineCaptureThroughModelAndTraining() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        try library.prepare()
        let model = try Detector(model: library.bundled)
        var s = AimSettings()
        let processor = LiveProcessor(model: model, settings: s, library: library)
        let screen = CaptureDisplay(id: 1, name: "Test", bounds: CGRect(x: -640, y: 0, width: 640, height: 480), scale: 2)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 640, 640, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let image = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), 60, CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        func process(_ time: Double) throws -> ObservationFrame {
            try processor.process(CaptureFrame(buffer: image, display: screen,
                region: CGRect(x: -480, y: 80, width: 320, height: 320), cursor: .zero, time: time))
        }
        let sample = try process(1)
        XCTAssertEqual(sample.source.origin, CGPoint(x: 320, y: 160))
        XCTAssertEqual(sample.preview?.width, 640)
        XCTAssertEqual(sample.captureNumber, 0)
        s.collectData = true
        s.autoLabel = true
        processor.update(s, preview: false)
        XCTAssertNil(try process(2).preview)
        XCTAssertEqual(try process(2.25).captureNumber, 1)
        XCTAssertEqual(try process(2.5).captureNumber, 2)
        let images = try FileManager.default.contentsOfDirectory(at: library.images, includingPropertiesForKeys: nil)
        XCTAssertEqual(images.count, 2)
        for url in images {
            XCTAssertEqual(try Images.load(url).height, 640)
            let txt = library.labels.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".txt")
            XCTAssertTrue(FileManager.default.fileExists(atPath: txt.path))
        }
        processor.cancel()
        XCTAssertThrowsError(try process(3))
    }
}
