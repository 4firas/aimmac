import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AimCore
import AimInference
import AimPlatform
import AimKit
import AimLive

enum Page: String, CaseIterable, Identifiable {
    case monitor = "Monitor", models = "Models", profiles = "Configs"
    case targeting = "Targeting", motion = "Movement", trigger = "Auto trigger", overlay = "Overlay"
    case controls = "Keybinds", performance = "Performance", settings = "Settings"

    var id: Self { self }
    var icon: String {
        switch self {
        case .monitor: "viewfinder"
        case .models: "cube"
        case .profiles: "doc.on.doc"
        case .targeting: "scope"
        case .motion: "point.topleft.down.to.point.bottomright.curvepath"
        case .trigger: "computermouse"
        case .overlay: "square.on.square.dashed"
        case .controls: "keyboard"
        case .performance: "gauge.with.dots.needle.67percent"
        case .settings: "gearshape"
        }
    }
}

struct Preferences: Codable, Equatable {
    var aim = AimSettings()
    var bindings = InputBindings()
    var backend = Backend.coreML
    var displayID: UInt32 = 0
    var model = "AIOv10.onnx"
    var config = ""
    var topmost = false
    var preview = true
    var glow = true
    var beforeAir: SavedTuning?
}

enum Access: String, CaseIterable {
    case screen = "Screen Recording", keys = "Input Monitoring", pointer = "Accessibility"
    var detail: String {
        switch self {
        case .screen: "Read the selected display during live sessions."
        case .keys: "Listen for hold keys and the emergency stop."
        case .pointer: "Move the pointer and click when enabled."
        }
    }
    var allowed: Bool {
        switch self {
        case .screen: PlatformPermissions.screen
        case .keys: PlatformPermissions.inputMonitoring
        case .pointer: PlatformPermissions.accessibility
        }
    }
    var privacyPane: String {
        switch self {
        case .screen: "ScreenCapture"
        case .keys: "ListenEvent"
        case .pointer: "Accessibility"
        }
    }
    func request() {
        switch self {
        case .screen: PlatformPermissions.requestScreen()
        case .keys: PlatformPermissions.requestInputMonitoring()
        case .pointer: PlatformPermissions.requestAccessibility()
        }
    }
}

