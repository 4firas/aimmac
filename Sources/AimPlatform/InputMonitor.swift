import AppKit

/// Passive keyboard/button monitor and optional Accessibility output. No event
/// is suppressed. Stopping removes the listener before invoking the stop callback.
@MainActor
public final class InputMonitor {
    public init() {}

    private var state = BindingState(bindings: InputBindings())
    private var triggerState = TriggerState()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var onStop: (() -> Void)?
    private var onSwitch: (() -> Void)?
    private var releaseTask: Task<Void, Never>?
    private var holdChecks: [String: Task<Void, Never>] = [:]
    private var mouseUp: CGEvent?
    private var postedMove: PostedMove?
    private lazy var pointerSource: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Always let physical input through, including a release or the stop key.
        source?.localEventsSuppressionInterval = 0
        return source
    }()
    private var activationObserver: NSObjectProtocol?
    private var startedAt = Double.infinity
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    public private(set) var aimReleaseVersion: UInt = 0
    /// Called on the main actor after aim or dynamic hold transitions, including
    /// the last release. Register after start(), which clears old callbacks.
    public var onHoldChange: (() -> Void)?
    public var aimHeld: Bool { isHeld(state.bindings.aim) }
    public var secondaryHeld: Bool { isHeld(state.bindings.secondary) }
    public var dynamicHeld: Bool { isHeld(state.bindings.dynamic) }

    private func isHeld(_ key: String) -> Bool {
        state.held.contains(key) && InputBindings.physicallyPressed(key)
    }

    public func start(bindings: InputBindings, onStop: @escaping () -> Void,
                      onSwitch: @escaping () -> Void) throws {
        stop()
        guard bindings.valid else { throw PlatformError.invalidBinding }
        guard PlatformPermissions.inputMonitoring else { throw PlatformError.inputAccess }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                MainActor.assumeIsolated {
                    let monitor = Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue()
                    monitor.handle(type, event)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: callback, userInfo: context),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        else { throw PlatformError.inputAccess }
        self.tap = tap
        self.source = source
        self.onStop = onStop
        self.onSwitch = onSwitch
        state = BindingState(bindings: bindings)
        triggerState = TriggerState()
        startedAt = now
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else {
            stop()
            throw PlatformError.inputAccess
        }
    }

    public func stop() {
        for task in holdChecks.values { task.cancel() }
        holdChecks.removeAll()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        startedAt = .infinity
        postedMove = nil
        release()
        state = BindingState(bindings: state.bindings)
        onStop = nil
        onSwitch = nil
        onHoldChange = nil
    }

    deinit {
        for task in holdChecks.values { task.cancel() }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        releaseTask?.cancel()
        if let mouseUp {
            if let point = CGEvent(source: nil)?.location { mouseUp.location = point }
            mouseUp.timestamp = DispatchTime.now().uptimeNanoseconds
            mouseUp.post(tap: .cgSessionEventTap)
        }
    }

    private func emergencyStop() {
        let callback = onStop
        stop()
        callback?()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        guard tap != nil else { return }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            emergencyStop()
            return
        }
        // Ignore our own synthesized events, especially when left mouse controls dynamic FOV.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
        let key: String
        let pressed: Bool
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard let name = InputBindings.keys[code] else { return }
            key = name
            if type == .flagsChanged {
                pressed = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(code))
            } else {
                guard type == .keyUp || event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
                pressed = type == .keyDown
            }
        case .leftMouseDown, .leftMouseUp:
            key = "Left"
            pressed = type == .leftMouseDown
        case .rightMouseDown, .rightMouseUp:
            key = "Right"
            pressed = type == .rightMouseDown
        case .otherMouseDown, .otherMouseUp:
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            guard button >= 2, InputBindings.buttons.indices.contains(button) else { return }
            key = InputBindings.buttons[button]
            pressed = type == .otherMouseDown
        default: return
        }
        let hold = key == state.bindings.aim || key == state.bindings.secondary || key == state.bindings.dynamic
        let changed = state.held.contains(key) != pressed && hold
        if hold {
            holdChecks.removeValue(forKey: key)?.cancel()
            if type == .flagsChanged {
                // A flagsChanged event doesn't identify a key-up or key-down.
                // Never retry a release as a new press.
                if pressed || !state.held.contains(key) {
                    reconcileHold(key, pendingPress: !pressed)
                }
            } else if pressed && !InputBindings.physicallyPressed(key) {
                reconcileHold(key, pendingPress: true)
            }
        }
        apply(key, pressed: pressed)
        if changed { onHoldChange?() }
    }

    private func apply(_ key: String, pressed: Bool) {
        switch state.handle(key, pressed: pressed, now: now) {
        case .stop: emergencyStop()
        case .switchModel: onSwitch?()
        case .release:
            aimReleaseVersion &+= 1
            release()
        case .none: break
        }
    }

    /// A single early HID read can miss the entire press. Only retry an
    /// observed edge, for at most 120 ms. Never grant output on a timer alone.
    static func confirmHold(pendingPress: Bool, read: () -> Bool) async throws -> Bool {
        for delay in [8, 16, 32, 64] {
            try await Task.sleep(for: .milliseconds(delay))
            try Task.checkCancellation()
            let down = read()
            if down || !pendingPress { return down }
        }
        return false
    }

    private func reconcileHold(_ key: String, pendingPress: Bool) {
        holdChecks[key] = Task { @MainActor [weak self] in
            guard let down = try? await Self.confirmHold(pendingPress: pendingPress, read: {
                InputBindings.physicallyPressed(key)
            }) else { return }
            guard !Task.isCancelled, let self, self.tap != nil else { return }
            self.holdChecks[key] = nil
            if self.state.held.contains(key) != down { self.apply(key, pressed: down) }
            self.onHoldChange?()
        }
    }

    /// Apply before target selection as well as at the final output boundary.
    public func permits(frameTime: Double, constant: Bool) -> Bool {
        tap != nil && frameTime >= startedAt && (constant || aimHeld || secondaryHeld) &&
            state.permits(frameTime: frameTime, now: now, constant: constant)
    }

    private func usablePointer(_ frame: CaptureFrame, constant: Bool) -> CGPoint? {
        guard permits(frameTime: frame.time, constant: constant),
              !NSApp.isActive, PlatformPermissions.accessibility,
              let point = CGEvent(source: nil)?.location, frame.display.bounds.contains(point)
        else { return nil }
        return point
    }

    /// Movement is supplied in model pixels and converted to the selected display’s points.
    public func move(dx: Double, dy: Double, frame: CaptureFrame, constant: Bool) {
        postedMove = nil
        guard dx.isFinite, dy.isFinite, dx != 0 || dy != 0,
              let from = usablePointer(frame, constant: constant) else { return }
        let to = Self.destination(from: from, dx: dx, dy: dy, display: frame.display)
        guard to != from else { return }
        let left = triggerState.active || InputBindings.physicallyPressed("Left")
        let right = !left && InputBindings.physicallyPressed("Right")
        let kind: CGEventType = left ? .leftMouseDragged : right ? .rightMouseDragged : .mouseMoved
        let button: CGMouseButton = right ? .right : .left
        guard let pointerSource,
              let move = CGEvent(mouseEventSource: pointerSource, mouseType: kind, mouseCursorPosition: to,
                                 mouseButton: button) else { return }
        move.setIntegerValueField(.mouseEventDeltaX, value: Int64(((to.x - from.x) * frame.display.scale).rounded()))
        move.setIntegerValueField(.mouseEventDeltaY, value: Int64(((to.y - from.y) * frame.display.scale).rounded()))
        move.post(tap: .cgSessionEventTap)
        postedMove = PostedMove(from: from, to: to, time: frame.time)
    }

    nonisolated static func destination(from: CGPoint, dx: Double, dy: Double, display: CaptureDisplay) -> CGPoint {
        let bounds = display.bounds
        let pixel = 1 / display.scale
        return CGPoint(x: min(bounds.maxX - pixel, max(bounds.minX, from.x + dx * pixel)),
                       y: min(bounds.maxY - pixel, max(bounds.minY, from.y + dy * pixel)))
    }

    public func trigger(eligible: Bool, spray: Bool, delay: Double, frame: CaptureFrame,
                        cursorTarget: CGRect? = nil) {
        defer { postedMove = nil }
        guard let sampled = usablePointer(frame, constant: false) else { release(); return }
        let point = postedMove?.buttonPoint(sampled: sampled, time: frame.time) ?? sampled
        guard !InputBindings.physicallyPressed("Left"),
              cursorTarget?.contains(frame.localPoint(sampled)) ?? true,
              cursorTarget?.contains(frame.localPoint(point)) ?? true
        else { release(at: point); return }
        switch triggerState.update(eligible: eligible, spray: spray, delay: delay, now: now) {
        case .none: return
        case .up: finishRelease(at: point)
        case .down:
            // Prepare the matching release first, including for termination or a failed tap.
            guard let pointerSource,
                  let up = CGEvent(mouseEventSource: pointerSource, mouseType: .leftMouseUp,
                                   mouseCursorPosition: point, mouseButton: .left),
                  let down = CGEvent(mouseEventSource: pointerSource, mouseType: .leftMouseDown,
                                     mouseCursorPosition: point, mouseButton: .left) else {
                release()
                return
            }
            mouseUp = up
            down.post(tap: .cgSessionEventTap)
            scheduleRelease()
        }
    }

    private func scheduleRelease() {
        releaseTask?.cancel()
        let wait = max(0, triggerState.deadline - now)
        releaseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled, let self, self.triggerState.active else { return }
            if self.triggerState.deadline > self.now { self.scheduleRelease() }
            else { self.release() }
        }
    }

    public func release() { release(at: nil) }

    private func release(at point: CGPoint?) {
        if triggerState.release(now: now) == .up { finishRelease(at: point) }
    }

    private func finishRelease(at point: CGPoint?) {
        releaseTask?.cancel()
        releaseTask = nil
        guard let up = mouseUp else { return }
        mouseUp = nil
        if let point = point ?? CGEvent(source: nil)?.location { up.location = point }
        up.timestamp = DispatchTime.now().uptimeNanoseconds
        up.post(tap: .cgSessionEventTap)
    }
}

/// Quartz posts asynchronously. If a button event for the same observation
/// still sees the pre-move cursor location, using that location would undo
/// the move. Never override a fresh user position or a later observation.
struct PostedMove {
    let from: CGPoint
    let to: CGPoint
    let time: Double

    func buttonPoint(sampled: CGPoint, time: Double) -> CGPoint {
        time == self.time && sampled == from ? to : sampled
    }
}
