import Foundation
import CoreFoundation
import CryptoKit

private let saveEditorLimit = 4 * 1024 * 1024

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
        guard data.count <= saveEditorLimit else { throw PackError.invalid("Formatted JSON exceeds the 4 MB save editor limit.") }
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
    var omittedLinks: [String]? = nil
}

struct SaveSyncRevision: Codable, Identifiable {
    let id: UUID
    let parents: [UUID]
    let fingerprint: String
    let created: Date
    let archiveBytes: UInt64

    static func heads(_ revisions: [UUID: SaveSyncRevision]) -> [SaveSyncRevision] {
        let parents = Set(revisions.values.flatMap(\.parents))
        return revisions.values.filter { !parents.contains($0.id) }.sorted {
            if $0.created == $1.created { return $0.id.uuidString < $1.id.uuidString }
            return $0.created > $1.created
        }
    }

    func descends(from base: UUID, revisions: [UUID: SaveSyncRevision]) -> Bool {
        var pending = parents
        var visited = Set<UUID>()
        while let parent = pending.popLast() {
            if parent == base { return true }
            if visited.insert(parent).inserted, let previous = revisions[parent] { pending.append(contentsOf: previous.parents) }
        }
        return false
    }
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
    private var textExtension: Bool { ["json", "cfg", "ini", "txt", "csv"].contains((name as NSString).pathExtension.lowercased()) }
    var editable: Bool { !link && bytes <= saveEditorLimit && textExtension }
    var canInspectContent: Bool { !link && bytes > 0 && bytes <= saveEditorLimit }
    var detail: String { link ? "Symbolic link · not followed" : (editable ? "Text candidate · tap to open" : "Read-only game save · included in backups") }
}

