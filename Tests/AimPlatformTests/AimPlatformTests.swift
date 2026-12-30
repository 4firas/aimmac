import AppKit
import CoreVideo
import ScreenCaptureKit
import XCTest
@testable import AimPlatform

final class CaptureTests: XCTestCase {
    private let retina = CaptureDisplay(id: 2, name: "Retina", bounds: CGRect(x: -1000, y: -300, width: 1000, height: 800), scale: 2)
    private let tiny = CaptureDisplay(id: 3, name: "Tiny", bounds: CGRect(x: 0, y: 0, width: 5, height: 3), scale: 1)

    func testFirstDisplayFrameIsFreshAndIdleNeverReplaysIt() {
        XCTAssertTrue(ScreenSink.hasFreshImage(.started))
        XCTAssertTrue(ScreenSink.hasFreshImage(.complete))
        XCTAssertFalse(ScreenSink.hasFreshImage(.idle))
        XCTAssertFalse(ScreenSink.hasFreshImage(.blank))
        XCTAssertFalse(ScreenSink.hasFreshImage(.suspended))
        XCTAssertFalse(ScreenSink.hasFreshImage(.stopped))
    }

    func testDisplayTicksUseHoldClockWithoutRetimingStaleSamples() throws {
        let before = ProcessInfo.processInfo.systemUptime
        let ticks = mach_absolute_time()
        let time = try XCTUnwrap(ScreenSink.captureTime(displayTicks: ticks, presentation: 0.5))
        let after = ProcessInfo.processInfo.systemUptime
        XCTAssertGreaterThanOrEqual(time, before - 0.001)
        XCTAssertLessThanOrEqual(time, after + 0.001)
        XCTAssertEqual(ScreenSink.captureTime(displayTicks: ticks, presentation: .nan), time)
        XCTAssertEqual(ScreenSink.captureTime(displayTicks: nil, presentation: 1.5), 1.5)
        XCTAssertEqual(ScreenSink.captureTime(displayTicks: 0, presentation: 2.5), 2.5)
        XCTAssertNil(ScreenSink.captureTime(displayTicks: 0, presentation: 0))
        XCTAssertNil(ScreenSink.captureTime(displayTicks: nil, presentation: .nan))
        XCTAssertNil(ScreenSink.captureTime(displayTicks: nil, presentation: .infinity))
        var state = BindingState(bindings: InputBindings())
        _ = state.handle("Right", pressed: true, now: time - 0.01)
        XCTAssertTrue(state.permits(frameTime: time, now: time + 0.04, constant: false))
        XCTAssertFalse(state.permits(frameTime: time, now: time + 0.26, constant: false))
    }

    func testCenteredCropOnRetinaIsZeroCopy() throws {
        let crop = try FrameCrop(display: retina, size: 640, follow: false)
        XCTAssertEqual(crop.streamRect, CGRect(x: 680, y: 480, width: 640, height: 640))
        let input = try makeBuffer(640, 640)
        let frame = try crop.makeFrame(source: input, cursor: CGPoint(x: -500, y: 100), time: 3.5)
        XCTAssertTrue(frame.buffer === input)
        XCTAssertEqual(frame.time, 3.5)
        XCTAssertEqual(frame.region, CGRect(x: -660, y: -60, width: 320, height: 320))
        XCTAssertEqual(frame.origin, CGPoint(x: 680, y: 480))
        XCTAssertEqual(frame.cursor, CGPoint(x: 320, y: 320))
        XCTAssertEqual(frame.visible, CGRect(x: 0, y: 0, width: 640, height: 640))
    }

    func testFollowCursorOnRetinaAndFallbackOffDisplay() throws {
        let crop = try FrameCrop(display: retina, size: 640, follow: true)
        let input = try makeBuffer(2000, 1600)
        let pointer = CGPoint(x: -990.5, y: -288)
        let frame = try crop.makeFrame(source: input, cursor: pointer, time: 1)
        XCTAssertEqual(frame.origin, CGPoint(x: -301, y: -296))
        XCTAssertEqual(frame.region, CGRect(x: -1150.5, y: -448, width: 320, height: 320))
        XCTAssertEqual(frame.cursor, CGPoint(x: 320, y: 320))
        XCTAssertEqual(frame.visible, CGRect(x: 301, y: 296, width: 339, height: 344))
        XCTAssertEqual(frame.localPoint(pointer), frame.cursor)
        let target = CGRect(x: 312, y: 312, width: 16, height: 16)
        XCTAssertTrue(target.contains(frame.localPoint(pointer)))
        XCTAssertFalse(target.contains(frame.localPoint(CGPoint(x: -944, y: -288))))
        let fallback = try crop.makeFrame(source: input, cursor: CGPoint(x: 200, y: 0), time: 2)
        XCTAssertEqual(fallback.origin, CGPoint(x: 680, y: 480))
        XCTAssertFalse(fallback.visible.contains(fallback.cursor))
    }

