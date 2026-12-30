import Foundation
import CryptoKit

typealias ImportTransfer = (_ completed: UInt64, _ total: UInt64) -> Bool

struct ArchiveEntry {
    let name: String
    let size: UInt64
    let directory: Bool
    let position: UInt64
    let index: UInt64
}

struct PreparedGame {
    let pack: PackInfo
    let note: String?
    let key: Data?
}

enum PackageImport {
    static let extensions = ["pck", "zip", "rar", "apk", "exe"]
    static func entries(_ url: URL) throws -> [ArchiveEntry] {
        try GPArchive.entries(at: url.path).map { value in
            guard let name = value["name"] as? String, let size = value["size"] as? NSNumber else { throw PackError.invalid("Malformed archive entry.") }
            guard let position = value["position"] as? NSNumber, let index = value["index"] as? NSNumber else { throw PackError.invalid("Missing archive position.") }
            return ArchiveEntry(name: name, size: size.uint64Value, directory: (value["directory"] as? NSNumber)?.boolValue ?? false, position: position.uint64Value, index: index.uint64Value)
        }
    }
    @discardableResult
    static func prepare(_ source: URL, destination: URL, engineHint: UInt32? = nil, progress: ((String) -> Void)? = nil, selected: ((String) -> Void)? = nil, transfer: ImportTransfer? = nil, preferLowStorage: Bool = false) throws -> String? {
        if try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            let files = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            let packs = files.filter { $0.pathExtension.lowercased() == "pck" }
            let executables = files.filter { $0.pathExtension.lowercased() == "exe" && !$0.lastPathComponent.lowercased().contains("console") }
            guard packs.count == 1 || (packs.isEmpty && executables.count == 1) else { throw PackError.invalid("Select the game folder that directly contains one main PCK or one embedded-PCK EXE, together with its data_ and asset folders.") }
            let main = packs.first ?? executables[0]
            let values = try main.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw PackError.invalid("The game's main file must be a regular file.") }
            let packNote = try prepare(main, destination: destination, engineHint: engineHint, progress: progress, selected: selected, transfer: transfer, preferLowStorage: preferLowStorage)
            progress?("Copying companion folders…")
            try GameFiles.copyCompanions(from: source, to: GameFiles.staging(for: destination), excluding: [main.lastPathComponent], transfer: transfer)
            return "Game folder imported with companion assets." + (packNote.map { " " + $0 } ?? "")
        }
        switch source.pathExtension.lowercased() {
        case "pck":
            selected?(source.lastPathComponent)
            let bytes = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            try checkSpace(destination, bytes: UInt64(max(0, bytes)))
            progress?("Copying game…")
            try copyFile(source, to: destination, bytes: UInt64(max(0, bytes)), transfer: transfer)
            return nil
        case "exe":
            progress?("Copying the embedded game pack…")
            let rebased = try embedded(source, destination: destination, transfer: transfer)
            selected?(source.lastPathComponent)
            return embeddedNote(rebased)
        case "apk", "zip":
            progress?("Reading archive…")
            let files = try entries(source)
            let packs = files.filter { !$0.directory && ($0.name as NSString).pathExtension.lowercased() == "pck" && !$0.name.hasSuffix(".sparsepck") }
            if packs.count == 1 {
                selected?(packs[0].name)
                try checkSpace(destination, bytes: packs[0].size)
                progress?("Extracting game…")
                try extract(source, entry: packs[0], destination: destination, limit: 16 << 30, transfer: transfer)
                if source.pathExtension.lowercased() == "zip" {
                    progress?("Copying companion folders…")
                    let folder = (packs[0].name as NSString).deletingLastPathComponent
                    try GameFiles.extract(source, entries: files, prefix: folder.isEmpty ? "" : folder + "/", to: GameFiles.staging(for: destination), excluding: [packs[0].name], transfer: transfer)
                }
                return "Original PCK extracted from \(source.pathExtension.uppercased()). ZIP companion assets are preserved; native libraries are not executed."
            }
            if packs.isEmpty && source.pathExtension.lowercased() == "zip" {
                let executables = files.filter { !$0.directory && $0.name.lowercased().hasSuffix(".exe") && !$0.name.lowercased().contains("console") }
                let temp = destination.appendingPathExtension("exe")
                let stub = stubURL(for: destination)
                defer { try? FileManager.default.removeItem(at: temp) }
                for candidate in executables.prefix(8) {
                    if transfer?(0, 0) == false { throw CancellationError() }
                    if candidate.size >= 256 * 1024 * 1024, candidate.size <= 4 << 30,
                       preferLowStorage || (try? checkSpace(destination, bytes: candidate.size * 2)) == nil {
                        var extracted = false
                        do {
                            extracted = try streamPlainEmbeddedPack(source, entry: candidate, destination: destination, progress: progress, transfer: transfer)
                        } catch {
                            try? FileManager.default.removeItem(at: destination)
                            if transfer?(0, 0) == false { throw CancellationError() }
                            if (try? checkSpace(destination, bytes: candidate.size)) == nil { throw error }
                        }
                        if extracted {
                            let folder = (candidate.name as NSString).deletingLastPathComponent
                            progress?("Copying companion folders…")
                            try GameFiles.extract(source, entries: files, prefix: folder.isEmpty ? "" : folder + "/", to: GameFiles.staging(for: destination), transfer: transfer)
                            selected?(candidate.name)
                            return "Embedded PCK streamed from ZIP using reduced disk space. Companion assets imported."
                        }
                    }
                    do {
                        try checkSpace(destination, bytes: candidate.size)
                        progress?("Extracting the Windows release…")
                        try extract(source, entry: candidate, destination: temp, limit: 4 << 30, transfer: transfer)
                        progress?("Copying the embedded game pack…")
                        let rebased = try embedded(temp, destination: destination, stub: stub, transfer: transfer)
                        try FileManager.default.removeItem(at: temp)
                        let folder = (candidate.name as NSString).deletingLastPathComponent
                        progress?("Copying companion folders…")
                        try GameFiles.extract(source, entries: files, prefix: folder.isEmpty ? "" : folder + "/", to: GameFiles.staging(for: destination), transfer: transfer)
                        selected?(candidate.name)
                        return embeddedNote(rebased) + " Companion assets imported."
                    } catch { try? FileManager.default.removeItem(at: destination); try? FileManager.default.removeItem(at: temp); try? FileManager.default.removeItem(at: stub); try? FileManager.default.removeItem(at: GameFiles.staging(for: destination)) }
                }
                if transfer?(0, 0) == false { throw CancellationError() }
                throw PackError.invalid("No standalone PCK or supported embedded-PCK EXE found in this ZIP.")
            }
            if packs.count > 1 { throw PackError.invalid("This archive contains several PCKs: \(packs.prefix(6).map(\.name).joined(separator: ", ")). Extract and import the desired complete PCK.") }
            // Godot 4.7 APKs carry an index beside the actual loose assets.
            // Wrap those assets, not the index; inspection still validates the project and scripts.
            let assets = files.filter { !$0.directory && $0.name.hasPrefix("assets/") && $0.name != "assets/_cl_" && !$0.name.hasSuffix(".sparsepck") }
            guard assets.contains(where: { ["assets/project.binary", "assets/project.godot"].contains($0.name) }) else {
                throw PackError.invalid("No complete Godot game found. Split APKs, asset-delivery downloads and non-Godot APKs are unsupported. Choose a standalone PCK or full Godot APK.")
            }
            if let index = files.first(where: { $0.name == "assets/assets.sparsepck" }) {
                try validateSparseIndex(source, index: index, assets: assets, temporary: destination.appendingPathExtension("index"))
            }
            try checkSpace(destination, bytes: assets.reduce(UInt64(0)) { $0 + $1.size } + (assets.map(\.size).max() ?? 0))
            progress?("Preparing Android assets…")
            try wrapAssets(source, assets: assets, destination: destination, engineHint: engineHint, transfer: transfer)
            selected?("Android assets in " + source.lastPathComponent)
            let libraries = files.filter { $0.name.hasPrefix("lib/") && $0.name.hasSuffix(".so") && !$0.name.contains("libgodot") }.prefix(8).map(\.name)
            return "Original APK asset bytes wrapped in a standalone PCK. Header records the inferred engine family; exact original engine version is unknown. Android plugins and platform-specific textures may prevent execution." + (libraries.isEmpty ? "" : " Ignored Android libraries: \(libraries.joined(separator: ", ")).")
        case "rar": return try RarImport.prepare(source, destination: destination, progress: progress, selected: selected, transfer: transfer)
        case "7z": throw PackError.invalid("Extract this archive first, then select the folder containing the game's PCK or EXE, or ZIP that folder.")
        default: throw PackError.invalid("Choose a PCK, ZIP, RAR, Godot APK, or executable containing an embedded PCK.")
        }
    }
    static func stubURL(for pack: URL) -> URL { pack.appendingPathExtension("stub") }
    // Called while the archive's coordinated/security-scoped read is active.
    // Native EXEs are inspected only for original export keys, never executed.
    static func inspectPrepared(_ pack: URL, source: URL, note: String?, existingKey: Data? = nil, allowDotnet: Bool = DotnetRuntime.bundled, progress: ((String) -> Void)? = nil) throws -> PreparedGame {
        let stub = stubURL(for: pack)
        defer { try? FileManager.default.removeItem(at: stub) }
        progress?("Checking game compatibility…")
        let directory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        if let key = existingKey, let info = try? ExecutableImport.inspect(pack, key: key, externalFiles: GameFiles.staging(for: pack), allowDotnet: allowDotnet) {
            return PreparedGame(pack: info, note: note, key: info.needsKey ? key : nil)
        }
        do { return PreparedGame(pack: try PCKInspector.inspect(pack, allowDotnet: allowDotnet, externalAssembly: GameFiles.externalAssembly(in: GameFiles.staging(for: pack))), note: note, key: nil) }
        catch let error as PackError {
            guard error.recoveryMajor != nil, directory || source.pathExtension.lowercased() == "zip" || FileManager.default.fileExists(atPath: stub.path) else { throw error }
        }
        if FileManager.default.fileExists(atPath: stub.path) {
            progress?("Checking original runtime…")
            let recovered = try ExecutableImport.recover(executable: stub, pack: pack, externalFiles: GameFiles.staging(for: pack), allowDotnet: allowDotnet)
            if recovered.1 != nil {
                return PreparedGame(pack: recovered.0, note: (note.map { $0 + " " } ?? "") + "Original EXE found in ZIP; encrypted directory/scripts validated. Game files are unchanged.", key: recovered.1)
            }
        }
        let files: [ArchiveEntry]
        if directory {
            files = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]).compactMap { url in
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return ArchiveEntry(name: url.lastPathComponent, size: UInt64(max(0, values.fileSize ?? 0)), directory: false, position: 0, index: 0)
            }
        } else { files = try entries(source) }
        let packName = files.first { !$0.directory && ($0.name as NSString).pathExtension.lowercased() == "pck" }?.name ?? ""
        let folder = (packName as NSString).deletingLastPathComponent.lowercased()
        let stem = (packName as NSString).deletingPathExtension.lowercased()
        func rank(_ file: ArchiveEntry) -> Int {
            if (file.name as NSString).deletingPathExtension.lowercased() == stem { return 0 }
            if (file.name as NSString).deletingLastPathComponent.lowercased() == folder { return 1 }
            return 2
        }
        let candidates = files.filter { !$0.directory && ($0.name as NSString).pathExtension.lowercased() == "exe" && $0.size >= 64 && (directory || $0.size <= 128 * 1024 * 1024) }
            .sorted { rank($0) == rank($1) ? $0.name < $1.name : rank($0) < rank($1) }
        guard !candidates.isEmpty else { throw PackError.invalid("This game contains encrypted Godot data but no supported original Windows x64 EXE (up to 128 MB). Import the complete folder or ZIP containing the EXE, PCK and data_ folder from the same download.") }
        let temporary = pack.deletingLastPathComponent().appendingPathComponent("original-\(UUID().uuidString).exe")
        defer { try? FileManager.default.removeItem(at: temporary) }
        for (index, candidate) in candidates.prefix(8).enumerated() {
            progress?("Checking original runtime \(index + 1) of \(min(8, candidates.count))…")
            let executable = directory ? source.appendingPathComponent(candidate.name) : temporary
            if !directory {
                try checkSpace(temporary, bytes: candidate.size)
                try extract(source, entry: candidate, destination: temporary, limit: 128 * 1024 * 1024)
            }
            do {
                let recovered = try ExecutableImport.recover(executable: executable, pack: pack, externalFiles: GameFiles.staging(for: pack), allowDotnet: allowDotnet)
                if recovered.1 != nil {
                    return PreparedGame(pack: recovered.0, note: (note.map { $0 + " " } ?? "") + "Original EXE found in \(directory ? "folder" : "ZIP"); encrypted directory/scripts validated. Game files are unchanged.", key: recovered.1)
                }
            } catch let error as PackError {
                if case .unsupportedRuntime = error { throw error }
            } catch { /* Try the next bounded companion. */ }
            if !directory { try FileManager.default.removeItem(at: temporary) }
        }
        throw PackError.invalid("No matching script key was found in these game files. Use the original EXE and PCK from the same download. Only recognized Godot 3/4 Windows x64 runtimes are supported; at most eight EXEs are checked.")
    }
    static func checkSpace(_ destination: URL, bytes: UInt64) throws {
        let values = try FileManager.default.attributesOfFileSystem(forPath: destination.deletingLastPathComponent().path)
        if let free = values[.systemFreeSize] as? NSNumber, bytes > free.uint64Value || free.uint64Value - bytes < 32 * 1024 * 1024 {
            throw PackError.invalid("Not enough free storage to import this game. Free up space and try again; the original download is unchanged.")
        }
    }
    static func extract(_ archive: URL, entry: ArchiveEntry, destination: URL, limit: UInt64, transfer: ImportTransfer? = nil) throws {
        if let transfer {
            try GPArchive.extract(archive.path, entry: entry.name, destination: destination.path, limit: limit,
                                  position: entry.position, index: entry.index, progress: transfer)
        } else {
            try GPArchive.extract(archive.path, entry: entry.name, destination: destination.path, limit: limit, position: entry.position, index: entry.index)
        }
    }
    private static func streamPlainEmbeddedPack(_ archive: URL, entry: ArchiveEntry, destination: URL,
                                                progress: ((String) -> Void)?, transfer: ((UInt64, UInt64) -> Bool)?) throws -> Bool {
        let footer = destination.appendingPathExtension("footer")
        defer { try? FileManager.default.removeItem(at: footer) }
        let endpoint = entry.size - 12
        let report = transfer ?? { _, _ in true }
        func readRange(_ begin: UInt64, _ end: UInt64, to url: URL) throws {
            try GPArchive.extractRange(archive.path, entry: entry.name, destination: url.path, limit: 4 << 30,
                                       position: entry.position, index: entry.index, begin: begin, end: end, progress: report)
        }
        progress?("Checking the embedded pack location…")
        try readRange(endpoint, entry.size, to: footer)
        let data = try Data(contentsOf: footer)
        guard data.count == 12, data.suffix(4) == Data("GDPC".utf8) else { return false }
        let size = data.prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
        guard size >= 104, size <= endpoint else { return false }
        try checkSpace(destination, bytes: size)
        progress?("Streaming the embedded game pack…")
        try readRange(endpoint - size, endpoint, to: destination)
        let input = try FileHandle(forReadingFrom: destination)
        defer { try? input.close() }
        let header = try input.read(upToCount: 24) ?? Data()
        // Older layouts may require Windows-relative offset handling.
        // The streaming path only accepts ordinary standalone Godot 4 packs.
        guard header.count == 24, header.prefix(4) == Data("GDPC".utf8),
              [Data([3, 0, 0, 0]), Data([4, 0, 0, 0])].contains(Data(header[4..<8])),
              header[20] & 1 == 0,
              let pack = try? PCKInspector.inspect(destination, allowDotnet: true, externalAssembly: true),
              !pack.needsKey else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }
    private static func validateSparseIndex(_ source: URL, index: ArchiveEntry, assets: [ArchiveEntry], temporary: URL) throws {
        defer { try? FileManager.default.removeItem(at: temporary) }
        try extract(source, entry: index, destination: temporary, limit: 64 * 1024 * 1024)
        let data = try Data(contentsOf: temporary)
        var cursor = 0
        func number(_ bytes: Int) throws -> UInt64 {
            guard cursor <= data.count, bytes <= data.count - cursor else { throw PackError.invalid("Truncated APK asset index.") }
            defer { cursor += bytes }
            return data[cursor..<cursor + bytes].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
        }
        guard try number(4) == 0x43504447 else { throw PackError.invalid("Invalid APK asset index.") }
        let format = try number(4)
        guard [3, 4].contains(format), data.count >= 104 else { throw PackError.invalid("Unsupported APK asset index format.") }
        cursor = 20
        let flags = try number(4)
        guard flags & 4 != 0, flags & ~UInt64(6) == 0 else { throw PackError.invalid("This APK has an encrypted or unsupported asset index. Use its complete desktop ZIP instead.") }
        _ = try number(8)
        let directory = try number(8)
        guard directory >= 104, directory <= UInt64(data.count) else { throw PackError.invalid("Invalid APK index directory offset.") }
        cursor = Int(directory)
        let count = try number(4)
        guard count > 0, count <= 100000 else { throw PackError.invalid("Oversized APK asset index.") }
        let available = Dictionary(uniqueKeysWithValues: assets.map { (String($0.name.dropFirst(7)), $0.size) })
        for _ in 0..<count {
            let length = try number(4)
            guard length > 0, length <= 16384, length <= UInt64(data.count - cursor) else { throw PackError.invalid("Invalid APK index path.") }
            let bytes = data[cursor..<cursor + Int(length)].prefix { $0 != 0 }; cursor += Int(length)
            guard let raw = String(data: bytes, encoding: .utf8) else { throw PackError.invalid("Invalid APK index path encoding.") }
            let path = raw.hasPrefix("res://") ? String(raw.dropFirst(6)) : raw
            _ = try number(8); let size = try number(8)
            _ = try number(8); _ = try number(8)
            guard try number(4) == 0, available[path] == size else { throw PackError.invalid("This APK is missing a complete, unencrypted asset: \(path). Use the full download rather than a split APK.") }
        }
    }
    static func copyFile(_ source: URL, to destination: URL, bytes: UInt64, transfer: ImportTransfer?) throws {
        // Keep the filesystem's cheap copy for small files and local imports.
        if transfer == nil || bytes < 16 << 20 ||
            (source.deletingLastPathComponent().path.hasPrefix(NSHomeDirectory() + "/") && destination.path.hasPrefix(NSHomeDirectory() + "/")) {
            guard transfer?(0, bytes) != false else { throw CancellationError() }
            try FileManager.default.copyItem(at: source, to: destination)
            guard transfer?(bytes, bytes) != false else { throw CancellationError() }
            return
        }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw PackError.invalid("Could not create the staged copy.")
        }
        let sourceFile = try FileHandle(forReadingFrom: source)
        defer { try? sourceFile.close() }
        let targetFile = try FileHandle(forWritingTo: destination)
        defer { try? targetFile.close() }
        try copy(sourceFile, to: targetFile, bytes: bytes, transfer: transfer)
    }
    static func copy(_ input: FileHandle, to output: FileHandle, bytes: UInt64, transfer: ImportTransfer? = nil) throws {
        var remaining = bytes
        while remaining > 0 {
            guard transfer?(bytes - remaining, bytes) != false else { throw CancellationError() }
            let data = try input.read(upToCount: Int(min(remaining, 1024 * 1024))) ?? Data()
            guard !data.isEmpty else { throw PackError.invalid("Truncated game data.") }
            try output.write(contentsOf: data); remaining -= UInt64(data.count)
        }
        guard transfer?(bytes, bytes) != false else { throw CancellationError() }
    }
    private static func embeddedNote(_ rebased: Bool) -> String {
        rebased ? "Extracted the embedded PCK and corrected its older Godot file offsets. The original EXE was kept unchanged." :
                  "Original embedded PCK extracted from the EXE."
    }

    static func embedded(_ source: URL, destination: URL, stub: URL? = nil, transfer: ImportTransfer? = nil) throws -> Bool {
        let input = try FileHandle(forReadingFrom: source); defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length >= 16 else { throw PackError.invalid("No embedded PCK footer found.") }
        try input.seek(toOffset: length - 12)
        let footer = try input.read(upToCount: 12) ?? Data()
        guard footer.count == 12, footer.suffix(4) == Data("GDPC".utf8) else { throw PackError.invalid("This EXE keeps its game data separately. Select the original EXE and its PCK together in Import Game. Windows code is never executed.") }
        let size = footer.prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
        guard size >= 84, size <= length - 12 else { throw PackError.invalid("Invalid embedded PCK size.") }
        let start = length - 12 - size
        try input.seek(toOffset: start)
        let header = try input.read(upToCount: 32) ?? Data()
        guard header.count == 32, header.prefix(4) == Data("GDPC".utf8) else { throw PackError.invalid("Embedded PCK header not found.") }
        let stubBytes = stub != nil ? min(start, 128 * 1024 * 1024) : 0
        try checkSpace(destination, bytes: size + stubBytes)
        try input.seek(toOffset: start)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination); defer { try? output.close() }
        try copy(input, to: output, bytes: size, transfer: transfer)
        if let stub = stub, stubBytes >= 64 {
            try input.seek(toOffset: 0)
            FileManager.default.createFile(atPath: stub.path, contents: nil)
            let stubOut = try FileHandle(forWritingTo: stub); defer { try? stubOut.close() }
            try copy(input, to: stubOut, bytes: stubBytes)
        }
        func field(_ offset: Int, _ count: Int) -> UInt64 {
            header[offset..<(offset + count)].enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * $1.offset) }
        }
        // Godot 4.0/4.1 wrote an EXE-relative asset base. Accept a correction
        // only when the original fails and the proposed base passes validation.
        let base = field(24, 8)
        guard start > 0, field(4, 4) == 2, field(8, 4) == 4, field(12, 4) <= 1,
              field(20, 4) == 0, base >= start, base - start >= 100,
              (try? PCKInspector.inspect(destination, allowDotnet: true, externalAssembly: true)) == nil,
              (try? PCKInspector.inspect(destination, allowDotnet: true, externalAssembly: true, legacyEmbeddedBase: base - start)) != nil else { return false }
        try output.seek(toOffset: 24)
        try output.write(contentsOf: integer(base - start))
        return true
    }
    private static func integer<T: FixedWidthInteger>(_ number: T) -> Data {
        var value = number.littleEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
    private static func wrapAssets(_ source: URL, assets: [ArchiveEntry], destination: URL, engineHint: UInt32?, transfer: ImportTransfer?) throws {
        let temp = destination.deletingLastPathComponent().appendingPathComponent("asset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        var major = engineHint
        if major == nil, assets.contains(where: { $0.name.hasPrefix("assets/.godot/") }) { major = 4 }
        if major == nil, let script = assets.first(where: { $0.name.hasSuffix(".gdc") && $0.size >= 12 && $0.size <= 16 * 1024 * 1024 }) {
            try extract(source, entry: script, destination: temp, limit: 16 * 1024 * 1024)
            let file = try FileHandle(forReadingFrom: temp); let prefix = try file.read(upToCount: 8) ?? Data(); try file.close()
            if prefix.count == 8 && prefix.prefix(4) == Data("GDSC".utf8) {
                let version = prefix.suffix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
                major = version >= 100 ? 4 : 3
            }
        }
        if major == nil, let project = assets.first(where: { $0.name == "assets/project.godot" && $0.size <= 1024 * 1024 }) {
            try extract(source, entry: project, destination: temp, limit: 1024 * 1024)
            let text = try String(contentsOf: temp, encoding: .utf8)
            if text.contains("config_version=5") { major = 4 }
            else if text.contains("config_version=4") { major = 3 }
        }
        guard let engine = major, [3, 4].contains(engine) else { throw PackError.invalid("Could not identify this APK's Godot engine family. Choose Godot 3 or 4 under APK engine hint in the library, then import again.") }
        let format: UInt32 = engine == 3 ? 1 : 2
        let header = engine == 3 ? 84 : 96
        let directorySize = assets.reduce(4) { $0 + 4 + 6 + $1.name.dropFirst(7).utf8.count + (engine == 3 ? 32 : 36) }
        guard directorySize <= 64 * 1024 * 1024 else { throw PackError.invalid("APK asset directory is too large.") }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination); defer { try? output.close() }
        var prefix = Data("GDPC".utf8) + integer(format) + integer(engine) + integer(UInt32(0)) + integer(UInt32(0))
        prefix += Data(repeating: 0, count: header - prefix.count)
        try output.write(contentsOf: prefix + integer(UInt32(assets.count)))
        var payloadOffset = UInt64(header + directorySize)
        var checksums: [UInt64] = []
        for asset in assets {
            // Godot 3 hashes the complete res:// path; Godot 4 normalizes it.
            let name = Data(("res://" + asset.name.dropFirst(7)).utf8)
            try output.write(contentsOf: integer(UInt32(name.count)) + name + integer(payloadOffset) + integer(asset.size))
            checksums.append(try output.offset())
            try output.write(contentsOf: Data(repeating: 0, count: 16 + (engine == 3 ? 0 : 4)))
            payloadOffset += asset.size
        }
        let total = assets.reduce(UInt64(0)) { $0 + $1.size } * 2
        var processed: UInt64 = 0
        for (index, asset) in assets.enumerated() {
            let prior = processed
            let stage: ImportTransfer? = transfer.map { report in
                { current, _ in report(prior + current, total) }
            }
            try extract(source, entry: asset, destination: temp, limit: 16 << 30, transfer: stage)
            processed += asset.size
            let input = try FileHandle(forReadingFrom: temp); defer { try? input.close() }
            var digest = Insecure.MD5()
            while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
                guard transfer?(processed, total) != false else { throw CancellationError() }
                digest.update(data: bytes); try output.write(contentsOf: bytes)
                processed += UInt64(bytes.count)
            }
            let end = try output.offset(); try output.seek(toOffset: checksums[index])
            try output.write(contentsOf: Data(digest.finalize())); try output.seek(toOffset: end)
            try input.close(); try FileManager.default.removeItem(at: temp)
        }
        guard transfer?(total, total) != false else { throw CancellationError() }
    }
}
