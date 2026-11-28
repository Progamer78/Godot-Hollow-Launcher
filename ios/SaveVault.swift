import Foundation
import CoreFoundation

enum JSONSaveStep: Equatable { case key(String), index(Int) }
struct JSONSaveField: Identifiable {
    let path: [JSONSaveStep]
    let label: String
    let kind: String
    let value: String
    var id: String { path.map { step in switch step { case .key(let key): return "k\(key.utf8.count):\(key)"; case .index(let index): return "i\(index)" } }.joined(separator: "/") }
}
enum JSONSaveDocument {
    private static func scalar(_ value: Any) -> (String, String) {
        if let string = value as? String { return ("text", string) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return ("boolean", number.boolValue ? "true" : "false") }
            return ("number", number.stringValue)
        }
        return ("null", "null")
    }
    static func fields(_ text: String) throws -> [JSONSaveField] {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        var result: [JSONSaveField] = []
        func visit(_ value: Any, _ path: [JSONSaveStep], _ label: String) throws {
            guard path.count <= 64, result.count < 150000 else { throw PackError.invalid("This JSON is too deeply nested for the field editor. Use the text editor instead.") }
            if let dictionary = value as? [String: Any] {
                for key in dictionary.keys.sorted() { try visit(dictionary[key]!, path + [.key(key)], label + "." + key) }
            } else if let array = value as? [Any] {
                for (index, child) in array.enumerated() { try visit(child, path + [.index(index)], label + "[\(index)]") }
            } else { let (kind, display) = scalar(value); result.append(JSONSaveField(path: path, label: label, kind: kind, value: display)) }
        }
        try visit(object, [], "$root"); return result
    }
    static func updating(_ text: String, field: JSONSaveField, value: String) throws -> String {
        var object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        let replacement: Any
        switch field.kind {
        case "text": replacement = value
        case "boolean":
            guard value == "true" || value == "false" else { throw PackError.invalid("Choose true or false.") }
            replacement = value == "true"
        case "number":
            let parsed = try JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)
            guard let number = parsed as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { throw PackError.invalid("Enter a JSON number.") }
            replacement = number
        default: throw PackError.invalid("Null fields are read-only in the field editor.")
        }
        func update(_ source: Any, _ index: Int) throws -> Any {
            if index == field.path.count {
                // Refuse stale field edits rather than replacing newer text.
                let current = scalar(source)
                guard current.0 == field.kind, current.1 == field.value else { throw PackError.invalid("This field changed. Reopen it before editing.") }
                return replacement
            }
            switch field.path[index] {
            case .key(let key):
                guard var dictionary = source as? [String: Any], let child = dictionary[key] else { throw PackError.invalid("This JSON path no longer exists.") }
                dictionary[key] = try update(child, index + 1); return dictionary
            case .index(let position):
                guard var array = source as? [Any], array.indices.contains(position) else { throw PackError.invalid("This JSON array changed.") }
                array[position] = try update(array[position], index + 1); return array
            }
        }
        object = try update(object, 0)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
        guard data.count <= 256 * 1024 else { throw PackError.invalid("Formatted JSON exceeds the 256 KB save editor limit. Use a smaller file.") }
        return String(decoding: data, as: UTF8.self)
    }
}

enum SaveTextFormat {
    static func json(_ text: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }
}

struct SaveSnapshot: Codable, Identifiable {
    let id: UUID
    let created: Date
    let label: String
    let bytes: Int64
}

struct BackupPolicy: Codable {
    var beforeLaunch = true
    var beforeTools = true
    var beforeReplacement = true
    var count = 5
    var budgetMB = 1024
    mutating func constrain() { count = min(20, max(1, count)); budgetMB = min(8192, max(64, budgetMB)) }
}

struct SaveFileEntry: Identifiable {
    let name: String
    let bytes: Int64
    let link: Bool
    var id: String { name }
    var editable: Bool { !link && bytes <= 256 * 1024 && ["json", "cfg", "ini", "txt", "csv"].contains((name as NSString).pathExtension.lowercased()) }
    var detail: String { link ? "Symbolic link · not followed" : (editable ? "Text candidate · tap to open" : "Read-only game save · included in backups") }
}

