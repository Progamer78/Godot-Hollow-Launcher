import Foundation

struct GameMod: Codable, Identifiable {
    let id: UUID
    let name: String
    var enabled: Bool
}

enum GameMods {
    static func modFolder(_ library: GameLibrary, game: Game, mod: UUID) -> URL {
        library.directory(game.id).appendingPathComponent("Mods/\(mod.uuidString)")
    }

    static func importMod(_ source: URL, into staging: URL, folder: Bool) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        if folder {
            try overlay(SafeFiles.children(source).filter { GameFiles.installable($0.1) }, onto: staging)
        } else {
            let entries = try PackageImport.entries(source).filter { GameFiles.installable($0.name) && !GameFiles.managed($0.name) }
            try GameFiles.extract(source, entries: entries, prefix: "", to: staging)
        }
        guard try !SafeFiles.children(staging).isEmpty else { throw PackError.invalid("No usable companion assets were found in this mod.") }
    }

    static func conflicts(for game: Game, library: GameLibrary) throws -> [String] {
        var ownerByPath: [String: String] = [:]
        var result: [String] = []
        for mod in game.mods ?? [] where mod.enabled {
            for entry in try SafeFiles.children(modFolder(library, game: game, mod: mod.id)) {
                let key = entry.1.precomposedStringWithCanonicalMapping.lowercased()
                if let earlier = ownerByPath[key], result.count < 12 { result.append("\(entry.1) · \(mod.name) overrides \(earlier)") }
                ownerByPath[key] = mod.name
            }
        }
        return result
    }

    static func launchFolder(for game: Game, library: GameLibrary, clean: Bool) throws -> URL {
        let base = library.gameFilesURL(game)
        let enabled = (game.mods ?? []).filter(\.enabled)
        guard !clean, !enabled.isEmpty else { return base }
        let manager = FileManager.default
        let root = library.directory(game.id).appendingPathComponent("ModdedLaunches")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let names = [game.installRevision?.uuidString ?? "original"] + enabled.map(\.id.uuidString)
        let profile = root.appendingPathComponent(names.map { String($0.prefix(16)) }.joined(separator: "-"))
        let destination = profile.appendingPathComponent("Files")
        if manager.fileExists(atPath: destination.path) { return destination }
        let stage = root.appendingPathComponent("staging-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: stage) }
        let layers = try [SafeFiles.children(base)] + enabled.map { mod -> [(URL, String, Int64)] in
            let folder = modFolder(library, game: game, mod: mod.id)
            guard manager.fileExists(atPath: folder.path) else { throw PackError.invalid("The mod ‘\(mod.name)’ is missing. Disable it or use Safe Launch.") }
            return try SafeFiles.children(folder)
        }
        let bytes = layers.flatMap { $0 }.reduce(UInt64(0)) { $0 + UInt64($1.2) }
        try PackageImport.checkSpace(stage, bytes: bytes)
        let files = stage.appendingPathComponent("Files")
        try manager.createDirectory(at: files, withIntermediateDirectories: true)
        for layer in layers { try overlay(layer, onto: files) }
        try manager.moveItem(at: stage, to: profile)
        return destination
    }

    private static func overlay(_ files: [(URL, String, Int64)], onto root: URL) throws {
        let manager = FileManager.default
        for (source, name, _) in files {
            let target = root.appendingPathComponent(name)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            var directory: ObjCBool = false
            if manager.fileExists(atPath: target.path, isDirectory: &directory) {
                guard !directory.boolValue else { throw PackError.invalid("A mod file conflicts with the folder ‘\(name)’.") }
                try manager.removeItem(at: target)
            }
            try manager.copyItem(at: source, to: target)
        }
    }
}
