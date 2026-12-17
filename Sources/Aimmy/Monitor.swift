import SwiftUI
import AimCore
import AimInference
import AimPlatform

struct MonitorView: View {
    @Bindable var session: Session
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 16) {
                ZStack {
                    Preview(session: session)
                    VStack {
                        HStack {
                            Label(session.stillURL?.lastPathComponent ?? (session.live ? "Live preview" : "Capture area"),
                                  systemImage: session.stillURL == nil ? "viewfinder" : "photo")
                                .lineLimit(1).truncationMode(.middle)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 11).padding(.vertical, 7).background(.black.opacity(0.65), in: Capsule())
                            Spacer()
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
                            Text("Preview off").foregroundStyle(.secondary)
                        }
                    }.padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.edge))
                .frame(minHeight: 325, maxHeight: .infinity)
                HStack {
                    metric("Live FPS", session.fps == 0 ? "–" : String(format: "%.0f", session.fps))
                    Divider().frame(height: 34)
                    metric("Inference", session.ms == 0 ? "–" : String(format: "%.1f ms",session.ms))
                    Divider().frame(height: 34)
                    metric(session.live ? "Target" : "Detections", session.live
                        ? (session.boxes.isEmpty ? "–" : session.locked ? "Locked" : "Found")
                        : (session.stillURL == nil ? "–" : String(session.boxes.count)))
                }
                .padding(.vertical, 13).background(Color.panel, in: RoundedRectangle(cornerRadius: 13))
            }
            VStack(alignment: .leading, spacing: 16) {
                Panel("Inference", "cpu") {
                    Picker("Model", selection: Binding(get: { session.prefs.model }, set: { name in
                        if let url = session.models.first(where: { $0.lastPathComponent == name }) { session.select(url) }
                    })) {
                        ForEach(session.models, id: \.self) { file in
                            Text(file.deletingPathExtension().lastPathComponent).tag(file.lastPathComponent)
                        }
                    }.disabled(session.busy).lineLimit(1).truncationMode(.middle)
                    Picker("Compute", selection: Binding(get: { session.prefs.backend }, set: { value in
                        if let url = session.modelURL { session.select(url, backend: value) }
                    })) {
                        ForEach(Backend.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).disabled(session.busy)
                    Picker("Display", selection: $session.prefs.displayID) {
                        ForEach(session.displays) { display in Text(display.name).tag(display.id) }
                    }.disabled(session.live)
                    Adjust("Min. confidence", $session.prefs.aim.minimumConfidence, 1...100, 1, "%")
                }
                Panel("Quick controls", "slider.horizontal.3") {
                    Toggle("Aim assist", isOn: $session.prefs.aim.aimAssist).disabled(session.live)
                    Toggle("Auto trigger", isOn: $session.prefs.aim.autoTrigger).disabled(session.live)
                    Toggle("Show field of view", isOn: $session.prefs.aim.showFOV)
                    Toggle("Show detected player", isOn: $session.prefs.aim.showDetectedPlayer)
                }.toggleStyle(.switch).controlSize(.small)
                if session.live {
                    Hint(session.prefs.aim.collectData ? "Saved \(session.saved) training frames." :
                         session.needsOutput ? "Input is active outside Aimmy on the selected display." : "Live detection only. Pointer control is off.")
                } else if !session.missing.isEmpty {
                    Button { session.page = .settings } label: {
                        Label("Set up live access", systemImage: "lock.shield").foregroundStyle(session.highlight)
                    }.buttonStyle(.plain)
                    Hint("Test images work without permissions. Live capture needs \(session.missing.map(\.rawValue).joined(separator: " and ")).")
                } else {
                    Hint("Drop a photo to test the model, or start live capture on the selected display.")
                }
                Spacer(minLength: 0)
            }.frame(width: 282)
        }.padding(24)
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
                let label = "\(Int(s.effectiveFOV(dynamicHeld: false))) PX  ·  FOV"
                gc.draw(Text(label).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundColor(.secondary),
                        at: CGPoint(x: center.x, y: center.y + 45))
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