enum SafeFiles {
    private static func entryComponents(_ url: URL, root: [String]) -> [String] {
        // Keep the leaf lexical until its link flag is checked. On Apple
        // platforms standardizing a dangling link can rewrite ancestor aliases
        // differently from the existing root (/var versus /private/var).
        let parts = url.pathComponents
        if parts.starts(with: root) { return parts }
        return url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents + [url.lastPathComponent]
    }
    static func catalog(_ source: URL, excluding: Set<String> = []) throws -> [SaveFileEntry] {
        guard FileManager.default.fileExists(atPath: source.path) else { return [] }
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw PackError.invalid("The save folder itself is a symbolic link. It was not followed.") }
        let base = source.standardizedFileURL.resolvingSymlinksInPath(), components = base.pathComponents
        var error: Error?, entries: [SaveFileEntry] = [], visited = 0
        guard let iterator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: { _, failure in error = failure; return false }) else { throw PackError.invalid("Could not read this folder.") }
        for case let file as URL in iterator {
            visited += 1
            guard visited <= 100000 else { throw PackError.invalid("Too many files to browse. Open the game's save folder in Files.") }
            let parts = entryComponents(file, root: components)
            guard parts.count > components.count, parts.starts(with: components) else { throw PackError.invalid("Could not establish a safe relative path for ‘\(file.lastPathComponent)’.") }
            let name = parts.dropFirst(components.count).joined(separator: "/")
            if let first = name.split(separator: "/").first, excluding.contains(String(first)) { iterator.skipDescendants(); continue }
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { iterator.skipDescendants(); entries.append(SaveFileEntry(name: name, bytes: 0, link: true)); continue }
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard file.resolvingSymlinksInPath().pathComponents.starts(with: components) else { throw PackError.invalid("Save path ‘\(name)’ resolves outside the save folder.") }
            if values.isRegularFile == true { entries.append(SaveFileEntry(name: name, bytes: Int64(values.fileSize ?? 0), link: false)) }
        }
        if let error = error { throw error }
        return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func children(_ root: URL, excluding: Set<String> = [], directory: ((String) throws -> Void)? = nil) throws -> [(URL, String, Int64)] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let baseComponents = base.pathComponents
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw PackError.invalid("Symbolic links are not allowed in save folders.") }
        var result: [(URL, String, Int64)] = []; var total: Int64 = 0; var enumerationError: Error?
        var visited = 0
        // Foundation may expand an ancestor alias such as /var -> /private/var
        // in enumerated URLs. Use the same canonical root for enumeration,
        // containment and relative names so exclusions and restored paths agree.
        guard let iterator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: { _, error in enumerationError = error; return false }) else { throw PackError.invalid("Cannot read the save folder; no backup was created.") }
        for case let url as URL in iterator {
            visited += 1
            guard visited <= 100000 else { throw PackError.invalid("Save folder has too many files or directories to back up.") }
            let lexical = entryComponents(url, root: baseComponents)
            guard lexical.count > baseComponents.count, lexical.starts(with: baseComponents) else { throw PackError.invalid("Could not establish a safe relative path for ‘\(url.lastPathComponent)’.") }
            let localName = lexical.dropFirst(baseComponents.count).joined(separator: "/")
            // Excluded diagnostic/cache links must never be followed, but do
            // not need to prevent backing up the game's actual progress.
            if let first = localName.split(separator: "/").first, excluding.contains(String(first)) { iterator.skipDescendants(); continue }
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw PackError.invalid("Cannot back up ‘\(localName)’ because it is a symbolic link. It was left unchanged. Move the link out of the save folder, or skip this optional backup when launching.") }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
            let canonical = url.resolvingSymlinksInPath().pathComponents
            guard canonical.count > baseComponents.count, canonical.starts(with: baseComponents) else { throw PackError.invalid("Cannot back up ‘\(localName)’ because its resolved path is outside this game's save folder. The file was left unchanged.") }
            let relative = canonical.dropFirst(baseComponents.count).joined(separator: "/")
            if values.isDirectory == true { try directory?(relative) }
            if values.isRegularFile == true {
                let size = Int64(values.fileSize ?? 0)
                guard result.count < 100000, size <= 4 << 30, total <= (8 << 30) - size else { throw PackError.invalid("Save folder exceeds the 8 GB backup limit.") }
                total += size; result.append((url, relative, size))
            }
        }
        if let error = enumerationError { throw error }
        return result
    }
    static func copyTree(_ source: URL, to destination: URL, excluding: Set<String> = []) throws -> Int64 {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var size: Int64 = 0
        for (file, name, bytes) in try children(source, excluding: excluding, directory: { name in try FileManager.default.createDirectory(at: destination.appendingPathComponent(name), withIntermediateDirectories: true) }) {
            let target = destination.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: target); size += bytes
        }
        return size
    }
}

