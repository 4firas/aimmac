import SwiftUI
import AimKit

struct ModelResolutionView: View {
    @Bindable var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(session.suggestedModelMissing ? "Suggested model unavailable" : "Choose a model",
                  systemImage: "cube").font(.title2.bold())
            Text(session.suggestion).font(.headline).lineLimit(3).truncationMode(.middle)
            Hint(session.suggestedModelMissing
                 ? "This config names a model that isn’t installed or in the catalog. You can use the current model instead."
                 : "This config suggests a different model. You can switch to it or use the one already loaded.")
            if session.detector != nil {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Current model").font(.caption).foregroundStyle(.secondary)
                        Text(session.prefs.model).lineLimit(2).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Keep current model") { session.keepModel() }
                        .buttonStyle(.borderedProminent)
                }.padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
            }
            if let file = session.suggestedFile {
                option(file.lastPathComponent, action: "Use model") { session.useSuggestion() }
            } else if let item = session.suggestedEntry {
                option(item.name, action: "Install & use") { session.useSuggestion() }
            } else if !session.suggestedAlternatives.isEmpty {
                Text("Other models to try").font(.headline)
                ForEach(session.suggestedAlternatives.prefix(5)) { item in
                    let installed = session.models.contains { $0.lastPathComponent == item.name }
                    option(item.name, action: installed ? "Use model" : "Install & use") {
                        session.chooseAlternative(item)
                    }
                }
            }
            Divider()
            HStack {
                Hint("Your choice survives a restart while this pair stays active.")
                Spacer()
                Button("Cancel", role: .cancel) {
                    session.pendingConfig = nil
                    session.reviewPair = false
                }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 520)
        .tint(session.accent).preferredColorScheme(.dark)
    }

    private func option(_ name: String, action: String, run: @escaping () -> Void) -> some View {
        HStack {
            Text(name).lineLimit(2).truncationMode(.middle)
            Spacer()
            Button(action, action: run)
        }
    }
}
