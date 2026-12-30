import AppKit
import ScreenCaptureKit

@MainActor
public final class ScreenCapture {
    public init() {}

    public static var displays: [CaptureDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            else { return nil }
            return CaptureDisplay(id: id, name: screen.localizedName, bounds: CGDisplayBounds(id),
                                  scale: screen.backingScaleFactor)
        }
    }

    private var stream: SCStream?
    private var sink: ScreenSink?
    private var observer: NSObjectProtocol?
    private var generation = 0

    /// Delivers complete samples on a serial background queue. Avoid enqueueing unbounded
    /// work in onFrame. Each unprocessed centered frame keeps a stream surface alive.
    public func start(displayID: UInt32, size: Int, fps: Int, followCursor: Bool,
                      gate: FrameGate = FrameGate(),
                      onFrame: @escaping (CaptureFrame) -> Void,
                      onError: @escaping (Error) -> Void) async throws {
        generation &+= 1
        let token = generation
        await detach()
        guard token == generation else { throw CancellationError() }
        guard PlatformPermissions.screen else { throw PlatformError.screenAccess }
        // A hotkey model switch can restart capture with the main window minimized.
        // Keep the process available for exclusion even when its windows are offscreen.
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard token == generation else { throw CancellationError() }
        try Task.checkCancellation()
        guard let display = Self.displays.first(where: { $0.id == displayID }),
              let screen = content.displays.first(where: { $0.displayID == displayID })
        else { throw PlatformError.missingDisplay }
        guard let app = content.applications.first(where: { $0.processID == getpid() })
        else { throw PlatformError.missingApplication }
        let filter = SCContentFilter(display: screen, excludingApplications: [app], exceptingWindows: [])
        let crop = try FrameCrop(display: display, size: size, follow: followCursor)
        let config = SCStreamConfiguration()
        config.width = Int(crop.streamRect.width)
        config.height = Int(crop.streamRect.height)
        config.sourceRect = crop.streamRect.applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = false
        config.queueDepth = 4
        config.minimumFrameInterval = fps > 0 ? CMTime(value: 1, timescale: Int32(min(1000, fps))) : .zero
        let fail: (Error) -> Void = { [weak self] error in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.generation &+= 1
                onError(error)
                await self.detach()
            }
        }
        let sink = ScreenSink(crop: crop, gate: gate, onFrame: onFrame, onError: fail)
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        let queue = DispatchQueue(label: "Aimmy.screen", qos: .userInteractive, autoreleaseFrequency: .workItem)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        self.sink = sink
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if !Self.displays.contains(display) { fail(PlatformError.displayChanged) }
            }
        }
        do {
            try await stream.startCapture()
            guard token == generation else {
                // stop() can overtake an in-flight start.
                try? await stream.stopCapture()
                throw CancellationError()
            }
            try Task.checkCancellation()
        } catch {
            if token == generation {
                generation &+= 1
                await detach()
            }
            throw error
        }
    }

    public func stop() async {
        generation &+= 1
        await detach()
    }

    private func detach() async {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let stream, let sink else { return }
        self.stream = nil
        self.sink = nil
        sink.cancel()
        try? stream.removeStreamOutput(sink, type: .screen)
        try? await stream.stopCapture()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        sink?.cancel()
        stream?.stopCapture(completionHandler: nil)
    }
}

final class ScreenSink: NSObject, SCStreamOutput, SCStreamDelegate {
    let crop: FrameCrop
    let gate: FrameGate
    let onFrame: (CaptureFrame) -> Void
    let onError: (Error) -> Void
    private let lock = NSLock()
    private var active = true
    private let processing = DispatchQueue(label: "Aimmy.inference", qos: .userInitiated)
    private var draining = false
    private var pending: (CVPixelBuffer, CGPoint, Double, UInt)?

    init(crop: FrameCrop, gate: FrameGate = FrameGate(), onFrame: @escaping (CaptureFrame) -> Void,
         onError: @escaping (Error) -> Void) {
        self.crop = crop
        self.gate = gate
        self.onFrame = onFrame
        self.onError = onError
    }

    func cancel() {
        lock.withLock {
            active = false
            pending = nil
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        if lock.withLock({ active }) { onError(error) }
    }

    /// ScreenCaptureKit supplies the WindowServer display instant as Mach
    /// absolute ticks. Use the host clock shared with hold and freshness checks.
    /// A missing timestamp must never make an old frame fresh at callback time.
    static func captureTime(displayTicks: UInt64?, presentation: Double) -> Double? {
        if let displayTicks, displayTicks != 0 {
            let host = CMClockMakeHostTimeFromSystemUnits(displayTicks).seconds
            if host.isFinite && host > 0 { return host }
        }
        return presentation.isFinite && presentation > 0 ? presentation : nil
    }

    static func hasFreshImage(_ status: SCFrameStatus) -> Bool {
        // The first image may be the only changed image on a static display.
        status == .complete || status == .started
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, lock.withLock({ active }),
              let items = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                 as? [[SCStreamFrameInfo: Any]],
              let value = items.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: value) else { return }
        if status == .blank || status == .suspended || status == .stopped {
            onError(PlatformError.frameUnavailable)
            return
        }
        guard Self.hasFreshImage(status), !gate.isIdle, sampleBuffer.dataReadiness == .ready,
              let source = sampleBuffer.imageBuffer,
              let time = Self.captureTime(displayTicks: (items.first?[.displayTime] as? NSNumber)?.uint64Value,
                                          presentation: sampleBuffer.presentationTimeStamp.seconds) else { return }
        let pointer = CGEvent(source: nil)?.location ?? CGPoint(x: -1e6, y: -1e6)
        enqueue(source, cursor: pointer, time: time)
    }

    // Never block ScreenCaptureKit on model inference. One surface can be in use,
    // and exactly one newer pending sample can replace an older one.
    func enqueue(_ source: CVPixelBuffer, cursor: CGPoint, time: Double) {
        guard let ticket = gate.ticket(for: time) else { return }
        let schedule = lock.withLock {
            guard active else { return false }
            pending = (source, cursor, time, ticket)
            guard !draining else { return false }
            draining = true
            return true
        }
        if schedule { processing.async { [weak self] in self?.drain() } }
    }

    private func takeNext() -> (CVPixelBuffer, CGPoint, Double, UInt)? {
        lock.withLock {
            if pending == nil { draining = false }
            defer { pending = nil }
            return pending
        }
    }

    private func drain() {
        while let (source, cursor, time, ticket) = takeNext() {
            guard gate.ticket(for: time) == ticket else { continue }
            autoreleasepool {
                do {
                    let frame = try crop.makeFrame(source: source, cursor: cursor, time: time)
                    if lock.withLock({ active }), gate.ticket(for: time) == ticket { onFrame(frame) }
                } catch {
                    cancel()
                    onError(error)
                }
            }
        }
    }
}
