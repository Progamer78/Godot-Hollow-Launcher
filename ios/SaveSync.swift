import Foundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

fileprivate struct SaveSyncSettings: Codable {
    var bookmark: Data
    var connection = UUID()
    let folderName: String
    let channel: String
    var beforePlay = false
    var maxMiB = 64
    var base: UUID?
}

enum SaveSyncChoice {
    case automatic
    case keepDevice
    case useRemote(UUID)
    case trimHistory
}

enum SaveSyncOutcome {
    case ready(String)
    case conflict([SaveSyncRevision], hasLocalSave: Bool)
}

enum SaveSync {
    private static let lock = NSLock()
    private static let defaults = UserDefaults.standard
    private static func key(_ id: UUID) -> String { "hollow.saveSync.\(id.uuidString)" }

    fileprivate static func settings(_ id: UUID) -> SaveSyncSettings? {
        defaults.data(forKey: key(id)).flatMap { try? JSONDecoder().decode(SaveSyncSettings.self, from: $0) }
    }

    fileprivate static func write(_ settings: SaveSyncSettings, id: UUID) throws {
        defaults.set(try JSONEncoder().encode(settings), forKey: key(id))
    }

    fileprivate static func disconnect(_ id: UUID) {
        defaults.removeObject(forKey: key(id))
    }

    fileprivate static func link(_ folder: URL, channel: String, id: UUID) throws -> SaveSyncSettings {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let resource = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard resource.isDirectory == true, resource.isSymbolicLink != true else {
            throw PackError.invalid("Select a folder in Files.")
        }
        let channel = channel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channel.isEmpty, channel.utf8.count <= 120 else {
            throw PackError.invalid("Enter a sync name up to 120 bytes.")
        }
        let bookmark = try folder.bookmarkData(options: .minimalBookmark)
        let settings = SaveSyncSettings(bookmark: bookmark, folderName: folder.lastPathComponent, channel: channel)
        try write(settings, id: id)
        return settings
    }

    static func beforePlay(_ id: UUID, vault: SaveVault) -> String? {
        guard settings(id)?.beforePlay == true else { return nil }
        do {
            switch try perform(id, vault: vault, choice: .automatic) {
            case .ready: return nil
            case .conflict: return "Local and synced saves both changed. Open Saves & Backups to choose a copy."
            }
        } catch { return "Save sync needs attention in Saves & Backups. \(error.localizedDescription)" }
    }