final class SaveVault {
    let root: URL
    let saves: URL
    init(root: URL, saves: URL) { self.root = root; self.saves = saves }
    private func gameRoot(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString) }
    private func saveRoot(_ id: UUID) -> URL { saves.appendingPathComponent(id.uuidString) }
    static let excluded: Set<String> = ["player.log", "startup.log", "startup.previous.log", "logs", "shader_cache"]
    func browse(_ id: UUID) throws -> [SaveFileEntry] { try SafeFiles.catalog(saveRoot(id), excluding: Self.excluded) }
    func policy(_ id: UUID) -> BackupPolicy {
        guard let data = UserDefaults.standard.data(forKey: "hollowBackupPolicy.\(id.uuidString)"),
              var result = try? JSONDecoder().decode(BackupPolicy.self, from: data) else { return BackupPolicy() }
        result.constrain(); return result
    }
    func setPolicy(_ id: UUID, _ policy: BackupPolicy) {
        var value = policy; value.constrain()
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: "hollowBackupPolicy.\(id.uuidString)")
    }
    @discardableResult
    func automaticBackup(_ id: UUID, event: String) throws -> SaveSnapshot? {
        let settings = policy(id)
        if (event == "launch" && !settings.beforeLaunch) || (event == "tools" && !settings.beforeTools) || (event == "replacement" && !settings.beforeReplacement) { return nil }
        if try SafeFiles.children(saveRoot(id), excluding: Self.excluded).isEmpty { return nil }
        return try backup(id, label: "Automatic: before \(event)")
    }
    func pruneAutomatic(_ id: UUID) throws {
        let settings = policy(id)
        var total: Int64 = 0
        for (index, snapshot) in try snapshots(id).filter({ $0.label.hasPrefix("Automatic:") }).enumerated() {
            total += snapshot.bytes
            if index >= settings.count || total > Int64(settings.budgetMB) * 1024 * 1024 { try remove(id, snapshot: snapshot) }
        }
    }
    func snapshots(_ id: UUID) throws -> [SaveSnapshot] {
        guard FileManager.default.fileExists(atPath: gameRoot(id).path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: gameRoot(id), includingPropertiesForKeys: nil).compactMap { folder -> SaveSnapshot? in
            guard UUID(uuidString: folder.lastPathComponent) != nil else { return nil }
            return try JSONDecoder().decode(SaveSnapshot.self, from: Data(contentsOf: folder.appendingPathComponent("snapshot.json")))
        }.sorted { $0.created > $1.created }
    }
    @discardableResult
    func backup(_ id: UUID, label: String) throws -> SaveSnapshot {
        let sourceBytes = try SafeFiles.children(saveRoot(id), excluding: Self.excluded).reduce(Int64(0)) { $0 + $1.2 }
        if label.hasPrefix("Automatic:"), sourceBytes > Int64(policy(id).budgetMB) * 1024 * 1024 {
            throw PackError.invalid("These saves exceed this game's automatic-backup budget. Increase it in Saves & Backups or turn off the optional backup for this action. No existing saves or backups were deleted.")
        }
        if let free = try? root.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < sourceBytes + 32 * 1024 * 1024 {
            throw PackError.invalid("Not enough free space to back up these saves safely. Free space or change this game's backup settings before trying again.")
        }
        let identity = UUID(); let folder = gameRoot(id).appendingPathComponent(identity.uuidString)
        let staging = gameRoot(id).appendingPathComponent("staging-\(identity.uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let bytes = try SafeFiles.copyTree(saveRoot(id), to: staging.appendingPathComponent("files"), excluding: Self.excluded)
        let snapshot = SaveSnapshot(id: identity, created: Date(), label: String(label.prefix(100)), bytes: bytes)
        try JSONEncoder().encode(snapshot).write(to: staging.appendingPathComponent("snapshot.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: folder)
        if label.hasPrefix("Automatic:") {
            try pruneAutomatic(id)
        }
        return snapshot
    }
    func restore(_ id: UUID, snapshot: SaveSnapshot) throws {
        let source = gameRoot(id).appendingPathComponent(snapshot.id.uuidString).appendingPathComponent("files")
        guard FileManager.default.fileExists(atPath: source.path) else { throw PackError.invalid("Backup files are missing.") }
        try replace(id, from: source, backupLabel: "Automatic: before restore")
    }
    private func replace(_ id: UUID, from source: URL, backupLabel: String) throws {
        let target = saveRoot(id)
        let staging = saves.appendingPathComponent("restore-\(UUID().uuidString)")
        let rollback = saves.appendingPathComponent("rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        _ = try SafeFiles.copyTree(source, to: staging)
        // Stage the chosen snapshot before creating/pruning automatic backups;
        // the selected snapshot itself may be the oldest retained backup.
        _ = try backup(id, label: backupLabel)
        let existed = FileManager.default.fileExists(atPath: target.path)
        if existed { try FileManager.default.moveItem(at: target, to: rollback) }
        do { try FileManager.default.moveItem(at: staging, to: target) }
        catch {
            if existed { try? FileManager.default.moveItem(at: rollback, to: target) }
            throw error
        }
        if existed { try? FileManager.default.removeItem(at: rollback) }
    }
    func remove(_ id: UUID, snapshot: SaveSnapshot) throws {
        try FileManager.default.removeItem(at: gameRoot(id).appendingPathComponent(snapshot.id.uuidString))
    }
    func export(_ id: UUID, to url: URL) throws {
        var paths: [String] = [], names: [String] = []
        let files = try SafeFiles.children(saveRoot(id), excluding: Self.excluded, directory: { name in paths.append(self.saveRoot(id).appendingPathComponent(name).path); names.append(name + "/") })
        guard !files.isEmpty else { throw PackError.invalid("No save files to export yet. Save in the game first.") }
        try GPArchive.create(url.path, files: paths + files.map { $0.0.path }, names: names + files.map { $0.1 })
    }
    func importArchive(_ id: UUID, source: URL) throws {
        let staging = saves.appendingPathComponent("import-saves-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let all = try PackageImport.entries(source)
        guard all.count <= 100000 else { throw PackError.invalid("Save ZIP has too many entries.") }
        let entries = all.filter { !$0.directory }
        guard !entries.isEmpty, entries.count <= 100000, entries.reduce(UInt64(0), { $0 + $1.size }) <= 8 << 30 else { throw PackError.invalid("Save ZIP is empty or exceeds the 8 GB limit.") }
        guard Set(entries.map { $0.name.precomposedStringWithCanonicalMapping.lowercased() }).count == entries.count else { throw PackError.invalid("Save ZIP contains colliding filenames on this device.") }
        for entry in all where entry.directory { try FileManager.default.createDirectory(at: staging.appendingPathComponent(entry.name), withIntermediateDirectories: true) }
        for entry in entries {
            let target = staging.appendingPathComponent(entry.name)
            guard !FileManager.default.fileExists(atPath: target.path) else { throw PackError.invalid("Save ZIP contains colliding file or directory names.") }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PackageImport.extract(source, entry: entry, destination: target, limit: 4 << 30)
        }
        try replace(id, from: staging, backupLabel: "Automatic: before save import")
    }
    func preview(_ id: UUID, name: String) throws -> String {
        guard let entry = try browse(id).first(where: { $0.name == name }), entry.editable else { throw PackError.invalid("Preview supports UTF-8 text saves up to 256 KB. Other files are still included in backups and ZIP exports.") }
        let input = try FileHandle(forReadingFrom: saveRoot(id).appendingPathComponent(name)); defer { try? input.close() }
        let bytes = try input.read(upToCount: 256 * 1024 + 1) ?? Data()
        guard bytes.count <= 256 * 1024, let text = String(data: bytes, encoding: .utf8) else { throw PackError.invalid("This save is too large or is not UTF-8 text.") }
        return text
    }
    func edit(_ id: UUID, name: String, original: String, text: String) throws {
        let data = Data(text.utf8)
        guard data.count <= 256 * 1024 else { throw PackError.invalid("Save editing supports text files up to 256 KB.") }
        guard try preview(id, name: name) == original else { throw PackError.invalid("This save changed after you opened it. Reopen the file before editing so newer progress is not overwritten.") }
        if (name as NSString).pathExtension.lowercased() == "json" {
            do { _ = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }
            catch { throw PackError.invalid("This is not valid JSON. Check quotes, commas and brackets before saving. The original file is unchanged.") }
        }
        _ = try backup(id, label: "Automatic: before save edit")
        guard try preview(id, name: name) == original,
              let file = try SafeFiles.children(saveRoot(id), excluding: Self.excluded).first(where: { $0.1 == name }) else {
            throw PackError.invalid("This save changed while it was being backed up. Reopen it before editing.")
        }
        try data.write(to: file.0, options: .atomic)
    }
}
