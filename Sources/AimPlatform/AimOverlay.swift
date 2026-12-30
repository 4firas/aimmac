import AppKit

public struct OverlayStyle: Sendable, Equatable {
    public var fovColor = "#8080FF"
    public var boxColor = "#00FFFF"
    public var tracer: String?
    public var radius = 0.0
    public var thickness = 1.0
    public var opacity = 1.0
    public var fontSize = 20.0
    public var className = ""
    public var square = false
    public init() {}
}

@MainActor
public final class AimOverlay {
    public init() {}

    private var panel: NSPanel?
    private let view = OverlayView()
    private var idleFollow: Task<Void, Never>?

    deinit { idleFollow?.cancel() }

    /// A held-only session has no new frames between presses. Discard the detection
    /// immediately and draw just the requested ring without retaining a screen image.
    public func updateIdle(display: CaptureDisplay, size: Int, followCursor: Bool, fov: Double?,
                           style: OverlayStyle) {
        idleFollow?.cancel()
        idleFollow = nil
        guard let fov else { hide(); return }
        let focus = followCursor ? CGEvent(source: nil)?.location : nil
        let scene = OverlayScene(display: display, size: size, focus: focus, fov: fov, style: style)
        show(scene, on: display)
        guard followCursor, view.scene != nil else { return }
        idleFollow = Task { @MainActor [weak self] in
            var last = focus
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                let pointer = CGEvent(source: nil)?.location
                guard pointer != last else { continue }
                last = pointer
                self.view.scene = OverlayScene(display: display, size: size, focus: pointer, fov: fov, style: style)
            }
        }
    }

    /// Input rectangles are in model pixels. Do not retain pixel buffers in AppKit.
    public func update(frame: CaptureFrame, fov: Double?, box: CGRect?,
                       confidence: Double?, style: OverlayStyle) {
        idleFollow?.cancel()
        idleFollow = nil
        show(OverlayScene(frame: frame, fov: fov, box: box, confidence: confidence, style: style), on: frame.display)
    }

    private func show(_ scene: OverlayScene, on display: CaptureDisplay) {
        guard scene.ring != nil || scene.box != nil,
              let screen = NSScreen.screens.first(where: {
                  $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == display.id
              }) else { hide(); return }

        let panel = self.panel ?? makePanel(frame: screen.frame)
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        view.scene = scene
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    public func hide() {
        idleFollow?.cancel()
        idleFollow = nil
        panel?.orderOut(nil)
        view.scene = nil
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.contentView = view
        window.setFrame(frame, display: false)
        self.panel = window
        return window
    }
}

final class OverlayView: NSView {
    override var isFlipped: Bool { true }