    func testCroppedPixelsRespectSourceStrideAndBlackPadding() throws {
        let input = try makeBuffer(5, 3)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(input, []), kCVReturnSuccess)
        let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(input))
        for y in 0..<3 {
            for x in 0..<5 {
                let offset = y * CVPixelBufferGetBytesPerRow(input) + x * 4
                address.storeBytes(of: UInt32(1 + y * 5 + x), toByteOffset: offset, as: UInt32.self)
            }
        }
        CVPixelBufferUnlockBaseAddress(input, [])
        let crop = try FrameCrop(display: tiny, size: 4, follow: true)
        let samples: [(CGPoint, [UInt32])] = [
            (.zero, [0,0,0,0, 0,0,0,0, 0,0,1,2, 0,0,6,7]),
            (CGPoint(x: 4, y: 2), [3,4,5,0, 8,9,10,0, 13,14,15,0, 0,0,0,0]),
            (CGPoint(x: 8, y: 8), [0,0,0,0, 1,2,3,4, 6,7,8,9, 11,12,13,14])
        ]
        for (point, values) in samples {
            let frame = try crop.makeFrame(source: input, cursor: point, time: 1)
            let output = frame.buffer
            XCTAssertEqual(CVPixelBufferLockBaseAddress(output, .readOnly), kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(output))
            for y in 0..<4 {
                for x in 0..<4 {
                    let offset = y * CVPixelBufferGetBytesPerRow(output) + x * 4
                    XCTAssertEqual(bytes.load(fromByteOffset: offset, as: UInt32.self), values[y * 4 + x])
                }
            }
        }
    }

    func testInvalidCropOrSourceCannotBeRead() throws {
        XCTAssertThrowsError(try FrameCrop(display: tiny, size: 0, follow: true))
        XCTAssertThrowsError(try FrameCrop(display: tiny, size: 8192, follow: true))
        let crop = try FrameCrop(display: tiny, size: 2, follow: false)
        let input = try makeBuffer(1, 1)
        XCTAssertThrowsError(try crop.makeFrame(source: input, cursor: .zero, time: 0))
    }

    func testBackpressureKeepsNewestPendingFrameAndCancellationDiscardsTheRest() throws {
        let crop = try FrameCrop(display: tiny, size: 2, follow: false)
        let input = try makeBuffer(2, 2)
        let first = DispatchSemaphore(value: 0)
        let latest = DispatchSemaphore(value: 0)
        let advance = DispatchSemaphore(value: 0)
        var times: [Double] = []
        let sink = ScreenSink(crop: crop, onFrame: { frame in
            times.append(frame.time)
            if frame.time == 1 { first.signal() } else { latest.signal() }
            XCTAssertEqual(advance.wait(timeout: .now() + 2), .success)
        }, onError: { XCTFail($0.localizedDescription) })
        sink.enqueue(input, cursor: .zero, time: 1)
        XCTAssertEqual(first.wait(timeout: .now() + 2), .success)
        for time in 2...10 { sink.enqueue(input, cursor: .zero, time: Double(time)) }
        advance.signal()
        XCTAssertEqual(latest.wait(timeout: .now() + 2), .success)
        sink.enqueue(input, cursor: .zero, time: 11)
        sink.cancel()
        advance.signal()
        sink.enqueue(input, cursor: .zero, time: 12)
        XCTAssertEqual(latest.wait(timeout: .now() + 0.05), .timedOut)
        XCTAssertEqual(times, [1, 10])
    }

    func testGateSkipsIdleAndPreHoldCropsEvenAcrossQuickRepress() throws {
        let gate = FrameGate()
        XCTAssertNil(gate.ticket(for: .infinity))
        XCTAssertNil(gate.ticket(for: .nan))
        let prior = try XCTUnwrap(gate.ticket(for: 1))
        XCTAssertFalse(gate.setIdle(false))
        XCTAssertEqual(gate.ticket(for: 1), prior)
        let crop = try FrameCrop(display: tiny, size: 2, follow: true)
        let invalid = try makeBuffer(1, 1)
        let fresh = try makeBuffer(5, 3)
        let accepted = expectation(description: "Only fresh sample reached processing")
        let sink = ScreenSink(crop: crop, gate: gate, onFrame: { frame in
            XCTAssertGreaterThan(frame.time, 1)
            accepted.fulfill()
        }, onError: { error in
            XCTFail("An invalid sample reached the crop: \(error)")
        })
        XCTAssertTrue(gate.setIdle(true))
        XCTAssertNil(gate.ticket(for: .greatestFiniteMagnitude))
        for _ in 0..<100 {
            sink.enqueue(invalid, cursor: .zero, time: ProcessInfo.processInfo.systemUptime)
        }
        XCTAssertTrue(gate.setIdle(false))
        XCTAssertFalse(gate.isIdle)
        XCTAssertNil(gate.ticket(for: 1))
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertNotEqual(gate.ticket(for: now), prior)
        sink.enqueue(invalid, cursor: .zero, time: 1)
        sink.enqueue(fresh, cursor: .zero, time: now)
        wait(for: [accepted], timeout: 2)
        sink.cancel()
    }

    func testIdleRingMatchesActiveRetinaCropAndHasNoStaleTarget() throws {
        let crop = try FrameCrop(display: retina, size: 640, follow: true)
        let source = try makeBuffer(2000, 1600)
        var style = OverlayStyle()
        style.tracer = "Bottom"
        for point in [CGPoint(x: -500, y: 100), CGPoint(x: -998, y: -280), CGPoint(x: 40, y: 30)] {
            let frame = try crop.makeFrame(source: source, cursor: point, time: 1)
            let active = OverlayScene(frame: frame, fov: 220, box: CGRect(x: 80, y: 50, width: 50, height: 120),
                                      confidence: 0.9, style: style)
            let idle = OverlayScene(display: retina, size: 640, focus: point, fov: 220, style: style)
            XCTAssertEqual(idle.ring, active.ring)
            XCTAssertNil(idle.box)
            XCTAssertNil(idle.trace)
            XCTAssertNil(idle.confidence)
        }
        let centered = OverlayScene(display: retina, size: 640, focus: nil, fov: 220, style: style)
        XCTAssertEqual(centered.ring, CGRect(x: 445, y: 345, width: 110, height: 110))
    }

    func testOverlayGeometryAndTracerPositions() throws {
        let frame = try FrameCrop(display: retina, size: 640, follow: false)
            .makeFrame(source: makeBuffer(640, 640), cursor: .zero, time: 1)
        for (position, start, end) in [
            ("Top", CGPoint(x: 500, y: 0), CGPoint(x: 540, y: 340)),
            ("Middle", CGPoint(x: 500, y: 400), CGPoint(x: 520, y: 390)),
            ("Bottom", CGPoint(x: 500, y: 800), CGPoint(x: 540, y: 440))
        ] {
            var style = OverlayStyle()
            style.tracer = position
            let scene = OverlayScene(frame: frame, fov: 400,
                                     box: CGRect(x: 360, y: 200, width: 80, height: 200),
                                     confidence: 0.93, style: style)
            XCTAssertEqual(scene.ring, CGRect(x: 400, y: 300, width: 200, height: 200))
            XCTAssertEqual(scene.box, CGRect(x: 520, y: 340, width: 40, height: 100))
            XCTAssertEqual(scene.trace?.0, start)
            XCTAssertEqual(scene.trace?.1, end)
        }
        XCTAssertEqual(OverlayScene.color("#80FF0020", fallback: .white).alphaComponent, 128 / 255, accuracy: 0.001)
        XCTAssertEqual(OverlayScene.color("no color", fallback: .white), .white)
    }

    func testPointerScalingAndClamping() {
        let start = CGPoint(x: -500, y: 100)
        XCTAssertEqual(InputMonitor.destination(from: start, dx: -17, dy: 21, display: retina),
                       CGPoint(x: -508.5, y: 110.5))
        XCTAssertEqual(InputMonitor.destination(from: start, dx: 5000, dy: -5000, display: retina),
                       CGPoint(x: -0.5, y: -300))
    }

    private func makeBuffer(_ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let result = CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &buffer)
        XCTAssertEqual(result, kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }
}

