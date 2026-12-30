import SwiftUI
import AimKit

struct LibraryView: View {
    @Bindable var session: Session
    let isModel: Bool
    @State private var online = false
    @State private var search = ""
    @State private var pending: URL?

    init(session: Session, isModel: Bool, browser: Bool = false) {
        self.session = session
        self.isModel = isModel
        _online = State(initialValue: browser)
    }

    private var local: [URL] { isModel ? session.models : session.configs }
    private var entries: [Catalog.Entry] { session.catalog?.tree.filter { $0.isModel == isModel } ?? [] }
    private var current: String { isModel ? session.prefs.model : session.prefs.config }
    private func matches(_ name: String) -> Bool { search.isEmpty || name.localizedCaseInsensitiveContains(search) }
    private var files: [URL] { local.filter { matches($0.lastPathComponent) } }
    private var remote: [Catalog.Entry] { entries.filter { matches($0.name) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Picker("Source", selection: $online) {
                    Text("Installed (\(local.count))").tag(false)
                    Text("Catalog (\(entries.count))").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if session.fetching != nil { ProgressView().controlSize(.small) }
                if online {
                    Button { session.syncCatalog() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(session.fetching != nil || session.live || session.busy)
                } else {
                    Button {
                        NSWorkspace.shared.open(isModel ? session.library.models : session.library.configs)
                    } label: { Label("Folder", systemImage: "folder") }
                    Button { session.open(isModel ? .models : .profiles) } label: { Label("Import…", systemImage: "plus") }
                        .disabled(session.busy || session.fetching != nil)
                    if !isModel {
                        Button("Save config…") { session.saveConfig() }.buttonStyle(.borderedProminent)
                    }
                }
            }.controlSize(.large)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(isModel ? "Search models" : "Search configs", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(11).background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 9))
            if !isModel, !session.suggestion.isEmpty {
                HStack {
                    Hint(session.suggestedModelMissing ? "Unavailable · \(session.suggestion)" : "Suggested model · \(session.suggestion)")
                    Spacer()
                    if session.modelMismatch {
                        Button("Check model") { session.reviewPair = true }.disabled(session.busy || session.live || session.fetching != nil)
                    } else if session.approvedPair != nil && session.detector != nil {
                        Label("Using \(session.prefs.model)", systemImage: "checkmark.circle").lineLimit(1).foregroundStyle(session.highlight)
                    } else if let file = session.suggestedFile, session.detector != nil, file == session.modelURL {
                        Label("Matched", systemImage: "checkmark.circle").foregroundStyle(session.highlight)
                    }
                }
            }
            if online ? remote.isEmpty : files.isEmpty {
                ContentUnavailableView {
                    Label(search.isEmpty ? "No installed configs" : "No matches", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(search.isEmpty ? "Save your current sliders or install a community config." : "Try a different name.")
                } actions: {
                    if search.isEmpty { Button("Browse catalog") { online = true } }
                    else { Button("Clear search") { search = "" } }
                }.frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if online {
                            ForEach(remote) { item in
                                row(item.name, note: catalogNote(item), selected: false) {
                                    if let file = local.first(where: { $0.lastPathComponent == item.name }) {
                                        if isModel && item.name == current && session.detector != nil {
                                            Label("Loaded", systemImage: "checkmark.circle.fill").foregroundStyle(session.highlight)
                                        } else {
                                            Button(isModel ? "Load" : "Apply") { session.activate(file) }
                                                .disabled(session.busy || session.fetching != nil)
                                        }
                                    } else {
                                        Button { session.download(item) } label: {
                                            Label(session.fetching == item.path ? "Installing…" :
                                                  (isModel ? "Install & use" : "Install & apply"), systemImage: "arrow.down.circle")
                                        }.disabled(session.busy || session.live || session.fetching != nil)
                                    }
                                }
                            }
                        } else {
                            ForEach(files, id: \.self) { file in
                                row(file.lastPathComponent, note: file == session.library.bundled ? "Included with Aimmy" :
                                        (isModel ? "Local model" : "Aimmy config"), selected: current == file.lastPathComponent) {
                                    if current == file.lastPathComponent && (session.detector != nil || !isModel) {
                                        Label(isModel ? "Loaded" : "Last applied", systemImage: "checkmark.circle.fill")
                                            .foregroundStyle(session.highlight)
                                    }
                                    if current != file.lastPathComponent || !isModel || session.detector == nil {
                                        Button(isModel ? "Load" : "Apply") { session.activate(file) }.disabled(session.busy || session.fetching != nil)
                                    }
                                    if file != session.library.bundled {
                                        Menu {
                                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                            Button("Move to Trash…", role: .destructive) { pending = file }
                                                .disabled(session.busy || file == session.modelURL)
                                        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                                    }
                                }
                            }
                        }
                    }
                }.background(Color.panel, in: RoundedRectangle(cornerRadius: 14)).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Hint(online && session.live ? "Stop live capture before installing a new file." : online ? "Babyhamsta/Aimmy · \(String(session.catalog?.sha.prefix(8) ?? "")) · Files are checked against the selected Git revision." :
                    isModel ? "Drop an ONNX file here to copy it to the library. Only load models you trust." :
                    "Configs share your tuning values. Input and recording switches stay under your control.")
        }.padding(24)
        .alert("Move \(pending?.lastPathComponent ?? "file") to Trash?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { file in
                Button("Move to Trash", role: .destructive) { session.trash(file) }
                Button("Cancel", role: .cancel) {}
            }
    }
    private func catalogNote(_ item: Catalog.Entry) -> String {
        guard !item.isModel, let model = session.suggestedName(forConfig: item.name) else { return "Aimmy community" }
        return session.suggestedModelMissing(forConfig: item.name)
            ? "Unavailable · \(model) · You can use your current model"
            : "Suggests \(model)"
    }

    private func row<Buttons: View>(_ name: String, note: String, selected: Bool, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: isModel ? "cube" : "doc.text").font(.title2)
                    .foregroundStyle(selected ? session.highlight : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                    Text(note).font(.caption).foregroundStyle(note.hasPrefix("Unavailable") ? Color.orange : .secondary).lineLimit(2)
                }
                Spacer()
                buttons()
            }.padding(.horizontal, 16).frame(minHeight: 64).padding(.vertical, 2)
            Divider()
        }
    }
}
