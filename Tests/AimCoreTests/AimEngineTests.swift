import XCTest
@testable import AimCore

final class AimEngineTests: XCTestCase {
    private func box(_ x: Double, _ y: Double = 320, _ confidence: Double = 0.9,
                     classID: Int = 0, size: Double = 20) -> Detection {
        Detection(rect: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size),
                  confidence: confidence, classID: classID, className: classID == 0 ? "Enemy" : "Tank")
    }

    func testStableNMSAndBounds() {
        var engine = AimEngine()
        var s = AimSettings()
        let first = box(320)
        let other = box(321, classID: 1)
        let input = [box(320, 320, 0.5), first, other, box(321), box(190, 320, .nan), box(644), box(400)]
        let valid = CGRect(x: 20, y: 0, width: 350, height: 640)
        let a = engine.process(input, settings: s, time: 0, visible: valid)
        XCTAssertEqual(a.detections, [first, other])
        XCTAssertEqual(a.target, first)
        s.targetClass = "Tank"
        let b = engine.process(input, settings: s, time: 1, visible: valid)
        XCTAssertEqual(b.detections, [other])
        XCTAssertEqual(b.target, other)
    }

    func testAimPointAndMask() {
        var s = AimSettings()
        let rect = CGRect(x: 100, y: 200, width: 80, height: 120)
        s.xOffset = -15
        s.yOffset = 20
        s.alignment = .bottom
        XCTAssertEqual(s.aimPoint(rect), CGPoint(x: 125, y: 340))
        s.percentX = true
        s.percentY = true
        s.xPercent = 25
        s.yPercent = 75
        XCTAssertEqual(s.aimPoint(rect), CGPoint(x: 120, y: 250))
        s.thirdPerson = true
        XCTAssertEqual(s.mask, CGRect(x: 0, y: 320, width: 320, height: 320))
    }

    func testDynamicFOVIsCircularAndUsesAimPoint() {
        var engine = AimEngine()
        var s = AimSettings()
        s.dynamicFOV = true
        s.dynamicFOVSize = 100
        let input = [box(360, 360)]
        XCTAssertNotNil(engine.process(input, settings: s, time: 0).target)
        XCTAssertNil(engine.process(input, settings: s, time: 1, dynamicHeld: true).target)
        s.yOffset = -40
        let adjusted = engine.process(input, settings: s, time: 2, dynamicHeld: true)
        XCTAssertEqual(adjusted.target, input[0])
        XCTAssertEqual(adjusted.fov, 100)
        XCTAssertEqual(adjusted.point, CGPoint(x: 360, y: 320))
    }

    func testGatingAndCursorCheck() {
        var engine = AimEngine()
        var s = AimSettings()
        s.autoTrigger = true
        s.cursorCheck = true
        s.aimAssist = true
        s.jitter = 0
        let input = [box(390)]
        let cursor = CGPoint(x: 390, y: 320)
        let idle = engine.process(input, settings: s, time: 0, cursor: cursor)
        XCTAssertFalse(idle.trigger)
        XCTAssertEqual(idle.movement, .zero)
        let active = engine.process(input, settings: s, time: 1, held: true, cursor: cursor)
        XCTAssertTrue(active.trigger)
        XCTAssertEqual(active.movement, CGPoint(x: 7, y: 0))
        XCTAssertFalse(engine.process(input, settings: s, time: 2, held: true, cursor: .zero).trigger)
        XCTAssertFalse(engine.process(input, settings: s, time: 3, held: true).trigger)
        s.cursorCheck = false
        XCTAssertTrue(engine.process(input, settings: s, time: 4, held: true).trigger)
        s.constantTracking = true
        XCTAssertFalse(engine.process(input, settings: s, time: 5, held: true).trigger)
        XCTAssertGreaterThan(engine.process(input, settings: s, time: 6).movement.x, 0)
    }

    func testGraceRescueAndExpiry() {
        var engine = AimEngine()
        var s = AimSettings()
        s.stickyAim = true
        s.autoTrigger = true
        s.aimAssist = true
        s.minimumConfidence = 60
        let locked = box(355)
        let weak = box(357, 320, 0.31)
        let other = box(320)
        XCTAssertNil(engine.process([weak], settings: s, time: 0, held: true).target)
        XCTAssertEqual(engine.process([locked], settings: s, time: 0.01, held: true).target, locked)
        XCTAssertEqual(engine.process([weak, other], settings: s, time: 0.02, held: true).target, weak)
        let missing = engine.process([other], settings: s, time: 0.03, held: true)
        XCTAssertTrue(missing.locked)
        XCTAssertFalse(missing.trigger)
        XCTAssertNil(missing.target)
        XCTAssertEqual(missing.movement, .zero)
        let duplicate = engine.process([locked], settings: s, time: 0.03, held: true)
        XCTAssertFalse(duplicate.trigger)
        XCTAssertEqual(duplicate.movement, .zero)
        let expired = engine.process([other, weak], settings: s, time: 0.20, held: true)
        XCTAssertEqual(expired.target, other)
        XCTAssertTrue(expired.trigger)
    }

    func testStickyTracksAcrossMovingCropAndRelease() {
        var engine = AimEngine()
        var s = AimSettings()
        s.stickyAim = true
        s.stickyThreshold = 12
        let original = box(320)
        let moved = box(210)
        XCTAssertEqual(engine.process([original], settings: s, time: 0, held: true).target, original)
        let next = engine.process([original, moved], settings: s, time: 0.01, held: true, origin: CGPoint(x: 110, y: 0))
        XCTAssertEqual(next.target, moved)
        XCTAssertEqual(engine.process([original, moved], settings: s, time: 0.02).target, original)
    }

    func testTrainingLabelsClipBeforeNMSAndIgnoreTargetPreference() {
        var s = AimSettings()
        s.targetClass = "Tank"
        let input = [box(0, 320, size: 320), box(80, 320, 0.2), box(320, 320, classID: 1, size: 160)]
        let labels = AimEngine.trainingLabels(input, settings: s)
        XCTAssertEqual(labels, "0 0.125 0.5 0.25 0.5\n1 0.5 0.5 0.25 0.25\n")
        XCTAssertEqual(AimEngine.trainingLabels(input, settings: s, visible: .zero), "")
    }

    func testAssignmentPrefersGlobalMinimum() {
        let costs = [0.1, 0.15, 2, 0.11, 1, 2]
        let pairs = assignment(costs, rows: 2, columns: 3)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: pairs), [0: 1, 1: 0])
    }

    func testAllMotionPathsAndPredictionModesBoundMovementToLiveError() {
        var s = AimSettings()
        s.emaEnabled = true
        s.predictions = true
        s.jitter = 0
        for path in MovementPath.allCases {
            s.movementPath = path
            for method in PredictionMethod.allCases {
                s.predictionMethod = method
                var motion = PointerMotion()
                let delta = CGPoint(x: 100, y: -100)
                let step = motion.step(error: delta, measured: delta, time: 0, settings: s)
                XCTAssertGreaterThan(step.x, 0)
                XCTAssertLessThan(step.y, 0)
                let reversed = motion.step(error: .init(x: -2, y: 3), measured: delta, time: 0.02, settings: s)
                XCTAssertTrue((-2...0).contains(reversed.x) && (0...3).contains(reversed.y))
                let near = motion.step(error: .init(x: 0.5, y: -0.4), measured: delta, time: 0.03, settings: s)
                XCTAssertEqual(near, .zero)
            }
        }
    }

    func testFractionalMotionAndPause() {
        var s = AimSettings()
        s.jitter = 0
        s.sensitivity = 0.9
        s.movementPath = .linear
        var motion = PointerMotion()
        let delta = CGPoint(x: 3, y: 0)
        let steps = (0..<4).map { motion.step(error: delta, measured: delta, time: Double($0) / 60, settings: s) }
        XCTAssertEqual(steps.map(\.x), [0, 0, 0, 1])
        motion.pause(time: 0.1)
        let resumed = motion.step(error: delta, measured: delta, time: 0.2, settings: s)
        XCTAssertEqual(resumed, .zero)
    }

    func testStallResetsMotionExceptAtIntentionalLowFrameRate() {
        var s = AimSettings()
        s.aimAssist = true
        s.jitter = 0
        let input = [box(620)]
        for cap in [0.0, 30, 10] {
            var engine = AimEngine()
            s.fpsLimit = cap
            let first = engine.process(input, settings: s, time: 0, held: true)
            let next = engine.process(input, settings: s, time: 0.1, held: true)
            XCTAssertEqual(first.movement.x, 31)
            XCTAssertEqual(next.movement.x, cap == 10 ? 106 : 31)
        }
    }

    func testReacquisitionResetsOldPredictionAndEMAThroughMisses() {
        var s = AimSettings()
        s.jitter = 0
        s.emaEnabled = true
        s.predictions = true
        s.predictionMethod = .shalloe
        var motion = PointerMotion()
        let before = CGPoint(x: 200, y: 0)
        let after = CGPoint(x: 40, y: 0)
        _ = motion.step(error: before, measured: before, time: 0, settings: s)
        motion.pause(time: 0.04)
        motion.pause(time: 0.08)
        let resumed = motion.step(error: after, measured: after, time: 0.10, settings: s)
        var fresh = PointerMotion()
        XCTAssertEqual(resumed, fresh.step(error: after, measured: after, time: 0.10, settings: s))
    }

    func testAirPresetHoldsOneTargetAndDoesNotFollowFireKeyFOVChanges() {
        var s = AimSettings()
        s.aimAssist = true
        s.dynamicFOV = true
        s.dynamicFOVSize = 20
        s.autoTrigger = true
        s.constantTracking = true
        s.applyAirPreset()
        var engine = AimEngine()
        let original = box(400)
        let nearer = box(316)
        let first = engine.process([original], settings: s, time: 0, held: true)
        XCTAssertEqual(first.movement, CGPoint(x: 3, y: 0))
        let firing = engine.process([nearer, original], settings: s, time: 1.0 / 30, held: true, dynamicHeld: true)
        XCTAssertEqual(firing.fov, 200)
        XCTAssertEqual(firing.target, original)
        XCTAssertFalse(firing.trigger)
        let miss = engine.process([nearer], settings: s, time: 2.0 / 30, held: true, dynamicHeld: true)
        XCTAssertNil(miss.target)
        XCTAssertEqual(miss.movement, .zero)
        let released = engine.process([original], settings: s, time: 0.1, dynamicHeld: true)
        XCTAssertEqual(released.movement, .zero)
        XCTAssertFalse(released.trigger)
    }

    func testDenseModelOutputFailsClosedAndRecovers() {
        var engine = AimEngine()
        var s = AimSettings()
        s.aimAssist = true
        s.autoTrigger = true
        let dense = (0..<129).map { box(5 + Double($0 % 32) * 10, 5 + Double($0 / 32) * 10, size: 6) }
        for boxes in [dense, Array(repeating: box(320), count: 4097)] {
            let result = engine.process(boxes, settings: s, time: 1, held: true)
            XCTAssertTrue(result.overloaded)
            XCTAssertFalse(result.trigger || result.locked)
            XCTAssertEqual(result.movement, .zero)
        }
        let normal = engine.process([box(320, 320, Double(Float(0.45)))], settings: s, time: 2, held: true)
        XCTAssertFalse(normal.overloaded)
        XCTAssertTrue(normal.trigger)
    }
}
