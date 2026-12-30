import SwiftUI
import AimPlatform

@main struct AimmyApp: App {
    @State private var session = Session()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Aimmy", id: "main") {
            Shell(session: session)
                .task { session.launch() }
                .onDisappear { session.stop() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    session.refreshAccess()
                    session.reloadFiles()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    session.stop()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                    session.stop()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1036, height: 702)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Model…") { session.open(.models) }.keyboardShortcut("o").disabled(session.busy || session.fetching != nil)
                Button("Import Config…") { session.open(.profiles) }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(session.busy || session.fetching != nil)
                Button("Save Config…") { session.saveConfig() }.keyboardShortcut("s")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { show(.settings) }.keyboardShortcut(",")
            }
            CommandMenu("Session") {
                Button("Stop") { session.stop() }.keyboardShortcut(".")
                Button("Next Model") { session.nextModel() }.keyboardShortcut("]")
                Button("Test Image…") { session.open(.monitor) }.keyboardShortcut("i").disabled(session.live || session.busy)
            }
        }
        MenuBarExtra("Aimmy", systemImage: session.live ? "scope" : "viewfinder") {
            Text(session.detector == nil ? "No model loaded" : session.prefs.model)
            Text(session.status)
            Button("Show Aimmy") { show(.monitor) }
            if session.live { Button("Stop capture") { session.stop() } }
            Button("Quit Aimmy") { session.stop(); NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }

    private func show(_ page: Page) {
        session.page = page
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
