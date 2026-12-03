import Foundation

struct LibraryArchive {
    fileprivate struct Record: Codable {
        let game: Game
        let policy: BackupPolicy
    }
    private struct Index: Codable {
        let version: Int
        let records: [Record]
        let skipped: [String]
    }
    struct RestorePlan {
        fileprivate let records: [Record]
        let staging: URL
        let existingCount: Int
        let skipped: [String]
    }

    static func export(_ games: [Game], vault: SaveVault, destination: URL) throws -> [String] {
        let metadata = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: metadata) }
        var files = [metadata.path], names = ["library.json"], skipped: [String] = []
        var total: UInt64 = 0
        for game in games {
            let folder = vault.saves.appendingPathComponent(game.id.uuidString)
            do {
                let saves = try SafeFiles.children(folder, excluding: SaveVault.excluded)
                let size = saves.reduce(UInt64(0)) { $0 + UInt64($1.2) }
                guard saves.count + names.count <= 100_000, size <= (16 << 30) - total else {
                    skipped.append("\(game.displayName): saves exceed the archive size or file count limit.")
                    continue
                }
                total += size
                files += saves.map { $0.0.path }
                names += saves.map { "saves/\(game.id.uuidString)/" + $0.1 }
            } catch {
                skipped.append("\(game.displayName): \(error.localizedDescription)")
            }
        }
        let records = games.map { Record(game: $0, policy: vault.policy($0.id)) }
        let data = try JSONEncoder().encode(Index(version: 1, records: records, skipped: skipped))
        guard data.count <= 16 * 1024 * 1024 else { throw PackError.invalid("This library's metadata exceeds the archive limit.") }
        try PackageImport.checkSpace(destination, bytes: total + UInt64(data.count))
        try data.write(to: metadata, options: .atomic)
        do { try GPArchive.create(destination.path, files: files, names: names) }
        catch { try? FileManager.default.removeItem(at: destination); throw error }
        return skipped
    }

    static func prepareRestore(_ source: URL, existing: Set<UUID>, saves: URL) throws -> RestorePlan {
        let manager = FileManager.default
        let stage = saves.appendingPathComponent("library-restore-\(UUID().uuidString)")
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        do {
            let entries = try PackageImport.entries(source).filter { !$0.directory }
            guard entries.count <= 100_000, let indexFile = entries.first(where: { $0.name == "library.json" }) else {
                throw PackError.invalid("Choose a Hollow library backup ZIP.")
            }
            let indexURL = stage.appendingPathComponent("index.json")
            try PackageImport.extract(source, entry: indexFile, destination: indexURL, limit: 16 * 1024 * 1024)
            let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
            let ids = Set(index.records.map { $0.game.id })
            guard index.version == 1, ids.count == index.records.count, index.records.count <= 5_000 else {
                throw PackError.invalid("Unsupported library backup or duplicate game identities.")
            }
            let records = index.records.filter { !existing.contains($0.game.id) && !manager.fileExists(atPath: saves.appendingPathComponent($0.game.id.uuidString).path) }
            let restoring = Set(records.map { $0.game.id.uuidString })
            var total: UInt64 = 0
            var approved: [ArchiveEntry] = []
            var names = Set<String>()
            for entry in entries where entry.name != "library.json" {
                let parts = entry.name.split(separator: "/", maxSplits: 2)
                guard GameFiles.safe(entry.name), parts.count == 3, parts[0] == "saves",
                      let id = UUID(uuidString: String(parts[1])), ids.contains(id), parts[1] == id.uuidString,
                      names.insert(entry.name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                    throw PackError.invalid("The ZIP contains an unexpected or duplicate save path.")
                }
                guard restoring.contains(String(parts[1])) else { continue }
                guard entry.size <= (4 << 30), entry.size <= (16 << 30) - total else { throw PackError.invalid("The backup exceeds the restore size limit.") }
                total += entry.size
                approved.append(entry)
            }
            try PackageImport.checkSpace(stage, bytes: total)
            for entry in approved {
                let target = stage.appendingPathComponent(entry.name)
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try PackageImport.extract(source, entry: entry, destination: target, limit: 4 << 30)
            }
            return RestorePlan(records: records, staging: stage, existingCount: index.records.count - records.count, skipped: index.skipped)
        } catch {
            try? manager.removeItem(at: stage)
            throw error
        }
    }

    static func apply(_ plan: RestorePlan, to library: GameLibrary) throws -> Int {
        let manager = FileManager.default
        defer { try? manager.removeItem(at: plan.staging) }
        guard !library.readOnly else { throw PackError.invalid("Recover the library index before restoring another library.") }
        let known = Set(library.games.map(\.id))
        let missing = plan.records.filter { !known.contains($0.game.id) && !manager.fileExists(atPath: library.saveURL($0.game).path) }
        var restored: [Game] = [], moved: [(URL, URL)] = []
        do {
            for record in missing {
                var game = record.game
                game.offloaded = true
                game.mods = nil
                game.savedCheats = game.savedCheats?.map { pin in
                    var checked = pin
                    checked.monitored = false
                    return checked
                }
                let source = plan.staging.appendingPathComponent("saves/\(game.id.uuidString)")
                let target = library.saveURL(game)
                if manager.fileExists(atPath: source.path) {
                    try manager.moveItem(at: source, to: target)
                    moved.append((target, source))
                }
                restored.append(game)
            }
            if !restored.isEmpty { try library.persist(library.games + restored) }
        } catch {
            for (target, source) in moved.reversed() { try? manager.moveItem(at: target, to: source) }
            throw error
        }
        for record in missing { library.vault.setPolicy(record.game.id, record.policy) }
        return restored.count
    }

    static func summary(_ plan: RestorePlan) -> String {
        "\(plan.records.count) games can be restored · \(plan.existingCount) already present or have a save folder. Restored games retain their original IDs and need their original pack reinstalled."
    }
}
