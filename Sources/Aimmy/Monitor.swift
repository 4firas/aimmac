import SwiftUI
import AimCore
import AimInference
import AimPlatform

struct MonitorView: View {
    @Bindable var session: Session
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 16) {
                AirControls(session: session)
                ZStack {
                    if session.live && !session.prefs.preview {
                        quietPreview
                    } else {
                        Preview(session: session)
                    }
                    VStack {
                        HStack {
                            Label(session.stillURL?.lastPathComponent ?? (session.live ? (session.prefs.preview ? "Live preview" : "Preview off") : "Capture area"),
                                  systemImage: session.stillURL == nil ? "viewfinder" : "photo")
                                .lineLimit(1).truncationMode(.middle)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 11).padding(.vertical, 7).background(.black.opacity(0.65), in: Capsule())
                            Spacer()
                            if session.stillURL == nil && !session.live {
                                Text("\(Int(session.prefs.aim.effectiveFOV(dynamicHeld: false))) px FOV")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if session.stillURL != nil {
                                Button { session.clearImage() } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.bordered).buttonBorderShape(.circle).help("Close image")
                            }
                        }
                        Spacer()
                        if !session.live {
                            Button { session.open(.monitor) } label: {
                                Label(session.stillURL == nil ? "Test image…" : "Choose image…", systemImage: "photo.badge.plus")
                            }.controlSize(.large).disabled(session.busy || session.detector == nil)
                                .background(.black.opacity(0.6), in: Capsule())
                        } else if !session.prefs.preview {
                            Button("Show preview") { session.prefs.preview = true }
                                .help("Runs detection continuously while previewing.")
                        }
                    }.padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.edge))
                .frame(minHeight: 325, maxHeight: .infinity)
                HStack {
                    metric("Model FPS", session.waiting ? "Paused" : session.fps == 0 ? "–" : String(format: "%.0f", session.fps))
                    Divider().frame(height: 34)
                    metric("Inference", session.ms == 0 ? "–" : String(format: "%.1f ms",session.ms))
                    Divider().frame(height: 34)
                    metric(session.live ? "Target" : "Detections", session.live
                        ? (session.boxes.isEmpty ? "–" : session.locked ? "Locked" : "Found")
                        : (session.stillURL == nil ? "–" : String(session.boxes.count)))
                }
                .padding(.vertical, 13).background(Color.panel, in: RoundedRectangle(cornerRadius: 13))
            }
            VStack(alignment: .leading, spacing: 12) {
                Panel("Active model", "cube", spacing: 11) {
                    Menu {
                        ForEach(session.models, id: \.self) { file in
                            Button {
                                session.select(file)
                            } label: {
                                if file.lastPathComponent == session.prefs.model && session.detector != nil {
                                    Label(file.lastPathComponent, systemImage: "checkmark")
                                } else { Text(file.lastPathComponent) }
                            }
                        }
                        Divider()
                        Button("Browse models…") { session.page = .models }
                    } label: {
                        Text(session.loadingName ?? (session.detector == nil ? "Choose a model" : session.prefs.model))
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    }.menuStyle(.borderlessButton).tint(.white).padding(.horizontal, 10).frame(height: 30)
                        .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                        .disabled(session.busy || session.fetching != nil)
                        .help(session.loadingName ?? session.prefs.model)
                    if session.modelMismatch {
                        Button { session.reviewPair = true } label: {
                            Label(session.suggestedModelMissing ? "Suggested model missing…" : "Review suggested model", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }.buttonStyle(.plain).disabled(session.live || session.busy || session.fetching != nil)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Compute", selection: Binding(get: { session.prefs.backend }, set: { value in
                            if let url = session.modelURL { session.select(url, backend: value) }
                        })) {
                            Text("Core ML").tag(Backend.coreML)
                            Text("CPU").tag(Backend.cpu)
                        }.pickerStyle(.segmented).disabled(session.busy || session.fetching != nil)
                        if !session.modelMismatch {
                            Text("Try Core ML first on Apple silicon.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Display", selection: $session.prefs.displayID) {
                        ForEach(session.displays) { display in Text(display.name).tag(display.id) }
                    }.disabled(session.live)
                    Adjust("Min. confidence", $session.prefs.aim.minimumConfidence, 1...100, 1, "%")
                }
                Panel("Quick controls", "slider.horizontal.3", spacing: 11) {
                    Toggle("Live preview", isOn: $session.prefs.preview)
                    Toggle("Aim assist", isOn: $session.prefs.aim.aimAssist).disabled(session.live)
                    Toggle("Auto trigger", isOn: $session.prefs.aim.autoTrigger).disabled(session.live)
                    Toggle("Show field of view", isOn: $session.prefs.aim.showFOV)
                    Toggle("Show detected player", isOn: $session.prefs.aim.showDetectedPlayer)
                }.toggleStyle(.switch).controlSize(.small)
                if session.live {
                    Hint(session.prefs.waitsForHold ? "Release both aim keys to pause detection. Stop live capture to end screen access." :
                         session.prefs.aim.collectData ? "Saved \(session.saved) training frames." :
                         session.needsOutput ? "Input is active outside Aimmy on the selected display." : "Live detection only. Pointer control is off.")
                } else if !session.missing.isEmpty {
                    Button { session.page = .settings } label: {
                        Label("Set up live access (\(session.missing.count) needed)", systemImage: "lock.shield").foregroundStyle(session.highlight)
                    }.buttonStyle(.plain)
                    if !session.modelMismatch {
                        Hint("Test an image first. Live capture needs \(session.missing.map(\.rawValue).joined(separator: ", ")).")
                    }
                } else {
                    Hint(session.prefs.waitsForHold ? "Start live, switch apps and hold \(session.holdHint)." :
                        "Drop a photo to test the model, or start live capture on the selected display.")
                }
                Spacer(minLength: 0)
            }.frame(width: 292)
        }.padding(24)
    }
    private var quietPreview: some View {
        ZStack {
            Color.black.opacity(0.24)
            VStack(spacing: 12) {
                Image(systemName: session.waiting ? "pause.circle" : "waveform.path.ecg")
                    .font(.system(size: 40, weight: .light)).foregroundStyle(session.highlight)
                Text(session.waiting ? "Waiting for an aim key" : session.lateFrame ? "Waiting for a fresh frame" : session.receivedFrame ? "Detection running" : "Waiting for a new frame")
                    .font(.title3.weight(.semibold))
                Text(session.waiting ? "Hold \(session.holdHint) outside Aimmy. Release to pause." :
                    session.lateFrame ? "An out-of-date frame was skipped. Try Core ML and a lower FPS limit." :
                    session.frameDelayed ? "Try moving content on the selected display. If nothing changes, stop and test the screen in Settings." :
                    !session.receivedFrame ? "Keep the selected display active." :
                    !session.needsOutput ? "Detection only. Stop and enable Aim assist if you want pointer movement." :
                    "The selected display is being analysed without drawing a preview.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(2)
                Text(session.prefs.model).lineLimit(2).truncationMode(.middle).font(.callout).foregroundStyle(session.highlight)
            }.padding(.horizontal, 24)
        }
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 19, weight: .medium, design: .rounded)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}