@MainActor @Observable
final class Session {
    let library: Library
    var prefs: Preferences {
        didSet {
            guard prefs != oldValue else { return }
            if let data = try? JSONEncoder().encode(prefs) { defaults?.set(data, forKey: "preferences1") }
            if oldValue.displayID != prefs.displayID { screenTestResult = nil }
            if oldValue.topmost != prefs.topmost { applyWindowLevel() }
            if oldValue.aim.autoTrigger && !prefs.aim.autoTrigger { monitor.release() }
            if oldValue.model != prefs.model || oldValue.config != prefs.config ||
                oldValue.aim.suggestedModel != prefs.aim.suggestedModel { approvedPair = nil }
            processor?.update(prefs.aim, preview: prefs.preview)
            if live { refreshGate() }
            if !prefs.preview && live { preview = nil }
            if !live && stillURL != nil && (oldValue.aim.minimumConfidence != prefs.aim.minimumConfidence ||
                oldValue.aim.nmsThreshold != prefs.aim.nmsThreshold || oldValue.aim.targetClass != prefs.aim.targetClass) {
                scheduleStill()
            }
        }
    }
    var page: Page = .monitor
    var models = [URL]()
    var configs = [URL]()
    var catalog: Catalog?
    var fetching: String?
    var displays = [CaptureDisplay]()
    var allowed = Set<Access>()
    var message: String?
    var pendingConfig: ConfigChoice?
    var reviewPair = false
    var approvedPair: [String]? {
        didSet { defaults?.set(approvedPair, forKey: "confirmedModelPair") }
    }
    var requestedAccess = Set<Access>()
    var accessProblem: String?
    var checkingDisplay = false
    @ObservationIgnored var screenProbe: ScreenCapture?
    @ObservationIgnored var probeTimeout: Task<Void, Never>?
    var screenTestResult: String?
    var receivedFrame = false
    var lateFrame = false
    var frameDelayed = false
    @ObservationIgnored private var firstFrameCheck: Task<Void, Never>?
    var waiting = false
    var loadingName: String?
    let recommendsAir: Bool
    var notice = ""
    var detector: Detector?
    var live = false
    var starting = false
    var loading = false
    var working = false
    var results = [Benchmark]()
    var benchmarkStatus = ""
    var stillURL: URL?
    var preview: CGImage?
    var boxes = [Detection]()
    var ms: Double = 0
    var fps: Double = 0
    var saved = 0
    var locked = false
    var hotkeys = false
    var dynamic = false
    var busy: Bool { loading || working || starting || checkingDisplay }
    var needsOutput: Bool { prefs.aim.aimAssist || (prefs.aim.autoTrigger && !prefs.aim.constantTracking) }
    var neededAccess: [Access] {
        var needed: [Access] = [.screen]
        if needsOutput || prefs.aim.dynamicFOV { needed.append(.keys) }
        if needsOutput { needed.append(.pointer) }
        return needed
    }
    var missing: [Access] {
        neededAccess.filter { !allowed.contains($0) }
    }
    var modelURL: URL? { models.first { $0.lastPathComponent == prefs.model } }
    var info: ModelInfo? { detector?.info }
    var labels: [String] { Array(Set(info?.labels.values.map { $0 } ?? [])).sorted() }
    var sizeOptions: [Int] { Array(Set([160, 256, 320, 416, 512, 640, prefs.aim.imageSize])).sorted() }
    var pauseLabel: String { hotkeys ? InputBindings.label(prefs.bindings.emergency) : "⌘." }

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let monitor = InputMonitor()
    @ObservationIgnored private let overlay = AimOverlay()
    @ObservationIgnored private var capture: ScreenCapture?
    @ObservationIgnored private var processor: LiveProcessor?
    @ObservationIgnored private var engine = AimEngine()
    @ObservationIgnored private var liveID = UUID()
    @ObservationIgnored private var loadID = UUID()
    private var resume = false
    @ObservationIgnored private var releaseVersion: UInt = 0
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var timerStart = 0.0
    @ObservationIgnored private var samples = 0
    @ObservationIgnored private var totalMS = 0.0
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    init(library: Library = Library(), defaults: UserDefaults? = .standard,
         recommendsAir: Bool = Preferences.baseM1) {
        self.recommendsAir = recommendsAir
        self.library = library
        self.defaults = defaults
        self.approvedPair = defaults?.stringArray(forKey: "confirmedModelPair")
        let existing = defaults?.data(forKey: "preferences1").flatMap {
            try? JSONDecoder().decode(Preferences.self, from: $0)
        }
        var saved = existing ?? Preferences()
        if existing == nil && recommendsAir { saved.enableAir() }
        // Recording and system input are explicit opt-ins on each launch.
        saved.aim.collectData = false
        saved.aim.aimAssist = false
        saved.aim.autoTrigger = false
        saved.aim.constantTracking = false
        prefs = saved
        do {
            try library.prepare()
            catalog = try Catalog.parse(Data(contentsOf: library.catalog))
        } catch { message = error.localizedDescription }
        reloadFiles()
        refreshAccess()
    }