    static func perform(_ id: UUID, vault: SaveVault, choice: SaveSyncChoice) throws -> SaveSyncOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard let config = settings(id) else { throw PackError.invalid("Choose a sync folder first.") }
        var stale = false
        let picked = try URL(resolvingBookmarkData: config.bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        if stale {
            var refreshed = config
            refreshed.bookmark = try picked.bookmarkData(options: .minimalBookmark)
            try write(refreshed, id: id)
        }
        let limit = UInt64(min(128, max(16, config.maxMiB))) << 20
        let label = config.channel.precomposedStringWithCanonicalMapping.lowercased()
        let folderID = SHA256.hash(data: Data(label.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("hollow-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let fingerprint = try vault.syncFingerprint(id, limit: limit)
        var coordinationError: NSError?
        var result: Result<(SaveSyncOutcome, UUID?), Error>?
        NSFileCoordinator().coordinate(writingItemAt: picked, options: [], error: &coordinationError) { url in
            result = Result {
                let directory = url.appendingPathComponent("Hollow-\(folderID)", isDirectory: true)
                let remote = try SyncFolder(directory)
                let revisions = try remote.revisions()
                let heads = SaveSyncRevision.heads(revisions)
                if !revisions.isEmpty && heads.isEmpty { throw PackError.invalid("The sync folder has invalid revision history.") }
                let head = heads.count == 1 ? heads.first : nil
                let localBase = config.base.flatMap { revisions[$0] }
                let localChanged = fingerprint != localBase?.fingerprint
                let unchanged = SaveSyncOutcome.ready("Saves are up to date.")
                func publish(_ parents: [UUID], fingerprint newFingerprint: String) throws -> SaveSyncRevision {
                    try remote.requireSpaceForRevision()
                    let zip = temporary.appendingPathComponent("upload.zip")
                    try vault.makeSyncArchive(id, archive: zip, expected: newFingerprint, limit: limit)
                    let bytes = try remote.archiveSize(zip, limit: limit + (2 << 20))
                    let revision = SaveSyncRevision(id: UUID(), parents: parents, fingerprint: newFingerprint, created: Date(), archiveBytes: bytes)
                    try remote.publish(revision, archive: zip)
                    return revision
                }
                func pull(_ revision: SaveSyncRevision) throws {
                    let zip = try remote.validatedArchive(revision, limit: limit + (2 << 20))
                    try vault.importSyncedArchive(id, source: zip, expectedLocal: fingerprint, expectedRemote: revision.fingerprint, limit: limit)
                }
                switch choice {
                case .trimHistory:
                    let removed = try remote.removeOlderArchives(revisions, preserving: Set(heads.map(\.id)))
                    return (.ready("Removed \(removed) older synced archives. The newest copies and local backups remain."), config.base)
                case .keepDevice:
                    guard let fingerprint else { throw PackError.invalid("There are no local saves to publish.") }
                    let revision = try publish(heads.map(\.id), fingerprint: fingerprint)
                    return (.ready("Published this device’s saves."), revision.id)
                case .useRemote(let revisionID):
                    guard let revision = heads.first(where: { $0.id == revisionID }) else {
                        throw PackError.invalid("A newer synced copy appeared. Refresh before choosing a revision.")
                    }
                    if heads.count > 1 { try remote.requireSpaceForRevision() }
                    if fingerprint != revision.fingerprint { try pull(revision) }
                    if heads.count > 1 {
                        do {
                            let merged = try publish(heads.map(\.id), fingerprint: revision.fingerprint)
                            return (.ready("Restored your selected saves and resolved the conflict."), merged.id)
                        } catch {
                            return (.ready("Restored the selected saves and backed up the previous local copy. Other synced copies still need review."), revision.id)
                        }
                    }
                    return (.ready("Restored the synced saves."), revision.id)
                case .automatic:
                    if let head, head.fingerprint == fingerprint { return (unchanged, head.id) }
                    if heads.count > 1 || (config.base != nil && localBase == nil) {
                        return (.conflict(heads, hasLocalSave: fingerprint != nil), config.base)
                    }
                    if let head, fingerprint == nil && config.base == nil {
                        try pull(head)
                        return (.ready("Downloaded the synced saves."), head.id)
                    }
                    if let head, let base = config.base, head.id != base {
                        guard !localChanged, head.descends(from: base, revisions: revisions) else {
                            return (.conflict(heads, hasLocalSave: fingerprint != nil), config.base)
                        }
                        try pull(head)
                        return (.ready("Downloaded newer saves. The previous local copy is in Backups."), head.id)
                    }
                    if (head == nil || head?.id == config.base), let fingerprint {
                        let revision = try publish(heads.map(\.id), fingerprint: fingerprint)
                        return (.ready("Published your latest saves."), revision.id)
                    }
                    if head != nil { return (.conflict(heads, hasLocalSave: fingerprint != nil), config.base) }
                    return (.ready("There are no saves to sync yet."), nil)
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw PackError.invalid("Hollow could not open the sync folder. Choose it again in Files.") }
        let (outcome, base) = try result.get()
        if var latest = settings(id), latest.connection == config.connection {
            latest.base = base
            try write(latest, id: id)
        }
        return outcome
    }

}

private struct SyncFolder {
    let directory: URL
    private let fm = FileManager.default

    init(_ directory: URL) throws {
        self.directory = directory
        guard (try? fm.destinationOfSymbolicLink(atPath: directory.path)) == nil else {
            throw PackError.invalid("The sync folder contains a symbolic link.")
        }
        if fm.fileExists(atPath: directory.path) {
            guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw PackError.invalid("The sync location is occupied by a file.")
            }
        } else {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        }
    }

    private func path(_ id: UUID, ext: String) -> URL { directory.appendingPathComponent(id.uuidString).appendingPathExtension(ext) }

    func revisions() throws -> [UUID: SaveSyncRevision] {
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard files.count <= 8192 else { throw PackError.invalid("The sync folder contains too many entries.") }
        var result: [UUID: SaveSyncRevision] = [:]
        for file in files where file.pathExtension == "json" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            _ = try archiveSize(file, limit: 32 << 10)
            let revision = try JSONDecoder().decode(SaveSyncRevision.self, from: Data(contentsOf: file))
            guard result[id] == nil, revision.id == id, revision.parents.count <= 32,
                  !revision.parents.contains(id), revision.fingerprint.count == 64,
                  revision.fingerprint.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw PackError.invalid("The sync folder contains a malformed revision.")
            }
            result[id] = revision
        }
        return result
    }

    func archiveSize(_ url: URL, limit: UInt64) throws -> UInt64 {
        let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink != true, let bytes = metadata.fileSize,
              bytes > 0, UInt64(bytes) <= limit else { throw PackError.invalid("A sync file is unavailable or exceeds the size limit.") }
        return UInt64(bytes)
    }

    func validatedArchive(_ revision: SaveSyncRevision, limit: UInt64) throws -> URL {
        let url = path(revision.id, ext: "zip")
        if (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .notDownloaded {
            try fm.startDownloadingUbiquitousItem(at: url)
            throw PackError.invalid("iCloud is downloading the save archive. Try Sync Now again once it finishes.")
        }
        guard try archiveSize(url, limit: limit) == revision.archiveBytes else {
            throw PackError.invalid("The synced archive is incomplete. Wait for its Files provider to finish downloading it.")
        }
        return url
    }

    func requireSpaceForRevision() throws {
        let archives = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "zip" }
        guard archives.count < 24 else {
            throw PackError.invalid("This sync folder has 24 save archives. Use Trim Older Sync Copies to free space, or choose another folder.")
        }
    }

    func removeOlderArchives(_ revisions: [UUID: SaveSyncRevision], preserving heads: Set<UUID>) throws -> Int {
        let history = revisions.values.sorted { $0.created > $1.created }
        let keep = heads.union(history.prefix(6).map(\.id))
        var removed = 0
        for revision in history where !keep.contains(revision.id) {
            let file = path(revision.id, ext: "zip")
            guard fm.fileExists(atPath: file.path) else { continue }
            guard (try? archiveSize(file, limit: revision.archiveBytes)) == revision.archiveBytes else { continue }
            try fm.removeItem(at: file)
            removed += 1
        }
        return removed
    }

    func publish(_ revision: SaveSyncRevision, archive: URL) throws {
        guard revision.parents.count <= 32 else { throw PackError.invalid("There are too many conflicting copies to combine automatically.") }
        let staging = directory.appendingPathComponent(".pending-\(revision.id.uuidString)")
        let target = path(revision.id, ext: "zip")
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: archive, to: staging)
        try fm.moveItem(at: staging, to: target)
        do { try JSONEncoder().encode(revision).write(to: path(revision.id, ext: "json"), options: .atomic) }
        catch { try? fm.removeItem(at: target); throw error }
    }
}

struct SaveSyncPanel: View {
    let game: Game
    let vault: SaveVault
    @Environment(\.dismiss) private var dismiss
    @State private var config: SaveSyncSettings?
    @State private var channel = ""
    @State private var showingFolder = false
    @State private var running = false
    @State private var status: String?
    @State private var options: [SaveSyncRevision]?
    @State private var localAvailable = false
    @State private var resolution: SaveSyncChoice?
    @State private var confirming = false
    @State private var confirmingTrim = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    if let config {
                        Label(config.folderName, systemImage: "folder.fill").foregroundColor(HollowStyle.accent)
                        Text(config.channel).font(.subheadline).foregroundColor(.secondary)
                        Toggle("Sync before Play", isOn: preference(\.beforePlay, fallback: false))
                        Picker("Maximum save size", selection: preference(\.maxMiB, fallback: 64)) {
                            ForEach([16, 32, 64, 128], id: \.self) { Text("\($0) MB").tag($0) }
                        }
                        Button { run(.automatic) } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                            .buttonStyle(.borderedProminent).tint(HollowStyle.brand)
                    } else {
                        TextField("Sync name", text: $channel).textInputAutocapitalization(.never)
                        Button { showingFolder = true } label: { Label("Choose Folder in Files…", systemImage: "folder") }
                            .buttonStyle(.borderedProminent).tint(HollowStyle.brand)
                    }
                    if running { ProgressView("Checking save copies…") }
                    if let status { Text(status).font(.subheadline).foregroundColor(.secondary) }
                } header: { Text("Files Sync") } footer: {
                    Text("On each device choose the same folder and sync name. Each published copy is retained. Hollow backs up local saves before applying a newer copy.")
                }
                if let options {
                    Section(header: Text("Choose which progress to keep")) {
                        Text("Hollow found different save histories. Previous synced copies remain available.").font(.subheadline)
                        if localAvailable {
                            Button("Keep This Device’s Saves") { resolution = .keepDevice; confirming = true }
                        }
                        ForEach(options) { revision in
                            Button {
                                resolution = .useRemote(revision.id); confirming = true
                            } label: {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(revision.created.formatted(date: .abbreviated, time: .shortened))
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: revision.archiveBytes), countStyle: .file))
                                            .font(.caption).foregroundColor(.secondary)
                                    }
                                } icon: { Image(systemName: "icloud.and.arrow.down") }
                            }
                        }
                    }
                }
                if config != nil {
                    Section {
                        Button("Trim Older Sync Copies…") { confirmingTrim = true }
                        Button("Disconnect This Device", role: .destructive) {
                            SaveSync.disconnect(game.id)
                            config = nil; options = nil; status = nil
                        }
                    } footer: { Text("Disconnecting keeps your local saves and all synced copies.") }
                }
            }.disabled(running).navigationTitle("Save Sync")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(running) } }
        }.navigationViewStyle(.stack)
        .interactiveDismissDisabled(running)
        .onAppear { config = SaveSync.settings(game.id); channel = config?.channel ?? String(game.displayName.prefix(40)) }
        .fileImporter(isPresented: $showingFolder, allowedContentTypes: [.folder]) { result in
            do {
                config = try SaveSync.link(result.get(), channel: channel, id: game.id)
                status = "Folder linked. Use Sync Now to check for existing copies."
            } catch {
                if !ImportCancellation.contains(error) { status = error.localizedDescription }
            }
        }
        .confirmationDialog("Use this save copy?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Use Selected Copy") { if let resolution { run(resolution) }; resolution = nil }
            Button("Cancel", role: .cancel) { resolution = nil }
        }
        .confirmationDialog("Trim older synced archives?", isPresented: $confirmingTrim, titleVisibility: .visible) {
            Button("Remove Older Copies", role: .destructive) { run(.trimHistory) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Hollow keeps the six newest archives, every unresolved copy, and all local backups.") }
    }

    private func preference<Value>(_ path: WritableKeyPath<SaveSyncSettings, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { config?[keyPath: path] ?? fallback }, set: { value in
            guard var updated = SaveSync.settings(game.id) else { return }
            updated[keyPath: path] = value
            do { try SaveSync.write(updated, id: game.id); config = updated }
            catch { status = error.localizedDescription }
        })
    }

    private func run(_ choice: SaveSyncChoice) {
        guard !running else { return }
        running = true
        let id = game.id, vault = vault
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try SaveSync.perform(id, vault: vault, choice: choice) } }.value
            running = false
            config = SaveSync.settings(id)
            switch result {
            case .success(.ready(let message)): status = message; options = nil
            case .success(.conflict(let heads, let hasLocalSave)):
                options = heads; localAvailable = hasLocalSave
                status = "Choose the progress you want to keep."
            case .failure(let error): status = error.localizedDescription
            }
        }
    }
}