private struct Preview: View {
    let session: Session
    var body: some View {
        let s = session.prefs.aim
        let preview = session.preview, boxes = session.boxes, dynamic = session.dynamic, live = session.live
        let accent = session.accent, highlight = session.highlight
        Canvas { gc, size in
            let bounds = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let span = min(size.width, size.height)
            let idle = preview == nil
            gc.fill(Path(bounds), with: .color(Color(white: 0.035)))
            if idle {
                gc.fill(Path(bounds), with: .radialGradient(Gradient(colors: [accent.opacity(0.20), .clear]),
                                                            center: center, startRadius: 0, endRadius: span * 0.8))
                var grid = Path()
                for i in -45...45 {
                    let offset = CGFloat(i) * 24
                    grid.move(to: CGPoint(x: center.x + offset, y: 0))
                    grid.addLine(to: CGPoint(x: center.x + offset, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: center.y + offset))
                    grid.addLine(to: CGPoint(x: size.width, y: center.y + offset))
                }
                gc.stroke(grid, with: .color(.white.opacity(0.058)), lineWidth: 0.6)
                let radius = span * 0.345
                var ticks = Path()
                for i in 0..<120 {
                    let angle = Double(i) * .pi / 60
                    let r = radius + (i % 10 == 0 ? 14 : 7)
                    ticks.move(to: CGPoint(x: center.x + (radius + 2) * cos(angle), y: center.y + (radius + 2) * sin(angle)))
                    ticks.addLine(to: CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle)))
                }
                gc.stroke(ticks, with: .color(.white.opacity(0.30)), lineWidth: 1)
                let marks = Path(ellipseIn: CGRect(x: center.x - radius * 0.62, y: center.y - radius * 0.62,
                                                   width: radius * 1.24, height: radius * 1.24))
                gc.stroke(marks, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                var mark = Path()
                for angle in [0.0, Double.pi/2, .pi, 3 * .pi/2] {
                    mark.move(to: CGPoint(x: center.x + 8 * cos(angle), y: center.y + 8 * sin(angle)))
                    mark.addLine(to: CGPoint(x: center.x + 21 * cos(angle), y: center.y + 21 * sin(angle)))
                }
                gc.stroke(mark, with: .color(.white.opacity(0.9)), lineWidth: 1.4)
                gc.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)),
                        with: .color(highlight))
            } else if let image = preview {
                let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
                let width = CGFloat(image.width) * scale
                let height = CGFloat(image.height) * scale
                let dest = CGRect(x: center.x - width/2, y: center.y - height/2, width: width, height: height)
                gc.draw(Image(decorative: image, scale: 1), in: dest)
                for box in boxes {
                    let rect = box.rect.applying(CGAffineTransform(scaleX: scale, y: scale))
                        .offsetBy(dx: dest.minX, dy: dest.minY)
                    let color = Color(hex: s.detectedColor)
                    gc.stroke(Path(roundedRect: rect, cornerRadius: s.cornerRadius * scale), with: .color(color), lineWidth: 1.7)
                    let label = "\(box.className)  \(Int((box.confidence * 100).rounded()))%"
                    let text = gc.resolve(Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(.white))
                    let dim = text.measure(in: CGSize(width: min(200, size.width), height: 32))
                    let point = CGPoint(x: max(4, min(rect.minX, size.width - dim.width - 8)), y: max(4, rect.minY - dim.height - 6))
                    gc.fill(Path(roundedRect: CGRect(origin: point, size: dim).insetBy(dx: -4, dy: -3), cornerRadius: 4),
                            with: .color(.black.opacity(0.78)))
                    gc.draw(text, at: point, anchor: .topLeading)
                }
            }
            if idle || (live && s.showFOV) {
                let diameter = span * (idle ? 0.68 : 1) * s.effectiveFOV(dynamicHeld: dynamic) / Double(s.imageSize)
                let area = CGRect(x: center.x - diameter/2, y: center.y - diameter/2, width: diameter, height: diameter)
                gc.stroke(s.fovStyle == .circle ? Path(ellipseIn: area) : Path(area),
                          with: .color(Color(hex: s.fovColor)), lineWidth: 1.5)
            }
        }.accessibilityLabel("Model preview, \(boxes.count) detections")
    }
}

