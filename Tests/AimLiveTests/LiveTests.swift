import XCTest
import CoreVideo
import AimPlatform
import AimCore
import AimInference
import AimKit
@testable import AimLive

final class LiveTests: XCTestCase {
    func testHoldGateDropsQueuedResultAndResumesWithoutBacklog() async throws {
        let library = Library()
        let model = try Detector(model: library.bundled)
        let settings = AimSettings()
        let processor = LiveProcessor(model: model, settings: settings, library: library)
        processor.update(settings, preview: false)
        let display = CaptureDisplay(id: 1, name: "Test", bounds: CGRect(x: 0, y: 0, width: 640, height: 640), scale: 1)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 640, 640, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let image = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), 60, CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        let old = CaptureFrame(buffer: image, display: display, region: display.bounds, cursor: .zero, time: 1)
        let resumed = expectation(description: "First fresh sample after re-press")
        await MainActor.run {
            // submit queues delivery on main. A release and re-press must invalidate
            // that delivery even though the gate is open again when main drains.
            processor.submit(old) { _ in XCTFail("Delivered prior hold") }
            processor.gate.setIdle(true)
            processor.submit(old) { _ in XCTFail("Processed an idle sample") }
            processor.gate.setIdle(false)
            DispatchQueue.main.async {
                let fresh = CaptureFrame(buffer: old.buffer, display: display, region: display.bounds,
                                         cursor: .zero, time: ProcessInfo.processInfo.systemUptime)
                processor.submit(fresh) { result in
                    switch result {
                    case .success(let frame):
                        XCTAssertEqual(frame.source.time, fresh.time)
                        XCTAssertNil(frame.preview)
                        XCTAssertEqual(frame.captureNumber, 0)
                    case .failure(let error): XCTFail(error.localizedDescription)
                    }
                    resumed.fulfill()
                }
            }
        }
        await fulfillment(of: [resumed], timeout: 5)
        XCTAssertThrowsError(try processor.process(old)) { XCTAssertTrue($0 is CancellationError) }
        processor.gate.setIdle(true)
        var wrongFormat: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 8, 8, kCVPixelFormatType_OneComponent8, nil, &wrongFormat), kCVReturnSuccess)
        let invalid = CaptureFrame(buffer: try XCTUnwrap(wrongFormat), display: display, region: display.bounds,
            cursor: .zero, time: ProcessInfo.processInfo.systemUptime)
        // Validation inside the detector would emit DetectionError. Idle gating
        // must short circuit before any detector access.
        XCTAssertThrowsError(try processor.process(invalid)) { XCTAssertTrue($0 is CancellationError) }
        processor.cancel()
    }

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