    func launch() {
        guard detector == nil && !loading else { return }
        applyWindowLevel()
        if let url = modelURL { select(url) }
        else { message = "The last model, \(prefs.model), is missing. Select a model in Models to continue."; page = .models }
    }
    func applyWindowLevel() {
        NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) })?.level = prefs.topmost ? .floating : .normal
    }
    func refreshAccess() {
        displays = ScreenCapture.displays
        if !displays.contains(where: { $0.id == prefs.displayID }) {
            if live || resume {
                stop()
                message = "The selected display disconnected. Choose a display before restarting."
            }
            prefs.displayID = displays.first?.id ?? 0
        }
        updateAccess(Set(Access.allCases.filter(\.allowed)))
    }

    func updateAccess(_ grants: Set<Access>) {
        guard allowed != grants else { return }
        allowed = grants
        if !grants.contains(.screen) { screenTestResult = nil }
        if live && (!missing.isEmpty || (hotkeys && !allowed.contains(.keys))) {
            stop()
            accessProblem = "Access changed. Check the permissions below before restarting."
            page = .settings
        }
    }
    func notify(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = "" }
        }
    }
    func reloadFiles() {
        models = library.list(models: true)
        configs = library.list(models: false)
        if detector != nil && modelURL == nil && !loading {
            stop()
            clearImage()
            detector = nil
            page = .models
            message = "The active model file is missing. Choose another model."
        }
        if !configs.contains(where: { $0.lastPathComponent == prefs.config }) { prefs.config = "" }
    }

    func select(_ url: URL, backend: Backend? = nil, size: Int? = nil, config: ConfigChoice? = nil) {
        let originalDisplay = prefs.displayID
        let restart = live || resume
        endCapture(keepKeys: restart)
        resume = restart
        let token = UUID()
        loadID = token
        loading = true
        loadingName = url.lastPathComponent
        let mode = backend ?? prefs.backend
        let dimension = size ?? config?.aim.imageSize ?? prefs.aim.imageSize
        let lastImage = stillURL
        analysisTask?.cancel()
        working = false
        Task {
            do {
                let model = try await Task.detached(priority: .userInitiated) {
                    try Detector(model: url, backend: mode, imageSize: dimension)
                }.value
                guard loadID == token else { return }
                detector = model
                results = []
                benchmarkStatus = ""
                var next = config?.applying(to: prefs, size: model.info.width, labels: labels) ?? prefs
                if config == nil && next.aim.fovSize == Double(next.aim.imageSize) { next.aim.fovSize = Double(model.info.width) }
                next.model = url.lastPathComponent
                next.backend = mode
                next.aim.imageSize = model.info.width
                if !labels.contains(next.aim.targetClass) { next.aim.targetClass = "Best Confidence" }
                next.aim.fovSize = min(next.aim.fovSize, Double(model.info.width))
                next.aim.dynamicFOVSize = min(next.aim.dynamicFOVSize, Double(model.info.width))
                prefs = next
                if config?.useCurrentModel == true { approveActivePair() }
                loading = false
                loadingName = nil
                let shouldResume = resume
                resume = false
                live = false
                if let config { notify("Applied \(config.name) with \(prefs.model).") }
                else if page == .models { notify("Loaded \(prefs.model)") }
                if shouldResume { monitor.stop(); hotkeys = false; start(expectedDisplay: originalDisplay) }
                else if let lastImage { runStill(lastImage) }
            } catch {
                guard loadID == token else { return }
                loading = false
                loadingName = nil
                stop()
                if mode == .coreML && detector == nil {
                    notify("Core ML failed. Trying the same model on CPU.")
                    select(url, backend: .cpu, size: size, config: config)
                    return
                }
                let active = detector != nil ? " \(prefs.model) is still loaded." : " Choose a model in Models."
                message = "Could not load \(url.lastPathComponent).\(active) \(error.localizedDescription)"
            }
        }
    }
    func nextModel() {
        guard prefs.aim.enableModelSwitch, models.count > 1, !busy, fetching == nil,
              let index = models.firstIndex(where: { $0.lastPathComponent == prefs.model }) else { return }
        select(models[(index + 1) % models.count])
    }

    func start(expectedDisplay: UInt32? = nil) {
        guard !live, !busy, fetching == nil, let detector else { return }
        if modelMismatch { reviewPair = true; return }
        let selectedDisplay = expectedDisplay ?? prefs.displayID
        refreshAccess()
        guard prefs.displayID != 0, prefs.displayID == selectedDisplay else {
            message = "The selected display disconnected. Check the current display before restarting."
            return
        }
        if prefs.aim.constantTracking && prefs.aim.collectData && !prefs.aim.autoLabel {
            message = "Turn on YOLO labels or disable frame saving before using constant tracking."
            return
        }
        if prefs.aim.autoTrigger && prefs.aim.constantTracking {
            message = "Turn off constant tracking to use auto trigger, or disable auto trigger."
            return
        }
        guard missing.isEmpty else {
            page = .settings
            accessProblem = nil
            return
        }
        guard detector.info.width == detector.info.height else {
            message = "Live capture requires a square model. Use Test image for this model."
            return
        }
        let keys = prefs.bindings
        if allowed.contains(.keys), prefs.aim.enableModelSwitch,
           [keys.aim, keys.secondary, keys.dynamic].contains(keys.modelSwitch) {
            message = "Choose a separate model switch key or turn off model switching."
            return
        }
        if allowed.contains(.keys) && [keys.aim, keys.secondary, keys.dynamic, keys.modelSwitch].contains(keys.emergency) {
            message = "Choose a separate emergency stop key."
            return
        }
        let id = UUID()
        liveID = id
        let capture = ScreenCapture()
        self.capture = capture
        let worker = LiveProcessor(model: detector, settings: prefs.aim, library: library)
        processor = worker
        worker.update(prefs.aim, preview: prefs.preview)
        if allowed.contains(.keys) {
            do {
                try monitor.start(bindings: keys, onStop: { [weak self] in self?.stop() },
                                  onSwitch: { [weak self] in self?.nextModel() })
                monitor.onHoldChange = { [weak self] in self?.refreshGate() }
                hotkeys = true
            } catch {
                if neededAccess.contains(.keys) {
                    stop()
                    accessProblem = "Aimmy couldn’t start listening for keys. Check Input Monitoring for this copy, then quit and reopen Aimmy."
                    page = .settings
                    return
                }
                monitor.stop()
                notify("Global shortcuts unavailable. Use Stop in Aimmy or the menu bar.")
            }
        }
        accessProblem = nil
        clearImage()
        saved = 0
        live = true
        starting = true
        engine.reset()
        releaseVersion = monitor.aimReleaseVersion
        samples = 0
        totalMS = 0
        timerStart = ProcessInfo.processInfo.systemUptime
        let s = prefs.aim
        let displayID = prefs.displayID
        let frameLimit = prefs.liveFPS
        refreshGate()
        Task { [self] in
            guard liveID == id else { return }
            do {
                try await capture.start(displayID: displayID, size: s.imageSize, fps: frameLimit,
                                        followCursor: s.detectionArea == .mouse, gate: worker.gate, onFrame: { [weak self] frame in
                    worker.submit(frame) { [weak self] result in
                        guard let self, self.liveID == id else { return }
                        switch result {
                        case .success(let value): self.present(value)
                        case .failure(let error): self.stop(); self.message = error.localizedDescription
                        }
                    }
                }, onError: { [weak self] error in
                    guard let self, self.liveID == id else { return }
                    self.handleCaptureFailure(error)
                })
                if liveID == id { starting = false; checkFirstFrame() }
                else { await capture.stop() }
            } catch {
                guard liveID == id else { return }
                handleCaptureFailure(error)
            }
        }
    }

    func stop() { cancelProbe(); endCapture(keepKeys: false) }

    private func handleCaptureFailure(_ error: Error) {
        stop()
        refreshAccess()
        accessProblem = "Couldn’t start or continue capture. \(error.localizedDescription)"
        page = .settings
    }

    private func checkFirstFrame() {
        firstFrameCheck?.cancel()
        frameDelayed = false
        lateFrame = false
        guard live, !starting, !waiting, !receivedFrame else { return }
        firstFrameCheck = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, live, !waiting, !receivedFrame else { return }
            frameDelayed = true
        }
    }

    private func endCapture(keepKeys: Bool) {
        resume = false
        liveID = UUID()
        if keepKeys { monitor.release() }
        else { monitor.stop(); hotkeys = false }
        monitor.onHoldChange = nil
        waiting = false
        firstFrameCheck?.cancel()
        frameDelayed = false
        lateFrame = false
        receivedFrame = false
        processor?.cancel()
        processor = nil
        if let capture { Task { await capture.stop() } }
        capture = nil
        overlay.hide()
        if live { clearImage() }
        live = keepKeys
        starting = false
        fps = 0
        locked = false
        dynamic = false
    }

    private func overlayStyle() -> OverlayStyle {
        let s = prefs.aim
        var style = OverlayStyle()
        style.square = s.fovStyle == .rectangle
        style.fovColor = s.fovColor
        style.boxColor = s.detectedColor
        style.tracer = s.showTracers ? s.tracerPosition.rawValue : nil
        style.radius = s.cornerRadius
        style.thickness = s.borderThickness
        style.opacity = s.opacity
        style.fontSize = s.fontSize
        return style
    }

    private func refreshGate() {
        guard live, let processor else { return }
        let s = prefs.aim
        let idle = prefs.waitsForHold && !monitor.aimHeld && !monitor.secondaryHeld
        if processor.gate.setIdle(idle) {
            waiting = idle
            receivedFrame = false
            checkFirstFrame()
            engine.reset()
            monitor.release()
            samples = 0
            totalMS = 0
            timerStart = ProcessInfo.processInfo.systemUptime
            ms = 0
            fps = 0
            locked = false
            boxes = []
            preview = nil
            overlay.hide()
        }
        if idle, let display = displays.first(where: { $0.id == prefs.displayID }) {
            dynamic = monitor.dynamicHeld
            overlay.updateIdle(display: display, size: s.imageSize, followCursor: s.detectionArea == .mouse,
                               fov: s.showFOV ? s.effectiveFOV(dynamicHeld: dynamic) : nil, style: overlayStyle())
        }
    }

    private func present(_ observation: ObservationFrame) {
        guard live, !waiting else { return }
        let s = prefs.aim
        let source = observation.source
        if monitor.aimReleaseVersion != releaseVersion {
            releaseVersion = monitor.aimReleaseVersion
            engine.reset()
        }
        let held = monitor.aimHeld || monitor.secondaryHeld
        if (held || s.constantTracking) && needsOutput &&
            !monitor.permits(frameTime: source.time, constant: s.constantTracking) {
            monitor.release()
            engine.reset()
            lateFrame = true
            overlay.hide()
            boxes = []
            locked = false
            return
        }
        if lateFrame { lateFrame = false }
        let first = !receivedFrame
        if first {
            receivedFrame = true
            firstFrameCheck?.cancel()
            frameDelayed = false
        }
        let result = engine.process(observation.detections, settings: s, time: source.time, held: held,
                                    dynamicHeld: monitor.dynamicHeld, cursor: source.cursor,
                                    origin: source.origin, visible: source.visible)
        if result.overloaded {
            stop()
            message = "Too many detections to track. Increase minimum confidence or choose another model."
            return
        }
        if s.aimAssist {
            monitor.move(dx: result.movement.x, dy: result.movement.y, frame: source, constant: s.constantTracking)
        }
        if s.autoTrigger {
            monitor.trigger(eligible: result.trigger, spray: s.sprayMode, delay: s.triggerDelay, frame: source,
                            cursorTarget: s.cursorCheck ? result.target?.rect : nil)
        }
        let target = s.showDetectedPlayer ? result.target : nil
        if s.showFOV || target != nil {
            var style = overlayStyle()
            style.className = target?.className ?? ""
            overlay.update(frame: source, fov: s.showFOV ? result.fov : nil, box: target?.rect,
                           confidence: s.showConfidence ? target?.confidence : nil, style: style)
        } else { overlay.hide() }
        samples += 1
        totalMS += observation.inferenceMS
        let now = ProcessInfo.processInfo.systemUptime
        if now - timerStart >= 0.5 {
            fps = Double(samples) / (now - timerStart)
            ms = totalMS / Double(samples)
            samples = 0
            totalMS = 0
            timerStart = now
        }
        if first { ms = observation.inferenceMS }
        if first || observation.preview != nil || !prefs.preview && samples == 0 {
            preview = prefs.preview ? observation.preview : nil
            boxes = result.target.map { [$0] } ?? []
            locked = result.locked
            dynamic = monitor.dynamicHeld
        }
        if saved != observation.captureNumber { saved = observation.captureNumber }
    }
}

