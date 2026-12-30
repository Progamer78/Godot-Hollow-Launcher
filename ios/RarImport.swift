import Foundation

enum RarImport {
    private struct Entry {
        let name: String
        let size: UInt64
        var ext: String { (name as NSString).pathExtension.lowercased() }
    }

    static func prepare(_ source: URL, destination: URL, progress: ((String) -> Void)?,
                        selected: ((String) -> Void)?, transfer: ImportTransfer?) throws -> String {
        let report = transfer ?? { _, _ in true }
        progress?("Reading RAR archive…")
        var seen = Set<String>()
        let files: [Entry] = try GPRar.entries(at: source.path, progress: report).compactMap { row in
            guard let name = row["name"] as? String, let size = row["size"] as? NSNumber, GameFiles.safe(name) else {
                throw PackError.invalid("Unsafe RAR file path.")
            }
            guard seen.insert(name.lowercased()).inserted else {
                throw PackError.invalid("Duplicate RAR file path: \(name)")
            }
            guard !name.split(separator: "/").contains("__MACOSX") else { return nil }
            return Entry(name: name, size: size.uint64Value)
        }
        let packs = files.filter { $0.ext == "pck" }
        let executables = files.filter { $0.ext == "exe" && !($0.name as NSString).lastPathComponent.lowercased().contains("console") }
        guard packs.count == 1 || (packs.isEmpty && executables.count == 1) else {
            throw PackError.invalid("Choose a RAR containing one main PCK or one Windows EXE with an embedded PCK. If it contains multiple games, extract the game folder first.")
        }
        let main = packs.first ?? executables[0]
        let embedded = main.ext == "exe"
        guard main.size <= (embedded ? 4 << 30 : 16 << 30) else {
            throw PackError.invalid("The main game file in this RAR is too large to import.")
        }
        let folder = (main.name as NSString).deletingLastPathComponent
        let prefix = folder.isEmpty ? "" : folder + "/"
        let root = GameFiles.staging(for: destination)
        let mainTarget = embedded ? destination.appendingPathExtension("exe") : destination
        let fs = FileManager.default
        defer { if embedded { try? fs.removeItem(at: mainTarget) } }
        var companions: [(entry: Entry, name: String, target: URL)] = []
        var companionBytes: UInt64 = 0
        for entry in files where entry.name.hasPrefix(prefix) && entry.name != main.name {
            let name = String(entry.name.dropFirst(prefix.count))
            guard GameFiles.installable(name) || GameFiles.managed(name) || GameFiles.isSteamCompanion(name, size: entry.size) else { continue }
            guard entry.size <= 4 << 30, companionBytes <= (16 << 30) - entry.size else {
                throw PackError.invalid("Game Files in this RAR are too large to import.")
            }
            companionBytes += entry.size
            companions.append((entry, name, root.appendingPathComponent(name)))
        }
        // Embedded EXEs need temporary space for the original and the extracted pack.
        try PackageImport.checkSpace(destination, bytes: main.size * (embedded ? 2 : 1) + companionBytes)
        for companion in companions {
            if !report(0, 0) { throw CancellationError() }
            try fs.createDirectory(at: companion.target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        progress?("Extracting game and companion files…")
        try GPRar.extract(source.path, names: [main.name] + companions.map { $0.entry.name },
                          destinations: [mainTarget.path] + companions.map { $0.target.path },
                          sizes: [NSNumber(value: main.size)] + companions.map { NSNumber(value: $0.entry.size) },
                          progress: report)
        for companion in companions {
            try GameFiles.removeInvalidSteamCompanion(at: companion.target, name: companion.name, size: companion.entry.size)
        }
        selected?(main.name)
        if embedded {
            progress?("Copying the embedded game pack…")
            _ = try PackageImport.embedded(mainTarget, destination: destination, transfer: transfer)
        }
        return "Game and companion files extracted from RAR."
    }
}
