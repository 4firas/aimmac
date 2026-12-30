import Foundation
import CoreImage
import AimPlatform
import AimCore
import AimKit
import AimInference

public struct ObservationFrame {
    public let source: CaptureFrame
    public let detections: [Detection]
    public let preview: CGImage?
    public let inferenceMS: Double
    public let captureNumber: Int
}

/// A processor belongs to exactly one serial capture callback. Never let pending work
/// hold multiple screen surfaces or allow stale results to queue behind the UI.
public final class LiveProcessor: @unchecked Sendable {
    public let gate = FrameGate()
    private let model: Detector
    private let library: Library
    // Accessed only on the serial inference queue. A no-preview, no-recording
    // session never has to create a Core Image rendering context.
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var settings: AimSettings
    private var active = true
    private var previewEnabled = true
    private let pending = DispatchSemaphore(value: 1)
    private var lastPreview = -Double.infinity
    private var lastSave = -Double.infinity
    private var count = 0

    public init(model: Detector, settings: AimSettings, library: Library) {
        self.model = model
        self.library = library
        self.settings = settings
    }

    public func update(_ settings: AimSettings, preview: Bool) {
        lock.withLock {
            self.settings = settings
            previewEnabled = preview
        }
    }
    public func cancel() {
        lock.withLock { active = false }
        gate.setIdle(true)
    }

    public func submit(_ frame: CaptureFrame, deliver: @escaping @MainActor (Result<ObservationFrame, Error>) -> Void) {
        guard let ticket = gate.ticket(for: frame.time),
              pending.wait(timeout: .now()) == .success else { return }
        let result = Result { try process(frame) }
        guard gate.ticket(for: frame.time) == ticket else { pending.signal(); return }
        DispatchQueue.main.async { [self] in
            defer { pending.signal() }
            guard lock.withLock({ active }), gate.ticket(for: frame.time) == ticket else { return }
            if case .failure(is CancellationError) = result { return }
            deliver(result)
        }
    }

    func process(_ frame: CaptureFrame) throws -> ObservationFrame {
        let (s, preview, running) = lock.withLock { (settings, previewEnabled, active) }
        guard running, let ticket = gate.ticket(for: frame.time) else { throw CancellationError() }
        let start = ProcessInfo.processInfo.systemUptime
        let selected = model.info.labels.first { $0.value == s.targetClass }?.key
        let show = preview && frame.time - lastPreview >= 1.0 / 12.0
        let collect = s.collectData && (!s.constantTracking || s.autoLabel) && frame.time - lastSave >= 0.5
        let batch = try model.detectLive(frame.buffer, confidence: s.decodeFloor, classID: selected,
                                         mask: s.mask, training: collect && s.autoLabel)
        guard gate.ticket(for: frame.time) == ticket else { throw CancellationError() }
        let detections = batch.detections.map(\.core)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        var image: CGImage?
        if show || collect {
            let source = CIImage(cvPixelBuffer: frame.buffer)
            guard let rendered = context.createCGImage(source, from: source.extent) else {
                throw AimError("Could not render the captured image.")
            }
            if show {
                image = rendered
                lastPreview = frame.time
            }
            if collect && lock.withLock({ active && settings.collectData }) {
                let id = UUID().uuidString
                let jpeg = library.images.appendingPathComponent(id + ".jpg")
                let txt = library.labels.appendingPathComponent(id + ".txt")
                do {
                    let boxes = s.autoLabel ? AimEngine.trainingLabels(batch.labels.map(\.core),
                        settings: s, visible: frame.visible) : nil
                    guard lock.withLock({ active && settings.collectData }) else { throw CancellationError() }
                    try boxes?.write(to: txt, atomically: true, encoding: .utf8)
                    try Images.save(rendered, to: jpeg, jpeg: true)
                    guard lock.withLock({ active && settings.collectData }) else { throw CancellationError() }
                    lastSave = frame.time
                    count += 1
                } catch {
                    try? FileManager.default.removeItem(at: jpeg)
                    try? FileManager.default.removeItem(at: txt)
                    throw error
                }
            }
        }
        return ObservationFrame(source: frame, detections: detections, preview: image, inferenceMS: ms, captureNumber: count)
    }
}
