import SwiftUI
import AimCore
import AimInference
import AimPlatform
import AimKit

struct TuningView: View {
    @Bindable var session: Session
    @State private var reset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch session.page {
                case .targeting: targeting
                case .motion: motion
                case .trigger: trigger
                case .overlay: overlay
                case .controls: controls
                case .performance: performance
                default: settings
                }
            }.padding(24)
        }
        .toggleStyle(.switch).controlSize(.small)
        .alert("Restore Aimmy defaults?", isPresented: $reset) {
            Button("Restore defaults", role: .destructive) { session.reset() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your imported models, saved configs and training files will stay in the library.") }
    }

    private func options<T: CaseIterable & RawRepresentable & Hashable>(_ name: String, _ selection: Binding<T>) -> some View where T.RawValue == String {
        Picker(name, selection: selection) {
            ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
    private func color(_ name: String, _ hex: Binding<String>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(hex.wrappedValue).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            ColorPicker(name, selection: Binding(get: { Color(hex: hex.wrappedValue) }, set: { hex.wrappedValue = $0.hex }),
                        supportsOpacity: false).labelsHidden()
        }
    }

    @ViewBuilder private var targeting: some View {
        HStack(alignment: .top, spacing: 18) {
            Panel("Detection", "scope") {
                Toggle("Aim assist", isOn: $session.prefs.aim.aimAssist).disabled(session.live)
                Toggle("Constant tracking", isOn: $session.prefs.aim.constantTracking).disabled(session.live)
                Hint("Constant tracking moves the pointer without a hold key when assist is on. It disables auto trigger.")
                Divider()
                options("Capture area", $session.prefs.aim.detectionArea).disabled(session.live)
                Picker("Target class", selection: $session.prefs.aim.targetClass) {
                    Text("Best Confidence").tag("Best Confidence")
                    ForEach(session.labels, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Third-person mask", isOn: $session.prefs.aim.thirdPerson)
                Hint("Masks the lower-left quarter of live input.")
                Adjust("Min. confidence", $session.prefs.aim.minimumConfidence, 1...100, 1, "%")
                Adjust("NMS overlap threshold", $session.prefs.aim.nmsThreshold, 0.35...0.75, 0.01)
            }
            VStack(spacing: 18) {
                Panel("Field of view", "circle.dashed") {
                    Adjust("Diameter", $session.prefs.aim.fovSize, 10...Double(max(10, session.prefs.aim.imageSize)), 1, " px")
                    Toggle("Dynamic field of view", isOn: $session.prefs.aim.dynamicFOV).disabled(session.live)
                    Adjust("While held", $session.prefs.aim.dynamicFOVSize, 10...Double(max(10, session.prefs.aim.imageSize)), 1, " px")
                    Hint("Hold \(InputBindings.label(session.prefs.bindings.dynamic)) to switch to the smaller or larger area.")
                }
                Panel("Sticky aim", "lock.viewfinder") {
                    Toggle("Stay on target", isOn: $session.prefs.aim.stickyAim)
                    Adjust("Switch threshold", $session.prefs.aim.stickyThreshold, 0...100)
                    Adjust("Grace period", $session.prefs.aim.stickyGrace, 0...500, 1, " ms")
                    Adjust("Lock strictness", $session.prefs.aim.lockStrictness, 1.2...3.5, 0.05)
                    Adjust("Rescue confidence ratio", $session.prefs.aim.rescueRatio, 0.25...1, 0.01)
                }
            }
        }
    }

    @ViewBuilder private var motion: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 18) {
                Panel("Pointer path", "cursorarrow.motionlines") {
                    options("Path", $session.prefs.aim.movementPath)
                    Adjust("Sensitivity", $session.prefs.aim.sensitivity, 0.01...1, 0.01)
                    Adjust("Jitter", $session.prefs.aim.jitter, 0...15, 1, " px")
                    Toggle("EMA smoothing", isOn: $session.prefs.aim.emaEnabled)
                    if session.prefs.aim.emaEnabled { Adjust("Smoothing", $session.prefs.aim.smoothing, 0.01...1, 0.01) }
                }
                Panel("Prediction", "point.3.connected.trianglepath.dotted") {
                    Toggle("Predict target motion", isOn: $session.prefs.aim.predictions)
                    options("Method", $session.prefs.aim.predictionMethod)
                    switch session.prefs.aim.predictionMethod {
                    case .kalman: Adjust("Lead time", $session.prefs.aim.kalmanLead, 0.02...0.30, 0.01, " s")
                    case .wise: Adjust("Lead time", $session.prefs.aim.wiseLead, 0.02...0.30, 0.01, " s")
                    case .shalloe: Adjust("Lead multiplier", $session.prefs.aim.shalloeMultiplier, 1...10, 0.1, "×")
                    }
                }
            }
            Panel("Aim point", "plus.viewfinder") {
                options("Alignment", $session.prefs.aim.alignment).disabled(session.prefs.aim.percentY)
                Toggle("Relative horizontal offset", isOn: $session.prefs.aim.percentX)
                if session.prefs.aim.percentX { Adjust("From left", $session.prefs.aim.xPercent, 0...100, 1, "%") }
                else { Adjust("X offset", $session.prefs.aim.xOffset, -150...150, 1, " px") }
                Toggle("Relative vertical offset", isOn: $session.prefs.aim.percentY)
                if session.prefs.aim.percentY { Adjust("From bottom", $session.prefs.aim.yPercent, 0...100, 1, "%") }
                Adjust("Y offset", $session.prefs.aim.yOffset, -150...150, 1, " px")
                Hint("Positive pixel offsets move right or down. A relative Y position replaces the alignment and adds the Y offset.")
            }
        }
    }

    @ViewBuilder private var trigger: some View {
        Panel("Auto trigger", "computermouse") {
            Toggle("Click while an aim key is held", isOn: $session.prefs.aim.autoTrigger).disabled(session.live)
            Hint("Requires Accessibility and Input Monitoring. Stop capture before enabling. The trigger pauses while Aimmy is focused or constant tracking is on.")
            Toggle("Require the cursor inside the target", isOn: $session.prefs.aim.cursorCheck)
            Toggle("Spray mode", isOn: $session.prefs.aim.sprayMode)
            if session.prefs.aim.sprayMode { Hint("Holds the left button while the target stays eligible. Release the aim key to stop.") }
            else { Adjust("Delay between clicks", $session.prefs.aim.triggerDelay, 0.01...1, 0.01, " s") }
        }
        Panel("Emergency stop", "stop.circle") {
            if session.allowed.contains(.keys) {
                Text("Press \(InputBindings.label(session.prefs.bindings.emergency)) to stop the live session.")
            } else {
                Hint("Press Command-period while Aimmy is focused. A global stop key requires Input Monitoring.")
            }
            Button("Edit keybinds") { session.page = .controls }
        }
    }

    @ViewBuilder private var overlay: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 18) {
                Panel("Field of view", "circle.dashed") {
                    Toggle("Show field of view", isOn: $session.prefs.aim.showFOV)
                    options("Shape", $session.prefs.aim.fovStyle)
                    color("Outline", $session.prefs.aim.fovColor)
                    Button("Adjust field of view") { session.page = .targeting }
                }
                Panel("Tracers", "line.diagonal") {
                    Toggle("Draw a line to the player", isOn: $session.prefs.aim.showTracers)
                    options("Start at", $session.prefs.aim.tracerPosition)
                    Hint("Tracers and confidence appear when Show detected player is enabled.")
                }
            }
            Panel("Detected player", "person.crop.rectangle") {
                Toggle("Show detected player", isOn: $session.prefs.aim.showDetectedPlayer)
                color("Box and tracer", $session.prefs.aim.detectedColor)
                Toggle("Show confidence", isOn: $session.prefs.aim.showConfidence)
                Adjust("Confidence text size", $session.prefs.aim.fontSize, 1...30, 1, " pt")
                Adjust("Corner radius", $session.prefs.aim.cornerRadius, 0...100, 1, " px")
                Adjust("Border thickness", $session.prefs.aim.borderThickness, 0.1...10, 0.1, " px")
                Adjust("Opacity", $session.prefs.aim.opacity, 0...1, 0.01)
            }
        }
        Hint("The overlay passes clicks through to the selected display. Aimmy excludes its own windows from capture.")
    }

    private func key(_ name: String, _ selection: Binding<String>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Picker(name, selection: selection) {
                ForEach(InputBindings.choices, id: \.self) { Text(InputBindings.label($0)).tag($0) }
            }.labelsHidden().frame(width: 170)
        }
    }
    @ViewBuilder private var controls: some View {
        Panel("Global bindings", "keyboard") {
            key("Primary aim", $session.prefs.bindings.aim)
            key("Secondary aim", $session.prefs.bindings.secondary)
            key("Dynamic field of view", $session.prefs.bindings.dynamic)
            key("Emergency stop", $session.prefs.bindings.emergency)
            Divider()
            Toggle("Enable model switching", isOn: $session.prefs.aim.enableModelSwitch)
            key("Next model", $session.prefs.bindings.modelSwitch)
            Button("Reset bindings") { session.prefs.bindings = InputBindings() }
        }.disabled(session.live)
        Hint("Bindings use physical key positions. Global keys are active during live capture with Input Monitoring access. Stop capture to edit them. Command-period also stops a session while Aimmy is focused.")
    }

    @ViewBuilder private var performance: some View {
        AirControls(session: session)
        Panel("Runtime", "cpu") {
            HStack {
                Text(session.prefs.model).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("ONNX Runtime \(Detector.runtimeVersion)").foregroundStyle(.secondary)
            }
            if let model = session.info {
                Hint("\(model.format)  ·  \(model.precision)  ·  \(model.backend.title)  ·  Output \(String(describing: model.outputShape))")
                HStack {
                    if model.dynamic {
                        Picker("Image size", selection: Binding(get: { model.width }, set: { size in
                            if let file = session.modelURL { session.select(file, size: size) }
                        })) {
                            ForEach(session.sizeOptions, id: \.self) { Text("\($0) px").tag($0) }
                        }.disabled(session.busy)
                    } else {
                        Text("Fixed input").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(model.width) × \(model.height) px").monospacedDigit()
                    }
                }
            }
            Adjust("Live FPS limit", $session.prefs.aim.fpsLimit, session.prefs.airMode ? 1...30 : 0...240, 1, " fps").disabled(session.live)
            Toggle("Render live preview", isOn: $session.prefs.preview)
        }
        Panel("Performance test", "stopwatch") {
            Hint("Measures preprocessing, inference and decoding on a synthetic frame after four warmups. Display capture and pointer movement are excluded. Air mode suggests up to 30 fps using slower frames in the test. Standard mode uses 90% of average throughput.")
            HStack {
                Button("Run benchmark") { session.benchmark() }.buttonStyle(.borderedProminent)
                    .disabled(session.live || session.busy || session.detector == nil)
                if !session.benchmarkStatus.isEmpty { ProgressView().controlSize(.small); Text(session.benchmarkStatus) }
            }
            if !session.results.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 12) {
                    GridRow {
                        Text("Size"); Text("Throughput"); Text("Median"); Text("95th percentile"); Text("Live cap")
                    }.foregroundStyle(.secondary)
                    ForEach(session.results) { result in
                        GridRow {
                            Text("\(result.size) px")
                            Text(String(format: "%.1f fps", result.fps))
                            Text(String(format: "%.2f ms", result.median))
                            Text(String(format: "%.2f ms", result.p95))
                            Button("Use \(session.prefs.suggestedCap(result)) fps") { session.use(result) }.disabled(session.live || session.busy)
                        }
                    }
                }.monospacedDigit()
            }
        }
    }

    @ViewBuilder private var settings: some View {
        Panel("macOS permissions", "lock.shield") {
            ForEach(Access.allCases, id: \.self) { permission in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.rawValue).fontWeight(.medium)
                        Hint(permission.detail)
                    }
                    Spacer()
                    if session.allowed.contains(permission) {
                        Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.mint)
                    } else {
                        Button("Request access") { permission.request(); session.refreshAccess() }
                            .accessibilityLabel("Request \(permission.rawValue)")
                    }
                }
            }
            Divider()
            HStack {
                Hint("After changing permissions, quit and reopen Aimmy if required.")
                Spacer()
                Button("Check again") { session.refreshAccess() }
            }
        }
        HStack(alignment: .top, spacing: 18) {
            Panel("Training data", "photo.stack") {
                Toggle("Save live frames", isOn: $session.prefs.aim.collectData).disabled(session.live)
                Toggle("Write YOLO labels", isOn: $session.prefs.aim.autoLabel).disabled(session.live)
                Hint("Saves the captured square locally up to twice per second. Frames can contain private information. Constant tracking requires labels to save frames.")
                HStack {
                    Button("Images") { NSWorkspace.shared.open(session.library.images) }
                    Button("Labels") { NSWorkspace.shared.open(session.library.labels) }
                    Spacer()
                    Text("\(session.saved) saved").foregroundStyle(.secondary)
                }
            }
            Panel("Appearance", "paintpalette") {
                color("Theme", $session.prefs.aim.themeColor)
                Toggle("Pointer glow", isOn: $session.prefs.glow)
                Toggle("Keep window on top", isOn: $session.prefs.topmost)
                Button("Restore defaults…") { reset = true }.disabled(session.live || session.busy)
            }
        }
        Panel("Aimmy for macOS", "info.circle") {
            Hint("Independent Apple silicon port of Aimmy by BabyHamsta, MarsQQ and Taylor. Noncommercial use under the upstream licence.")
            HStack {
                Link("Upstream source", destination: URL(string: "https://github.com/Babyhamsta/Aimmy")!)
                Button("Licences") { NSWorkspace.shared.open(session.library.resources) }
                Button("Library folder") { NSWorkspace.shared.open(session.library.root) }
            }
        }
    }
}
