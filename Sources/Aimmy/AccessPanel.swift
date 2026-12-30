import AppKit
import SwiftUI
import AimPlatform

struct AppLocation: Equatable {
    let url: URL
    let otherCopies: [URL]
    let version: String

    static func current() -> Self {
        let url = Bundle.main.bundleURL.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let backups = ((try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Aimmy Backup.") }
        let others = ([home, system] + backups).map { $0.appendingPathComponent("Aimmy.app", isDirectory: true) }
            .filter { $0.standardizedFileURL.path != url.path && FileManager.default.fileExists(atPath: $0.path) }
        return Self(url: url, otherCopies: others,
                    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
    }

    var temporary: Bool {
        url.pathComponents.contains("AppTranslocation") || url.pathComponents.contains("Downloads") ||
            url.pathComponents.contains { $0.hasPrefix("Aimmy Backup.") }
    }
    var displayPath: String { (url.path as NSString).abbreviatingWithTildeInPath }
}

extension Session {
    func requestAccess(_ permission: Access) {
        guard !checkingDisplay, !live else { return }
        if !requestedAccess.contains(permission) && !permission.allowed {
            requestedAccess.insert(permission)
            permission.request()
        }
        refreshAccess()
        if !allowed.contains(permission) { openPrivacy(permission) }
    }

    func openPrivacy(_ permission: Access) {
        guard !live, !checkingDisplay else { return }
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission.privacyPane)"
        if let pane = URL(string: url), NSWorkspace.shared.open(pane) { return }
        message = "In System Settings, open Privacy & Security and choose \(permission.rawValue)."
    }

    /// An explicit one-frame test uses the same display and capture path as live mode.
    /// It does not pass any pixels into the model, overlay, input monitor or file writer.
    static func canProbe(selected: UInt32, active: UInt32, grants: Set<Access>) -> Bool {
        selected != 0 && selected == active && grants.contains(.screen)
    }

    func testScreen() {
        guard !live, !busy else { return }
        let chosen = prefs.displayID
        refreshAccess()
        guard Self.canProbe(selected: chosen, active: prefs.displayID, grants: allowed), let display = displays.first(where: { $0.id == prefs.displayID }) else {
            screenTestResult = "Allow Screen Recording and choose a connected display first."
            return
        }
        checkingDisplay = true
        screenTestResult = nil
        let size = prefs.aim.imageSize
        let probe = ScreenCapture()
        let gate = FrameGate()
        screenProbe = probe
        Task { [weak self, weak probe] in
            guard let self, let probe, self.screenProbe === probe else { return }
            do {
                try await probe.start(displayID: display.id, size: size, fps: 2, followCursor: false, gate: gate, onFrame: { [weak self, weak probe] _ in
                    gate.setIdle(true)
                    Task { @MainActor in
                        guard let probe else { return }
                        self?.finishProbe(probe, result: "Received a \(size) × \(size) frame from \(display.name). Nothing was saved.", success: true)
                    }
                }, onError: { [weak self, weak probe] error in
                    guard let probe else { return }
                    self?.finishProbe(probe, result: error.localizedDescription)
                })
            } catch {
                self.finishProbe(probe, result: error.localizedDescription)
            }
        }
        probeTimeout = Task { @MainActor [weak self, weak probe] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard let probe else { return }
            self?.finishProbe(probe, result: "No frame arrived. Confirm Screen Recording for this copy and reopen Aimmy.")
        }
    }

    func finishProbe(_ probe: ScreenCapture, result: String?, success: Bool = false) {
        guard screenProbe === probe else { return }
        screenProbe = nil
        probeTimeout?.cancel()
        probeTimeout = nil
        if success && accessProblem?.hasPrefix("Couldn’t start or continue capture.") == true { accessProblem = nil }
        screenTestResult = result
        Task {
            await probe.stop()
            checkingDisplay = false
        }
    }

    func cancelProbe() {
        if let probe = screenProbe { finishProbe(probe, result: nil) }
    }
}

struct AccessPanel: View {
    @Bindable var session: Session
    @State private var location: AppLocation
    @State private var expanded: Bool

    init(session: Session, location: AppLocation = .current(), expanded: Bool = false) {
        self.session = session
        _location = State(initialValue: location)
        _expanded = State(initialValue: expanded || session.accessProblem != nil || !location.otherCopies.isEmpty)
    }

    var body: some View {
        Panel("macOS permissions", "lock.shield", spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Running Aimmy \(location.version)").fontWeight(.medium)
                    Text(location.displayPath).font(.callout).textSelection(.enabled)
                        .lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show this copy") {
                    NSWorkspace.shared.activateFileViewerSelecting([location.url])
                }.disabled(session.live || session.checkingDisplay)
            }
            if location.temporary {
                Label("Quit Aimmy and move the new app to Applications before granting access.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if !location.otherCopies.isEmpty {
                Text("Other copies found. Grant access to the copy above.").foregroundStyle(.orange)
            }
            if let problem = session.accessProblem {
                Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ForEach(Access.allCases, id: \.self) { permission in
                accessRow(permission)
            }
            Divider()
            DisclosureGroup("Updated Aimmy or still blocked?", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Click Show this copy. Keep its Finder window open.")
                    Text("2. Open the affected privacy pane. If an old Aimmy entry is already enabled, remove just that entry with the minus button if available. Use + to select the running copy, then enable it.")
                    Text("3. Quit Aimmy with Command-Q, reopen the same copy and check again. Turn Aim assist back on if you use it.")
                    ForEach(location.otherCopies, id: \.self) { other in
                        Text("Other copy · \((other.path as NSString).abbreviatingWithTildeInPath)")
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }.font(.callout).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Hint("Test screen reads one frame from the selected display and discards it. No pointer actions or model processing.")
            HStack {
                Button("Check again") {
                    session.refreshAccess()
                    location = .current()
                    if !session.missing.isEmpty { expanded = true }
                }
                Button(session.checkingDisplay ? "Testing…" : "Test screen") { session.testScreen() }
                    .disabled(!session.allowed.contains(.screen) || session.live || session.busy)
                Spacer()
                Button("Back to Monitor") { session.page = .monitor }.disabled(session.checkingDisplay)
            }
            if let result = session.screenTestResult { Hint(result) }
        }
        .onDisappear { session.cancelProbe() }
        .task(id: session.requestedAccess) {
            guard !session.requestedAccess.isEmpty else { return }
            for _ in 0..<20 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !session.live else { return }
                session.updateAccess(Set(Access.allCases.filter(\.allowed)))
                if session.requestedAccess.isSubset(of: session.allowed) { return }
            }
        }
    }

    private func accessRow(_ permission: Access) -> some View {
        let granted = session.allowed.contains(permission)
        let needed = session.neededAccess.contains(permission)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(permission.rawValue).fontWeight(.medium)
                    if !granted { Text(needed ? "Needed" : "Optional").font(.caption).foregroundStyle(.secondary) }
                }
                Hint(permission.detail)
            }
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.mint)
            } else if !session.requestedAccess.contains(permission) {
                Button("Request access") { session.requestAccess(permission) }
                    .accessibilityLabel("Request \(permission.rawValue)").disabled(session.live || session.checkingDisplay)
            }
            Button("Open settings") { session.openPrivacy(permission) }
                .accessibilityLabel("Open \(permission.rawValue) in System Settings").disabled(session.live || session.checkingDisplay)
        }
    }
}
