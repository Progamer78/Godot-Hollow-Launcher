import SwiftUI
import UniformTypeIdentifiers

struct LibraryBackupView: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var busy = false
    @State private var importing = false
    @State private var sharing = false
    @State private var archive: URL?
    @State private var restore: LibraryArchive.RestorePlan?
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                Button("Export Library Backup", action: export).disabled(library.games.isEmpty)
                Button("Open Library Backup…") { importing = true }
            } footer: {
                Text("Includes each game's library settings, pins, notes and available saves. Keep the ZIP private. Game packs, mods, encryption keys and existing backup copies stay on this device.")
            }
            if let plan = restore {
                Section(header: Text("Review Restore")) {
                    Text(LibraryArchive.summary(plan))
                    if !plan.skipped.isEmpty { Text(plan.skipped.joined(separator: "\n")).font(.caption).foregroundColor(.orange) }
                    Button("Restore Missing Games") {
                        do { status = "\(try LibraryArchive.apply(plan, to: library)) games restored. Reinstall their packs from the library."; restore = nil }
                        catch { status = error.localizedDescription; restore = nil }
                    }
                    Button("Cancel Restore", role: .cancel) { discardRestore() }
                }
            }
            if busy { ProgressView("Working with the library…") }
            if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
        }.navigationTitle("Library Backup")
            .disabled(busy || library.importing || library.readOnly)
            .onDisappear(perform: discardRestore)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
                do { prepare(try result.get()) }
                catch { if !ImportCancellation.contains(error) { status = error.localizedDescription } }
            }
            .sheet(isPresented: $sharing, onDismiss: {
                if let archive = archive { try? FileManager.default.removeItem(at: archive) }
                archive = nil
            }) { if let archive = archive { ShareFiles(items: [archive]) } }
    }

    private func discardRestore() {
        if let plan = restore { try? FileManager.default.removeItem(at: plan.staging) }
        restore = nil
    }

    private func export() {
        let games = library.games
        let vault = library.vault
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Hollow-Library-\(UUID().uuidString).zip")
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try LibraryArchive.export(games, vault: vault, destination: file) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let skipped):
                    status = skipped.isEmpty ? "Library backup prepared." : "Backup prepared. Some saves were skipped:\n" + skipped.joined(separator: "\n")
                    archive = file; sharing = true
                case .failure(let error): status = error.localizedDescription
                }
            }
        }
    }

    private func prepare(_ source: URL) {
        discardRestore()
        let existing = Set(library.games.map(\.id)), saves = library.saves
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            var result: Result<LibraryArchive.RestorePlan, Error>?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
                result = Result { try LibraryArchive.prepareRestore(readable, existing: existing, saves: saves) }
            }
            let outcome = result ?? .failure(coordinationError ?? NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError))
            DispatchQueue.main.async {
                busy = false
                switch outcome {
                case .success(let plan): restore = plan; status = ""
                case .failure(let error): status = error.localizedDescription
                }
            }
        }
    }
}

struct LibraryStorageView: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var rows: [Usage] = []
    @State private var measuring = false

    private struct Usage: Identifiable {
        let game: Game
        let pack: Int64
        let companions: Int64
        let mods: Int64
        let modCopies: Int64
        let saves: Int64
        let cache: Int64
        let backups: Int64
        let incomplete: Bool
        var id: UUID { game.id }
        var total: Int64 { pack + companions + mods + modCopies + saves + cache + backups }
    }

    var body: some View {
        List {
            Section(header: Text("Library size")) {
                if measuring { ProgressView("Measuring game folders…") }
                Text(size(rows.reduce(0) { $0 + $1.total })).font(.title2.bold())
                Button("Refresh Sizes", action: measure).disabled(measuring)
                Text("Games are ranked by space used. Offload an installed pack from its Storage page to keep progress and settings.")
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(rows) { row in
                NavigationLink(destination: HollowDestination { StorageManager(game: row.game) }) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.game.displayName).font(.headline)
                        Text("\(size(row.total)) total · \(size(row.pack)) pack")
                        Text("\(size(row.companions)) companion · \(size(row.saves)) saves · \(size(row.backups)) backups · \(size(row.cache)) shader cache")
                            .font(.caption).foregroundColor(.secondary)
                        if row.mods > 0 || row.modCopies > 0 {
                            Text("\(size(row.mods)) mods · \(size(row.modCopies)) modded copies").font(.caption).foregroundColor(.secondary)
                        }
                        if row.incomplete { Text("Some items could not be measured.").font(.caption).foregroundColor(.orange) }
                    }
                }
            }
        }.navigationTitle("Library Storage").onAppear(perform: measure)
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    private func measure() {
        guard !measuring else { return }
        measuring = true
        let games = library.games, vault = library.vault
        DispatchQueue.global(qos: .utility).async {
            let results = games.map { game -> Usage in
                var incomplete = false
                func count(_ folder: URL) -> Int64 {
                    do {
                        let entries = try SafeFiles.catalog(folder)
                        incomplete = incomplete || entries.contains(where: \.link)
                        return entries.reduce(0) { $0 + $1.bytes }
                    } catch { incomplete = true; return 0 }
                }
                let packURL = library.packURL(game)
                let pack = ((try? FileManager.default.attributesOfItem(atPath: packURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
                let companions = count(library.gameFilesURL(game))
                let directory = library.directory(game.id)
                let mods = count(directory.appendingPathComponent("Mods"))
                let modCopies = count(directory.appendingPathComponent("ModdedLaunches"))
                let saveFolder = library.saveURL(game)
                let saveEntries = try? vault.browse(game.id)
                if saveEntries == nil || saveEntries?.contains(where: \.link) == true { incomplete = true }
                let saves = (saveEntries ?? []).reduce(Int64(0)) { $0 + $1.bytes }
                let cache = count(saveFolder.appendingPathComponent("shader_cache"))
                let backups = try? vault.snapshots(game.id)
                if backups == nil { incomplete = true }
                return Usage(game: game, pack: pack, companions: companions, mods: mods, modCopies: modCopies, saves: saves, cache: cache,
                    backups: (backups ?? []).reduce(0) { $0 + $1.bytes }, incomplete: incomplete)
            }
            DispatchQueue.main.async { rows = results.sorted { $0.total > $1.total }; measuring = false }
        }
    }
}