    var scene: OverlayScene? {
        didSet {
            guard scene != oldValue else { return }
            if let previous = oldValue { setNeedsDisplay(previous.dirty) }
            if let current = scene { setNeedsDisplay(current.dirty) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        scene?.draw()
    }
}

/// Display-local coordinates, top left origin. Independent of the backing window for tests.
struct OverlayScene: Equatable {
    let bounds: CGRect
    let ring: CGRect?
    let box: CGRect?
    let confidence: Double?
    let style: OverlayStyle

    init(frame: CaptureFrame, fov: Double?, box: CGRect?, confidence: Double?, style: OverlayStyle) {
        let region = frame.region.offsetBy(dx: -frame.display.bounds.minX, dy: -frame.display.bounds.minY)
        self.init(display: frame.display, region: region, fov: fov, box: box, confidence: confidence, style: style)
    }

    init(display: CaptureDisplay, size: Int, focus: CGPoint?, fov: Double, style: OverlayStyle) {
        let region = FrameCrop.square(display: display, size: size, focus: focus)
            .applying(CGAffineTransform(scaleX: 1 / display.scale, y: 1 / display.scale))
        self.init(display: display, region: region, fov: fov, box: nil, confidence: nil, style: style)
    }

    private init(display: CaptureDisplay, region: CGRect, fov: Double?, box: CGRect?,
                 confidence: Double?, style: OverlayStyle) {
        self.bounds = CGRect(origin: .zero, size: display.bounds.size)
        let scale = display.scale
        self.ring = fov.flatMap { diameter -> CGRect? in
            guard diameter > 0, diameter.isFinite else { return nil }
            let width = diameter / scale
            return CGRect(x: region.midX - width / 2, y: region.midY - width / 2, width: width, height: width)
        }
        self.box = box.map {
            $0.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                .offsetBy(dx: region.minX, dy: region.minY)
        }
        self.confidence = confidence
        self.style = style
    }

    static func color(_ text: String, fallback: NSColor) -> NSColor {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6 || hex.count == 8, let argb = UInt32(hex, radix: 16) else { return fallback }
        return NSColor(srgbRed: CGFloat((argb >> 16) & 255) / 255, green: CGFloat((argb >> 8) & 255) / 255,
                       blue: CGFloat(argb & 255) / 255, alpha: hex.count == 8 ? CGFloat(argb >> 24) / 255 : 1)
    }

    var trace: (CGPoint, CGPoint)? {
        guard let box, let position = style.tracer else { return nil }
        switch position {
        case "Top": return (CGPoint(x: bounds.midX, y: 0), CGPoint(x: box.midX, y: box.minY))
        case "Middle":
            let edge = bounds.midX < box.midX ? box.minX : box.maxX
            return (CGPoint(x: bounds.midX, y: bounds.midY), CGPoint(x: edge, y: box.midY))
        default: return (CGPoint(x: bounds.midX, y: bounds.maxY), CGPoint(x: box.midX, y: box.maxY))
        }
    }

    private var thickness: CGFloat { min(30, max(0.5, style.thickness)) }
    private var opacity: CGFloat { min(1, max(0, style.opacity)) }

    private var label: (NSAttributedString, CGRect)? {
        guard let box, let confidence, confidence.isFinite else { return nil }
        let percent = String(format: "%.2f%%", confidence * 100)
        let text = style.className.isEmpty ? percent : String(style.className.prefix(48)) + " · " + percent
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: min(96, max(8, style.fontSize)), weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(opacity)
        ])
        let width = min(bounds.width, ceil(label.size().width) + 12)
        let height = ceil(label.size().height) + 4
        let x = min(bounds.width - width, max(0, box.midX - width / 2))
        let y = min(bounds.height - height, max(0, box.minY - height - 4))
        return (label, CGRect(x: x, y: y, width: width, height: height))
    }

    var dirty: CGRect {
        var rect = (ring ?? .null).union(box ?? .null)
        if let (_, labelRect) = label { rect = rect.union(labelRect) }
        if let (start, _) = trace { rect = rect.union(CGRect(origin: start, size: CGSize(width: 1, height: 1))) }
        return rect.insetBy(dx: -thickness - 2, dy: -thickness - 2).integral
    }

    func draw() {
        if let ring {
            Self.color(style.fovColor, fallback: .systemPurple).setStroke()
            let path = style.square ? NSBezierPath(rect: ring) : NSBezierPath(ovalIn: ring)
            path.lineWidth = 1
            path.stroke()
        }
        guard let box else { return }
        let color = Self.color(style.boxColor, fallback: .cyan)
        color.withAlphaComponent(color.alphaComponent * opacity).setStroke()
        let radius = max(0, min(style.radius, min(box.width, box.height) / 2))
        let border = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        border.lineWidth = thickness
        border.stroke()
        if let (start, end) = trace {
            let path = NSBezierPath()
            path.move(to: start)
            path.line(to: end)
            path.lineWidth = thickness
            path.stroke()
        }
        if let (label, rect) = label {
            NSColor.black.withAlphaComponent(0.75 * opacity).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            label.draw(in: rect.insetBy(dx: 6, dy: 2))
        }
    }
}
