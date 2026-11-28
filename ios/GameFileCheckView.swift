import SwiftUI

struct GameFileCheckView: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var checks: [GameFileCheck] = []
    @State private var checking = false
    var body: some View {
        List {
            Section {
                Text("Checks the installed pack and save paths without starting the engine or copying saves. Passing these checks is not a promise of gameplay compatibility.").font(.subheadline)
                Button(checking ? "Checking…" : "Run File Check", action: run).disabled(checking)
                if checking { ProgressView() }
            }
            ForEach(checks) { check in
                Section {
                    Label(check.title, systemImage: check.status == "pass" ? "checkmark.circle" : (check.status == "blocked" ? "xmark.octagon" : "info.circle"))
                        .foregroundColor(check.status == "blocked" ? .red : (check.status == "warning" ? .orange : .primary))
                    Text(check.detail).font(.subheadline).textSelection(.enabled)
                }
            }
            Section(header: Text("Resolve problems")) {
                NavigationLink("Saved Files & Backup Preferences", destination: SaveManager(game: game))
                NavigationLink("Companion Files & Extra Assets", destination: GameFilesManager(game: game))
                Text("After a failed launch, Safe Launch on the game page tests conservative graphics/input settings. It cannot replace missing assets or native game plugins.").font(.caption)
            }
        }.navigationTitle("Check Game Files").onAppear { if checks.isEmpty { run() } }
    }
    private func run() {
        guard !checking else { return }; checking = true
        let current = library.games.first { $0.id == game.id } ?? game
        DispatchQueue.global(qos: .userInitiated).async {
            let result = library.checkFiles(current)
            DispatchQueue.main.async { checks = result; checking = false }
        }
    }
}
