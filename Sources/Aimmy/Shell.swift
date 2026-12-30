import SwiftUI
import AimKit
import AimInference
import AimPlatform

extension Color {
    init(hex: String) {
        let rgb = Int(hex.suffix(6), radix: 16) ?? 0x722ED1
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#722ED1" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }
    static let panel = Color.white.opacity(0.043)
    static let edge = Color.white.opacity(0.09)
}

extension Session {
    var accent: Color { Color(hex: prefs.aim.themeColor) }
    var highlight: Color { Color(nsColor: NSColor(accent).blended(withFraction: 0.45, of: .white) ?? .white) }
    var status: String {
        if loading { return "Loading model" }
        if waiting { return "Live · Waiting for hold" }
        if starting { return "Starting…" }
        if working { return "Running model" }
        if live { return prefs.aim.collectData ? "Live · Saving frames" : "Live" }
        return detector == nil ? "No model" : "Ready"
    }
}

struct Shell: View {
    @Bindable var session: Session
    @State private var isTarget = false
    @State private var cursor = CGPoint(x: 260, y: 620)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 194).background(.black.opacity(0.23))
            Divider()
            VStack(spacing: 0) {
                header
                Divider()
                Group {
                    switch session.page {
                    case .monitor: MonitorView(session: session)
                    case .models, .profiles: LibraryView(session: session, isModel: session.page == .models)
                    default: TuningView(session: session)
                    }
                }
                .id(session.page)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 946, minHeight: 642)
        .background {
            ZStack {
                Color(red: 0.062, green: 0.061, blue: 0.081)
                LinearGradient(colors: [.clear, session.accent.opacity(0.12)], startPoint: .top, endPoint: .bottomTrailing)
                if session.prefs.glow && !reduceMotion {
                    Circle().fill(RadialGradient(colors: [session.accent.opacity(0.105), .clear],
                                                 center: .center, startRadius: 0, endRadius: 440))
                        .frame(width: 880, height: 880).position(cursor)
                }
            }.ignoresSafeArea()
        }
        .onContinuousHover { phase in
            if session.prefs.glow, !reduceMotion, case .active(let point) = phase { cursor = point }
        }
        .overlay(alignment: .bottom) {
            if !session.notice.isEmpty {
                Text(session.notice).font(.callout).padding(.vertical, 9).padding(.horizontal, 16)
                    .background(.thickMaterial, in: Capsule()).shadow(radius: 10).padding(.bottom, 16)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let first = urls.first else { session.notify("Drop one file at a time."); return false }
            session.handle(first)
            return true
        } isTargeted: { isTarget = $0 }
        .overlay { if isTarget { RoundedRectangle(cornerRadius: 18).stroke(session.highlight, lineWidth: 3) } }
        .alert("Aimmy", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
            Button("OK") { session.message = nil }
        } message: { Text(session.message ?? "") }
        .alert("Check the active model", isPresented: $session.reviewPair) {
            if session.suggestedFile != nil {
                Button("Load suggested model") { session.useSuggestion() }
            } else if session.suggestedEntry != nil {
                Button("Install & use suggested model") { session.useSuggestion() }
            } else {
                Button("Browse models") { session.useSuggestion() }
            }
            Button("Keep current model") { session.keepModel() }
            Button("Cancel", role: .cancel) { session.pendingConfig = nil }
        } message: {
            Text("This config suggests \(session.suggestion). Monitor is using \(session.prefs.model). Choose a model before starting live capture.")
        }
        .tint(session.accent)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.up").font(.system(size: 23, weight: .black))
                    .foregroundStyle(session.highlight).scaleEffect(x: 1.26, y: 0.88)
                Text("Aimmy").font(.system(size: 24, weight: .bold, design: .rounded)).tracking(-0.7)
            }.padding(.leading, 13).padding(.top, 39).padding(.bottom, 25)
            navigation("Workspace", [.monitor, .models, .profiles])
            navigation("Aim", [.targeting, .motion, .trigger, .overlay, .controls])
            navigation("System", [.performance, .settings])
            Spacer(minLength: 8)
            Divider()
            Button { session.page = .models } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(session.detector == nil ? "No model loaded" : session.prefs.model).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(session.info.map { "\($0.precision)  ·  \($0.width) px  ·  \($0.backend.title)" } ?? "ONNX Runtime")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).padding(.vertical, 18).padding(.horizontal, 10)
        }.padding(.horizontal, 13)
    }

    private func navigation(_ section: String, _ pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(section.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.3)
                .foregroundStyle(.secondary).padding(.leading, 12).padding(.bottom, 5)
            ForEach(pages) { item in
                let selected = session.page == item
                Button { session.page = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).font(.system(size: 14)).frame(width: 20)
                            .foregroundStyle(selected ? session.highlight : .secondary)
                        Text(item.rawValue).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(height: 33)
                    .background(selected ? session.accent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.bottom, 19)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(session.page.rawValue).font(.system(size: 23, weight: .semibold)).tracking(-0.45)
            Spacer()
            if session.live {
                Text(session.hotkeys ? "Stop with \(session.pauseLabel)" : "Stop in Aimmy · ⌘.").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 7) {
                if session.busy { ProgressView().controlSize(.small) }
                else {
                    Circle().fill(session.live ? Color.mint : session.detector == nil ? .orange : session.highlight)
                        .frame(width: 7, height: 7)
                }
                Text(session.status).foregroundStyle(.secondary)
            }
            Button {
                if session.live { session.stop() } else { session.start() }
            } label: {
                Label(session.live ? "Stop" : "Start live", systemImage: session.live ? "stop.fill" : "play.fill")
                    .frame(minWidth: 83)
            }
            .buttonStyle(.borderedProminent).tint(session.live ? Color.red : session.accent).controlSize(.large)
            .disabled(!session.live && (session.busy || session.detector == nil || session.fetching != nil))
        }.padding(.horizontal, 26).frame(height: 76)
    }
}

extension Backend {
    var title: String { self == .cpu ? "CPU" : "Core ML" }
}

struct Panel<Content: View>: View {
    var title: String
    var icon: String
    var content: Content
    var spacing: CGFloat
    init(_ title: String, _ icon: String, spacing: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
        self.spacing = spacing
    }
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Label(title, systemImage: icon).font(.system(size: 15, weight: .semibold))
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(18).background(Color.panel, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.edge))
    }
}

struct Adjust: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    init(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double = 1, _ unit: String = "") {
        self.name = name
        self._value = value
        self.range = range
        self.step = step
        self.unit = unit
    }
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(name)
                Spacer()
                Text(unit == " fps" && value == 0 ? "Uncapped" :
                        value.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0))) + unit)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) },
                                  set: { value = min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step)) }),
                   in: range) { Text(name) }.labelsHidden()
                .controlSize(.small)
        }
    }
}

struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}
