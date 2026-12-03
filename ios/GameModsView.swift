import SwiftUI
import UniformTypeIdentifiers

struct GameModsView: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var picking = false
    @State private var folder = false
    @State private var busy = false
    @State private var status = ""
    @State private var conflicts: [String] = []
    @State private var clearCopies = false
    private var current: Game { library.games.first(where: { $0.id == game.id }) ?? game }

    var body: some View {
        List {
            Section(header: Text("Companion mods")) {
                Button("Add Mod ZIP") { folder = false; picking = true }
                Button("Add Mod Folder") { folder = true; picking = true }
                Text("Use the same relative paths as the companion files, such as data or maps. Later enabled mods override earlier ones. Safe Launch uses the original companion files.")
                    .font(.caption)
            }.disabled((current.mods?.count ?? 0) >= 8)
            Section(header: Text("Load order")) {
                ForEach(current.mods ?? []) { mod in
                    Toggle(mod.name, isOn: Binding(get: { mod.enabled }, set: { enabled in
                        var updated = current
                        if let index = updated.mods?.firstIndex(where: { $0.id == mod.id }) {
                            updated.mods?[index].enabled = enabled
                            library.update(updated)
                            checkConflicts()
                        }
                    }))
                }.onMove { sources, destination in
                    var updated = current
                    updated.mods?.move(fromOffsets: sources, toOffset: destination)
                    library.update(updated)
                    checkConflicts()
                }
                if let mods = current.mods, !mods.isEmpty {
                    Menu("Remove a Mod") {
                        ForEach(mods) { mod in
                            Button(mod.name, role: .destructive) { remove(mod) }
                        }
                    }
                }
                ForEach(conflicts, id: \.self) { Text($0).font(.caption).foregroundColor(.orange) }
            }
            Section(header: Text("Modded game copies")) {
                Text("Hollow keeps a separate companion folder for each enabled lineup. These folders use additional space. A game that writes beside its EXE may leave data in a modded copy.")
                    .font(.caption)
                Button("Clear Modded Copies…", role: .destructive) { clearCopies = true }
            }
            if busy { ProgressView("Reading mod files…") }
            if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
        }.navigationTitle("Mods & Map Packs").toolbar { EditButton() }
            .disabled(busy || library.importing || library.readOnly)
            .onAppear(perform: checkConflicts)
            .confirmationDialog("Clear the generated modded folders?", isPresented: $clearCopies, titleVisibility: .visible) {
                Button("Clear Modded Copies", role: .destructive) {
                    let path = library.directory(game.id).appendingPathComponent("ModdedLaunches")
                    do {
                        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
                        status = "Modded copies cleared."
                    } catch { status = error.localizedDescription }
                }
            } message: { Text("Original companion files, imported mod packages and files in Saves & Backups are kept. Any changes written beside the game in a modded copy will be removed.") }
            .fileImporter(isPresented: $picking, allowedContentTypes: folder ? [.folder] : [.zip]) { result in
                do { add(try result.get(), isFolder: folder) }
                catch { if !ImportCancellation.contains(error) { status = error.localizedDescription } }
            }
    }

    private func checkConflicts() {
        let game = current
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try GameMods.conflicts(for: game, library: library) }
            DispatchQueue.main.async {
                guard (current.mods ?? []).map({ ($0.id.uuidString + String($0.enabled)) }) ==
                      (game.mods ?? []).map({ ($0.id.uuidString + String($0.enabled)) }) else { return }
                switch result {
                case .success(let messages): conflicts = messages
                case .failure(let error): conflicts = []; status = error.localizedDescription
                }
            }
        }
    }

    private func add(_ source: URL, isFolder: Bool) {
        let game = current
        let id = UUID(), manager = FileManager.default
        let destination = GameMods.modFolder(library, game: game, mod: id)
        let staging = library.root.appendingPathComponent("mod-import-\(id.uuidString)")
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?, readError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
                do { try GameMods.importMod(readable, into: staging, folder: isFolder) }
                catch { readError = error }
            }
            let failure: Error? = readError ?? coordinationError
            DispatchQueue.main.async {
                defer { busy = false; try? manager.removeItem(at: staging) }
                do {
                    if let failure = failure { throw failure }
                    guard var updated = library.games.first(where: { $0.id == game.id }), (updated.mods?.count ?? 0) < 8 else {
                        throw PackError.invalid("This game entry is unavailable or already has eight mods.")
                    }
                    try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.moveItem(at: staging, to: destination)
                    var mods = updated.mods ?? []
                    let name = isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                    mods.append(GameMod(id: id, name: String(name.prefix(100)), enabled: false))
                    updated.mods = mods
                    do { try library.persist(library.games.map { $0.id == updated.id ? updated : $0 }) }
                    catch { try? manager.removeItem(at: destination); throw error }
                    status = "Mod added. Enable it when ready."
                } catch { status = error.localizedDescription }
            }
        }
    }

    private func remove(_ mod: GameMod) {
        var updated = current
        updated.mods?.removeAll { $0.id == mod.id }
        do {
            try library.persist(library.games.map { $0.id == updated.id ? updated : $0 })
            try FileManager.default.removeItem(at: GameMods.modFolder(library, game: game, mod: mod.id))
            checkConflicts()
        } catch { status = error.localizedDescription }
    }
}