enum SafeFiles {
    private static func walk(_ source: URL, excluding: Set<String>,
                             visit: (URL, String, FileAttributeType, Int64) throws -> Void) throws {
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: source.path)) != nil {
            throw PackError.invalid("The save folder itself is a symbolic link.")
        }
        guard fm.fileExists(atPath: source.path) else { return }
        let base = source.resolvingSymlinksInPath().standardizedFileURL
        var pending = [(base, "")]
        var visited = 0
        while let (parent, prefix) = pending.popLast() {
            guard parent.resolvingSymlinksInPath().pathComponents.starts(with: base.pathComponents),
                  (try? fm.destinationOfSymbolicLink(atPath: parent.path)) == nil else {
                throw PackError.invalid("A directory changed while reading the save folder.")
            }
            // Classify each direct child before recursing so a skipped link
            // cannot affect the traversal of its siblings.
            for url in try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
                visited += 1
                guard visited <= 100000 else { throw PackError.invalid("The folder has more than 100,000 files and directories.") }
                let leaf = url.lastPathComponent
                if prefix.isEmpty && excluding.contains(leaf) { continue }
                let name = prefix.isEmpty ? leaf : prefix + "/" + leaf
                if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
                    try visit(url, name, .typeSymbolicLink, 0)
                    continue
                }
                let values = try fm.attributesOfItem(atPath: url.path)
                let type = values[.type] as? FileAttributeType ?? .typeUnknown
                try visit(url, name, type, (values[.size] as? NSNumber)?.int64Value ?? 0)
                if type == .typeDirectory { pending.append((url, name)) }
            }
        }
    }
    static func catalog(_ source: URL, excluding: Set<String> = []) throws -> [SaveFileEntry] {
        var entries: [SaveFileEntry] = []
        try walk(source, excluding: excluding) { _, name, type, size in
            if type == .typeSymbolicLink { entries.append(SaveFileEntry(name: name, bytes: 0, link: true)) }
            else if type == .typeRegular { entries.append(SaveFileEntry(name: name, bytes: size, link: false)) }
        }
        return entries.sorted {
            if $0.link != $1.link { return !$0.link }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func children(_ root: URL, excluding: Set<String> = [], directory: ((String) throws -> Void)? = nil, skipLink: ((String) -> Void)? = nil) throws -> [(URL, String, Int64)] {
        var result: [(URL, String, Int64)] = []
        var total: Int64 = 0
        try walk(root, excluding: excluding) { url, name, type, size in
            if type == .typeSymbolicLink {
                if let skipLink { skipLink(name); return }
                throw PackError.invalid("‘\(name)’ is a symbolic link. The operation was stopped to protect it.")
            }
            if type == .typeDirectory { try directory?(name) }
            if type == .typeRegular {
                guard result.count < 100000, size >= 0, size <= 4 << 30, total <= (8 << 30) - size else { throw PackError.invalid("Save folder exceeds the 8 GB backup limit.") }
                total += size; result.append((url, name, size))
            }
        }
        return result
    }
    static func copyTree(_ source: URL, to destination: URL, excluding: Set<String> = [], skipLink: ((String) -> Void)? = nil) throws -> Int64 {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var size: Int64 = 0
        for (file, name, bytes) in try children(source, excluding: excluding, directory: { name in try FileManager.default.createDirectory(at: destination.appendingPathComponent(name), withIntermediateDirectories: true) }, skipLink: skipLink) {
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
    static let excluded: Set<String> = ["player.log", "startup.log", "startup.previous.log", "logs", "shader_cache", "screenshots", ".hollow-cover.png"]
    func browse(_ id: UUID) throws -> [SaveFileEntry] { try SafeFiles.catalog(saveRoot(id), excluding: Self.excluded) }
    private func snapshotFiles(_ id: UUID, _ snapshot: SaveSnapshot) -> URL {
        gameRoot(id).appendingPathComponent(snapshot.id.uuidString).appendingPathComponent("files")
    }
    func browse(_ id: UUID, snapshot: SaveSnapshot) throws -> [SaveFileEntry] {
        try SafeFiles.catalog(snapshotFiles(id, snapshot))
    }
    func preview(_ id: UUID, snapshot: SaveSnapshot, name: String) throws -> String {
        try preview(in: snapshotFiles(id, snapshot), name: name)
    }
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
        if try SafeFiles.children(saveRoot(id), excluding: Self.excluded, skipLink: { _ in }).isEmpty { return nil }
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
        let sourceBytes = try SafeFiles.children(saveRoot(id), excluding: Self.excluded, skipLink: { _ in }).reduce(Int64(0)) { $0 + $1.2 }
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
        var omitted: [String] = []
        let bytes = try SafeFiles.copyTree(saveRoot(id), to: staging.appendingPathComponent("files"), excluding: Self.excluded, skipLink: { omitted.append($0) })
        let snapshot = SaveSnapshot(id: identity, created: Date(), label: String(label.prefix(100)), bytes: bytes, omittedLinks: omitted.isEmpty ? nil : omitted.sorted())
        try JSONEncoder().encode(snapshot).write(to: staging.appendingPathComponent("snapshot.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: folder)
        if label.hasPrefix("Automatic:") {
            try pruneAutomatic(id)
        }
        return snapshot
    }
    func restore(_ id: UUID, snapshot: SaveSnapshot) throws {
        guard snapshot.omittedLinks?.isEmpty != false else { throw PackError.invalid("This backup skipped linked entries, so it cannot replace the whole save folder.") }
        let source = snapshotFiles(id, snapshot)
        guard FileManager.default.fileExists(atPath: source.path) else { throw PackError.invalid("Backup files are missing.") }
        try replace(id, from: source, backupLabel: "Automatic: before restore")
    }
    private func replace(_ id: UUID, from source: URL, backupLabel: String, validateCurrent: (() throws -> Void)? = nil) throws {
        let target = saveRoot(id)
        // Replacing a tree would remove unresolved links even if the backup
        // successfully preserved all of its regular files.
        _ = try SafeFiles.children(target, excluding: Self.excluded)
        let staging = saves.appendingPathComponent("restore-\(UUID().uuidString)")
        let rollback = saves.appendingPathComponent("rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        _ = try SafeFiles.copyTree(source, to: staging)
        // Stage the chosen snapshot before creating/pruning automatic backups;
        // the selected snapshot itself may be the oldest retained backup.
        _ = try backup(id, label: backupLabel)
        try validateCurrent?()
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
        try exportTree(saveRoot(id), to: url, skippingLinks: true)
    }
    private func exportTree(_ source: URL, to url: URL, skippingLinks: Bool) throws {
        var paths: [String] = [], names: [String] = []
        let files = try SafeFiles.children(source, excluding: Self.excluded, directory: { name in
            paths.append(source.appendingPathComponent(name).path); names.append(name + "/")
        }, skipLink: skippingLinks ? { _ in } : nil)
        guard !files.isEmpty else { throw PackError.invalid("No save files to export yet. Save in the game first.") }
        try GPArchive.create(url.path, files: paths + files.map { $0.0.path }, names: names + files.map { $0.1 })
    }
    func syncFingerprint(_ id: UUID, limit: UInt64) throws -> String? {
        try syncFingerprint(saveRoot(id), limit: limit)
    }
    private func syncFingerprint(_ source: URL, limit: UInt64) throws -> String? {
        var dirs: [String] = []
        let files = try SafeFiles.children(source, excluding: Self.excluded, directory: { dirs.append($0) })
        guard !files.isEmpty else { return nil }
        let bytes = files.reduce(UInt64(0)) { $0 + UInt64($1.2) }
        guard bytes <= limit else { throw PackError.invalid("These saves exceed this game's sync size limit.") }
        var hash = SHA256()
        for directory in dirs.sorted() { hash.update(data: Data("D\(directory.utf8.count):\(directory)".utf8)) }
        for (url, name, size) in files.sorted(by: { $0.1 < $1.1 }) {
            hash.update(data: Data("F\(name.utf8.count):\(name)\(size):".utf8))
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var remaining = UInt64(size)
            while remaining > 0 {
                let data = try input.read(upToCount: Int(min(remaining, 1024 * 1024))) ?? Data()
                guard !data.isEmpty else { throw PackError.invalid("A save changed while being read. Close the game and retry.") }
                hash.update(data: data)
                remaining -= UInt64(data.count)
            }
            guard (try input.read(upToCount: 1) ?? Data()).isEmpty else {
                throw PackError.invalid("A save changed while being read. Close the game and retry.")
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    func makeSyncArchive(_ id: UUID, archive: URL, expected: String, limit: UInt64) throws {
        let snapshot = archive.deletingLastPathComponent().appendingPathComponent("local", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        _ = try SafeFiles.copyTree(saveRoot(id), to: snapshot, excluding: Self.excluded)
        guard try syncFingerprint(snapshot, limit: limit) == expected,
              try syncFingerprint(id, limit: limit) == expected else {
            throw PackError.invalid("Local saves changed during sync. Try again after saving.")
        }
        try exportTree(snapshot, to: archive, skippingLinks: false)
    }
    func importSyncedArchive(_ id: UUID, source: URL, expectedLocal: String?, expectedRemote: String, limit: UInt64) throws {
        try stageArchive(source, limit: limit) { incoming in
            guard try syncFingerprint(incoming, limit: limit) == expectedRemote else {
                throw PackError.invalid("The synced archive does not match its revision. Download it again before restoring.")
            }
            try replace(id, from: incoming, backupLabel: "Automatic: before save sync") {
                guard try self.syncFingerprint(id, limit: limit) == expectedLocal else {
                    throw PackError.invalid("Local saves changed during sync. Review both copies and try again.")
                }
            }
        }
    }
    func importArchive(_ id: UUID, source: URL) throws {
        try stageArchive(source, limit: 8 << 30) { incoming in
            try replace(id, from: incoming, backupLabel: "Automatic: before save import")
        }
    }
    private func stageArchive(_ source: URL, limit: UInt64, use: (URL) throws -> Void) throws {
        let staging = saves.appendingPathComponent("import-saves-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let all = try PackageImport.entries(source)
        guard all.count <= 100000 else { throw PackError.invalid("Save ZIP has too many entries.") }
        let entries = all.filter { !$0.directory }
        guard !entries.isEmpty, entries.reduce(UInt64(0), { $0 + $1.size }) <= limit else { throw PackError.invalid("Save ZIP is empty or exceeds the size limit.") }
        guard Set(entries.map { $0.name.precomposedStringWithCanonicalMapping.lowercased() }).count == entries.count else { throw PackError.invalid("Save ZIP contains colliding filenames on this device.") }
        for entry in all where entry.directory { try FileManager.default.createDirectory(at: staging.appendingPathComponent(entry.name), withIntermediateDirectories: true) }
        for entry in entries {
            let target = staging.appendingPathComponent(entry.name)
            guard !FileManager.default.fileExists(atPath: target.path) else { throw PackError.invalid("Save ZIP contains colliding file or directory names.") }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PackageImport.extract(source, entry: entry, destination: target, limit: 4 << 30)
        }
        try use(staging)
    }
    func preview(_ id: UUID, name: String) throws -> String {
        try preview(in: saveRoot(id), name: name)
    }
    private func preview(in root: URL, name: String) throws -> String {
        guard let entry = try SafeFiles.catalog(root, excluding: Self.excluded).first(where: { $0.name == name }),
              entry.editable || entry.canInspectContent else { throw PackError.invalid("The editor supports text saves up to 4 MB.") }
        let input = try FileHandle(forReadingFrom: root.appendingPathComponent(name)); defer { try? input.close() }
        let bytes = try input.read(upToCount: saveEditorLimit + 1) ?? Data()
        guard bytes.count <= saveEditorLimit, let text = String(data: bytes, encoding: .utf8) else { throw PackError.invalid("This save is too large or is not UTF-8 text.") }
        if !entry.editable {
            guard let root = try? JSONSerialization.jsonObject(with: bytes), root is [String: Any] || root is [Any] else {
                throw PackError.invalid("This save does not contain a JSON object or array that Hollow can edit.")
            }
        }
        return text
    }
    func edit(_ id: UUID, name: String, original: String, text: String) throws {
        let data = Data(text.utf8)
        guard data.count <= saveEditorLimit else { throw PackError.invalid("Save editing supports text files up to 4 MB.") }
        guard try preview(id, name: name) == original else { throw PackError.invalid("This save changed after you opened it. Reopen the file before editing so newer progress is not overwritten.") }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "json" || !["cfg", "ini", "txt", "csv"].contains(ext) {
            do { _ = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }
            catch { throw PackError.invalid("This is not valid JSON. Check quotes, commas and brackets before saving. The original file is unchanged.") }
        }
        _ = try backup(id, label: "Automatic: before save edit")
        guard try preview(id, name: name) == original,
              let file = try SafeFiles.children(saveRoot(id), excluding: Self.excluded, skipLink: { _ in }).first(where: { $0.1 == name }) else {
            throw PackError.invalid("This save changed while it was being backed up. Reopen it before editing.")
        }
        try data.write(to: file.0, options: .atomic)
    }
}