struct AirControls: View {
    @Bindable var session: Session
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "leaf.fill").foregroundStyle(session.prefs.airMode ? Color.mint : session.highlight)
                .font(.system(size: 17))
            VStack(alignment: .leading, spacing: 4) {
                Text(session.recommendsAir && !session.prefs.airMode ? "Air mode · Recommended" : "Air mode")
                    .font(.system(size: 14, weight: .semibold))
                Text(detail).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("Air mode", isOn: Binding(get: { session.prefs.airMode }, set: { session.setAirMode($0) }))
                .labelsHidden().toggleStyle(.switch).disabled(session.live || session.busy || session.fetching != nil)
        }
        .padding(14).background(session.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(session.accent.opacity(0.35)))
        .help("Starts with a smaller aim area, smoothing, no jitter, no preview and a 30 fps cap. Turn off to restore your previous tuning.")
    }
    private var detail: String {
        if !session.prefs.airMode { return "Up to 30 fps with gentler motion and preview off." }
        let cap = "\(session.prefs.liveFPS) fps limit"
        if session.prefs.waitsForHold { return "\(cap) · Hold \(session.holdHint) to detect." }
        if session.prefs.preview { return "\(cap) · Preview keeps detection running." }
        if session.prefs.aim.collectData || session.prefs.aim.constantTracking { return "\(cap) · Continuous detection." }
        return "\(cap) · Enable aim assist to detect only while held."
    }
}