extension Session {
    func clearImage() {
        analysisTask?.cancel()
        working = false
        stillURL = nil
        boxes = []
        preview = nil
        ms = 0
    }
    private func scheduleStill() {
        guard let url = stillURL else { return }
        analysisTask?.cancel()
        analysisTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { runStill(url) }
        }
    }
    func runStill(_ url: URL) {
        guard !live, !loading, let detector else { return }
        clearImage()
        working = true
        stillURL = url
        let s = prefs.aim
        let selected = info?.labels.first { $0.value == s.targetClass }?.key
        analysisTask = Task {
            do {
                let (image, boxes, elapsed) = try await Task.detached(priority: .userInitiated) {
                    let image = try Images.load(url)
                    let start = ProcessInfo.processInfo.systemUptime
                    let boxes = try detector.detect(image, confidence: s.minimumConfidence / 100,
                                                    iou: s.nmsThreshold, classID: selected)
                    return (image, boxes.map(\.core), (ProcessInfo.processInfo.systemUptime - start) * 1000)
                }.value
                guard !Task.isCancelled else { return }
                preview = image
                self.boxes = boxes
                ms = elapsed
                working = false
            } catch {
                guard !Task.isCancelled else { return }
                clearImage()
                message = error.localizedDescription
            }
        }
    }

    func benchmark() {
        guard !live, !busy, let detector, let url = modelURL else { return }
        clearImage()
        results = []
        working = true
        let sizes = detector.info.dynamic ? sizeOptions : [detector.info.width]
        analysisTask = Task {
            defer { if !Task.isCancelled { working = false; benchmarkStatus = "" } }
            for size in sizes {
                benchmarkStatus = "Measuring \(size) × \(size)…"
                do {
                    let row = try await Task.detached(priority: .userInitiated) {
                        let model = try detector.info.width == size ? detector : Detector(model: url,
                            backend: detector.info.backend, imageSize: size)
                        return try Benchmark.measure(model)
                    }.value
                    guard !Task.isCancelled else { return }
                    results.append(row)
                } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                    return
                }
            }
        }
    }
    func use(_ benchmark: Benchmark) {
        let cap = prefs.suggestedCap(benchmark)
        prefs.aim.fpsLimit = Double(cap)
        if let url = modelURL, benchmark.size != prefs.aim.imageSize { select(url, size: benchmark.size) }
        notify("Set the cap to \(cap) fps at \(benchmark.size) px.")
    }

    func open(_ type: Page) {
        let panel = NSOpenPanel()
        let ext = type == .models ? "onnx" : "cfg"
        panel.allowedContentTypes = type == .monitor ? [.image] : [UTType(filenameExtension: ext) ?? .data]
        panel.prompt = type == .monitor ? "Run model" : "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        handle(url)
    }
    func handle(_ url: URL) {
        guard !busy, fetching == nil, url.isFileURL else {
            notify("Wait for the current operation to finish and try again.")
            return
        }
        switch url.pathExtension.lowercased() {
        case "onnx", "cfg":
            let isModel = url.pathExtension.lowercased() == "onnx"
            page = isModel ? .models : .profiles
            let library = self.library
            if let file = (isModel ? models : configs).first(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
                activate(file)
                return
            }
            guard fetching == nil else { return }
            fetching = url.lastPathComponent
            Task {
                defer { fetching = nil }
                do {
                    let file = try await Task.detached {
                        try library.install(Data(contentsOf: url, options: .mappedIfSafe), name: url.lastPathComponent)
                    }.value
                    fetching = nil
                    reloadFiles()
                    if !busy { activate(file) }
                } catch { message = error.localizedDescription }
            }
        default:
            guard !live else { notify("Stop live capture before testing an image."); return }
            page = .monitor
            runStill(url)
        }
    }
    func activate(_ file: URL) {
        if file.pathExtension.lowercased() == "onnx" { select(file); return }
        do {
            let choice = try ConfigChoice(file, preferences: prefs)
            pendingConfig = choice
            if modelMismatch {
                if live { stop() }
                reviewPair = true
                return
            }
            pendingConfig = nil
            apply(choice)
        } catch { message = error.localizedDescription }
    }

    func apply(_ choice: ConfigChoice) {
        if let modelURL, info?.dynamic == true, choice.aim.imageSize != prefs.aim.imageSize {
            select(modelURL, config: choice)
            return
        }
        let next = choice.applying(to: prefs, size: prefs.aim.imageSize, labels: labels)
        let restart = live && (next.aim.detectionArea != prefs.aim.detectionArea || next.liveFPS != prefs.liveFPS)
        prefs = next
        if choice.useCurrentModel { approveActivePair() }
        if restart { stop(); start(expectedDisplay: next.displayID) }
        else { engine.reset() }
        notify("Applied \(choice.name)")
    }

    func saveConfig() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cfg") ?? .data]
        panel.directoryURL = library.configs
        panel.nameFieldStringValue = prefs.config.isEmpty ? "My settings.cfg" : prefs.config
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var s = prefs.aim
            s.suggestedModel = prefs.model
            try s.configData().write(to: url, options: .atomic)
            reloadFiles()
            if configs.contains(url) { prefs.config = url.lastPathComponent }
            notify("Saved \(url.lastPathComponent)")
        } catch { message = error.localizedDescription }
    }
    func syncCatalog() {
        guard !live, !busy, fetching == nil else { return }
        fetching = "catalog"
        Task {
            defer { fetching = nil }
            do {
                let latest = try await Catalog.latest()
                catalog = latest
                notify("Catalog updated to \(latest.sha.prefix(8)).")
            } catch { message = error.localizedDescription }
        }
    }
    func download(_ entry: Catalog.Entry, config: ConfigChoice? = nil) {
        guard !busy, !live, fetching == nil, let catalog else { return }
        fetching = entry.path
        Task {
            defer { fetching = nil }
            do {
                let url = try await catalog.download(entry, to: library)
                fetching = nil
                useDownload(url, config: config)
            } catch { message = error.localizedDescription }
        }
    }
    func trash(_ file: URL) {
        guard file != library.bundled, file != modelURL, !busy else { return }
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            reloadFiles()
        } catch { message = error.localizedDescription }
    }
    func reset() {
        guard !live, !busy else { return }
        clearImage()
        detector = nil
        approvedPair = nil
        var next = Preferences()
        if recommendsAir { next.enableAir() }
        prefs = next
        refreshAccess()
        select(library.bundled)
    }
}
