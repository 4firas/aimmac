import XCTest
@testable import AimCore

/// Checkpoints from Aimmy e79b0d08 on .NET 10. The same 50 Hz trajectories exercise
/// target crossings, dropped detections and wraparound on both coordinate axes.
final class UpstreamParityTests: XCTestCase {
    private func point(_ i: Int) -> CGPoint {
        CGPoint(x: i % 200 - 105, y: (i * 11 / 2) % 60 - 20)
    }

    func testPointerMotionCheckpoints() {
        let reference: [MovementPath: [CGPoint]] = [
            .bezier: [.init(x: -40, y: -11), .init(x: 17, y: 1), .zero],
            .exponential: [.init(x: -31, y: -8), .init(x: 17, y: 1), .init(x: 2, y: 0)],
            .linear: [.init(x: -38, y: -11), .init(x: 15, y: 1), .init(x: 3, y: 0)],
            .perlin: [.init(x: -39, y: -14), .init(x: 15, y: 2), .init(x: 3, y: 0)]
        ]
        var settings = AimSettings()
        settings.jitter = 0
        settings.emaEnabled = true
        for (path, expected) in reference {
            var motion = PointerMotion()
            settings.movementPath = path
            let steps = (0..<200).map { i in
                settings.sensitivity = 0.01 + Double(i % 100) * 0.01
                return motion.step(error: point(i), measured: point(i), time: Double(i) * 0.02, settings: settings)
            }
            XCTAssertEqual([44, 124, 197].map { steps[$0] }, expected, path.rawValue)
        }
    }

    func testPredictionCheckpoints() {
        let reference: [PredictionMethod: CGPoint] = [
            .kalman: .init(x: -56, y: -77.21762),
            .wise: .init(x: -54.270775, y: -98.13541),
            .shalloe: .init(x: -58.5, y: -41.75)
        ]
        var settings = AimSettings()
        for (method, expected) in reference {
            var predictor = MotionPredictor()
            settings.predictionMethod = method
            var result = CGPoint.zero
            for i in 0...44 {
                result = predictor.update(point(i), time: Double(i) * 0.02, settings: settings)
            }
            XCTAssertEqual(result.x, expected.x, accuracy: 0.00001)
            XCTAssertEqual(result.y, expected.y, accuracy: 0.00001)
        }
    }

    func testSelectorCheckpoints() {
        let settings = AimSettings()
        for sticky in [true, false] {
            var selector = TargetSelector()
            var checkpoints = [CGPoint?]()
            for i in 0..<400 {
                var boxes = [Detection]()
                for j in 0..<6 where (i + j * 3) % 23 >= 3 {
                    let x = (i * (j + 1) * 3 + j * 53) % 260 + 190
                    let y = (i * 3 + j * 37) % 100 + 270
                    boxes.append(Detection(rect: CGRect(x: x - 15, y: y - 30, width: 30, height: 60),
                                           confidence: (i + j) % 9 == 0 ? 0.32 : 0.80))
                }
                let t = Double(i) * 0.02
                _ = selector.expire(time: t, grace: 0.15, sticky: sticky)
                let result = selector.select(boxes, settings: settings, time: t, sticky: sticky,
                                             fov: 640, crop: CGRect(x: 0, y: 0, width: 640, height: 640))
                if [44, 124, 197, 244, 324, 397].contains(i) {
                    checkpoints.append(result.target?.rect.center)
                    XCTAssertTrue(selector.hasLock)
                }
            }
            let expected: [CGPoint?] = sticky
                ? [.init(x: 432, y: 276), .init(x: 302, y: 342), .init(x: 373, y: 272),
                   .init(x: 422, y: 350), nil, .init(x: 433, y: 272)]
                : [.init(x: 322, y: 302), .init(x: 302, y: 342), .init(x: 361, y: 346),
                   .init(x: 402, y: 302), .init(x: 307, y: 327), .init(x: 321, y: 346)]
            XCTAssertEqual(checkpoints, expected)
        }
    }
}