final class InputStateTests: XCTestCase {
    @MainActor func testLatePhysicalHoldConfirmationAndRelease() async throws {
        var reads = 0
        let confirmed = try await InputMonitor.confirmHold(pendingPress: true) {
            reads += 1
            return reads == 3
        }
        XCTAssertTrue(confirmed)
        XCTAssertEqual(reads, 3)
        let released = try await InputMonitor.confirmHold(pendingPress: false) {
            reads += 1
            return false
        }
        XCTAssertFalse(released)
        XCTAssertEqual(reads, 4)
    }

    @MainActor func testCancelledHoldCheckCannotWakeSession() async {
        let pending = Task { @MainActor in
            try await InputMonitor.confirmHold(pendingPress: true) {
                XCTFail("A newer key-up superseded this press")
                return true
            }
        }
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testButtonCannotRewindSameFrameMotionOrOverridePhysicalInput() {
        let origin = CGPoint(x: 12, y: 16)
        let destination = CGPoint(x: 34, y: 56)
        let moved = PostedMove(from: origin, to: destination, time: 10)
        XCTAssertEqual(moved.buttonPoint(sampled: origin, time: 10), destination)
        XCTAssertEqual(moved.buttonPoint(sampled: destination, time: 10), destination)
        XCTAssertEqual(moved.buttonPoint(sampled: .zero, time: 10), .zero)
        XCTAssertEqual(moved.buttonPoint(sampled: origin, time: 10.02), origin)
    }

    func testOnlyConfiguredKeysAndModelSwitchEdges() throws {
        var bindings = InputBindings()
        bindings.modelSwitch = "F8"
        XCTAssertEqual(try JSONDecoder().decode(InputBindings.self, from: JSONEncoder().encode(bindings)), bindings)
        XCTAssertTrue(bindings.valid)
        XCTAssertEqual(Set(InputBindings.choices).count, InputBindings.choices.count)
        var state = BindingState(bindings: bindings)
        XCTAssertEqual(state.handle("P", pressed: true, now: 1), .none)
        XCTAssertTrue(state.held.isEmpty)
        XCTAssertEqual(state.handle("F8", pressed: true, now: 2), .switchModel)
        XCTAssertEqual(state.handle("F8", pressed: true, now: 2), .none)
        XCTAssertEqual(state.handle("F8", pressed: false, now: 3), .none)
        XCTAssertEqual(state.handle("F8", pressed: true, now: 4), .switchModel)
        XCTAssertEqual(state.handle("Delete", pressed: true, now: 5), .stop)
    }

    func testLastHoldReleaseAndStaleInference() {
        var state = BindingState(bindings: InputBindings())
        XCTAssertFalse(state.permits(frameTime: 0, now: 0, constant: false))
        XCTAssertTrue(state.permits(frameTime: 0, now: 0, constant: true))
        XCTAssertFalse(state.permits(frameTime: 0, now: 0.3, constant: true))
        XCTAssertEqual(state.handle("Right", pressed: true, now: 1), .none)
        XCTAssertEqual(state.handle("LMenu", pressed: true, now: 1.01), .none)
        XCTAssertEqual(state.handle("Right", pressed: false, now: 1.02), .none)
        XCTAssertTrue(state.permits(frameTime: 1, now: 1.05, constant: false))
        XCTAssertEqual(state.handle("LMenu", pressed: false, now: 1.06), .release)
        XCTAssertFalse(state.permits(frameTime: 1.05, now: 1.07, constant: false))
        XCTAssertEqual(state.handle("Right", pressed: true, now: 1.08), .none)
        XCTAssertFalse(state.permits(frameTime: 1.05, now: 1.10, constant: false))
        XCTAssertTrue(state.permits(frameTime: 1.09, now: 1.10, constant: false))
    }

    func testPulseDelaySprayAndWatchdog() {
        var button = TriggerState()
        XCTAssertEqual(button.update(eligible: true, spray: false, delay: 0.1, now: 1), .down)
        XCTAssertEqual(button.deadline, 1.02, accuracy: 0.0001)
        XCTAssertEqual(button.update(eligible: false, spray: false, delay: 0.1, now: 1.01), .none)
        XCTAssertEqual(button.update(eligible: true, spray: false, delay: 0.1, now: 1.02), .up)
        XCTAssertEqual(button.update(eligible: true, spray: false, delay: 0.1, now: 1.1), .none)
        XCTAssertEqual(button.update(eligible: true, spray: false, delay: 0.1, now: 1.13), .down)
        XCTAssertEqual(button.release(now: 1.14), .up)
        XCTAssertEqual(button.release(now: 1.15), .none)
        XCTAssertEqual(button.update(eligible: true, spray: true, delay: 0.1, now: 1.16), .down)
        XCTAssertEqual(button.update(eligible: true, spray: true, delay: 0.1, now: 1.35), .none)
        XCTAssertEqual(button.deadline, 1.6, accuracy: 0.0001)
        XCTAssertEqual(button.update(eligible: true, spray: true, delay: 0.1, now: 1.65), .up)
        XCTAssertEqual(button.update(eligible: true, spray: true, delay: 0.1, now: 2), .down)
        XCTAssertEqual(button.update(eligible: false, spray: true, delay: 0.1, now: 2.01), .up)
        XCTAssertFalse(button.active)
    }
}
