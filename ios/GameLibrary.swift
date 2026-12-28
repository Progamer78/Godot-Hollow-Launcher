import Foundation
import Combine

struct Game: Codable, Identifiable {
    let id: UUID
    var name: String
    var pack: PackInfo
    var runtime = "automatic"
    var renderer = "project"
    var showControls = true
    var directionKeys = "arrows"
    var extraKeys = "Space,Shift"
    // Optional fields preserve manifests written by the first installed player.
    var controlProfile: ControlProfile?
    var offloaded: Bool?
    var isOffloaded: Bool { offloaded == true }
    var allowNativeFallback: Bool?
    var launchArguments: [String]?
    var spineRuntime: String?
    var orientation: String?
    var favorite: Bool?
    var collection: String?
    var notes: String?
    var lastPlayed: Date?
    var playedSeconds: Double?
    var importNote: String?
    var importReceipt: ImportReceipt?
    var mods: [GameMod]?
    var installRevision: UUID?
    var lastWorkingLaunch: WorkingLaunchSettings?
    var frameLimit: Int?
    var savedCheats: [SavedCheat]?
    var displayInset: Double?
    var screenFit: GameScreenFit?
    var separateOrientationControls: Bool?
    var controlLayouts: [String: ControlProfile]?
    var audioPercent: Double?
    var mixAudio: Bool?
    var batterySaver: Bool?
    var batteryScale3D: Bool?
    var pressureWarning: Bool?
    var speedPill: Bool?
    var scale3D: Double?
    var upscaler: Int?
    var frameSpikeHUD: Bool?
    var rendererSamples: [String: Double]?
    var lastRendererSample: String?
    var ignorePackPathCase: Bool?
    var coverRevision: UUID?
    var shaderCacheClearedAt: Date?
    var shaderCacheLocked: Bool?
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled game" : trimmed
    }

    var displayFit: GameScreenFit {
        var fit = screenFit ?? GameScreenFit(margin: displayInset ?? 0)
        fit.constrain()
        return fit
    }
    var displayOrientation: String {
        let value = orientation ?? "automatic"
        return ["portrait", "landscape"].contains(value) ? value : "automatic"
    }

    func checkedLaunchArguments() throws -> [String] {
        let arguments = launchArguments ?? []
        guard arguments.allSatisfy({ !$0.utf8.contains(0) }) else {
            throw PackError.invalid("Game launch arguments cannot contain null characters.")
        }
        return arguments
    }

    func rendererSuggestion(lastLaunchStatus: String?) -> (renderer: String, reason: String)? {
        guard pack.major == 4 else { return nil }
        let active = renderer == "project" ? lastRendererSample : renderer
        let samples = rendererSamples ?? [:]
        if let mobile = samples["mobile"], let compatibility = samples["gl_compatibility"],
           mobile.isFinite, compatibility.isFinite, abs(mobile - compatibility) >= 5 {
            let better = mobile > compatibility ? "mobile" : "gl_compatibility"
            if better != active {
                return (better, String(format: "Recent sessions averaged %.0f FPS on %@ and %.0f FPS on the other renderer.",
                                       max(mobile, compatibility), better == "mobile" ? "Mobile" : "OpenGL", min(mobile, compatibility)))
            }
        }
        if active != "gl_compatibility", renderer != "gl_compatibility",
           let status = lastLaunchStatus, ["starting", "failed"].contains(status) {
            return ("gl_compatibility", "The last launch did not reach the game. OpenGL may help with rendering or driver errors.")
        }
        if let active, let fps = samples[active], (1..<27).contains(fps) {
            let alternative = active == "mobile" ? "gl_compatibility" : "mobile"
            if samples[alternative] == nil {
                return (alternative, String(format: "The last uncapped session averaged %.0f FPS. Try the other renderer to compare.", fps))
            }
        }
        return nil
    }

    var controls: ControlProfile {
        var profile = controlProfile ?? .legacy(directions: directionKeys, extras: extraKeys)
        profile.constrain()
        return profile
    }
    func controls(layout: String?, portrait: Bool) -> ControlProfile {
        let name = layout ?? "Default"
        let orientation = portrait ? "portrait" : "landscape"
        var profile = (separateOrientationControls == true ? controlLayouts?[name + "." + orientation] : nil)
            ?? controlLayouts?[name] ?? controls
        profile.constrain()
        return profile
    }
}

enum RuntimeSelection {
    static func unbundledNativeFiles(for game: Game) -> [String] {
        let fmodBundled = Bundle.main.object(forInfoDictionaryKey: "HollowFmodRuntime") != nil
        return (game.pack.nativeFiles ?? []).filter { path in
            if PackInfo.isWindowsSteamAPI(path) { return false }
            if game.pack.major == 4 && PackInfo.isGodotSteamExtension(path) { return false }
            let lower = path.lowercased()
            return !(game.pack.major == 4 && (lower.hasSuffix("/limboai.gdextension") ||
                lower.hasSuffix("/sentry.gdextension") ||
                (fmodBundled && lower.hasSuffix("/fmod.gdextension")) ||
                (game.pack.requiresDotnet == true && path.hasPrefix(".godot/mono/publish/") && lower.hasSuffix(".dll"))))
        }
    }
    static func problem(for game: Game) -> String? {
        if (game.runtime == "godot3" && game.pack.major != 3) || (game.runtime == "godot4" && game.pack.major != 4) {
            return "The selected runtime must match the pack's Godot major version."
        }
        guard [3, 4].contains(game.pack.major) else { return "This player supports Godot 3 and 4 projects." }
        if game.pack.major == 3 && game.pack.steamStartup == true {
            return "This Godot 3 export requires the desktop GodotSteam module. Use a standalone export without Steam."
        }
        if game.pack.requiresDotnet == true && !DotnetRuntime.bundled { return "This game needs a player build with the bundled Godot 4 C#/.NET runtime." }
        if game.pack.major == 4 && game.pack.minor > 7 { return "This pack needs a newer Godot runtime than 4.7.2." }
        if game.pack.major == 3 && game.pack.minor > 6 {
            let v13Compatible = game.pack.format == 1 && game.pack.minor == 7 && (game.pack.scriptVersions ?? []).allSatisfy { $0 <= 13 }
            if !v13Compatible { return "This pack needs a newer Godot 3 runtime than 3.6.3." }
        }
        let unbundled = unbundledNativeFiles(for: game)
        if !unbundled.isEmpty, game.allowNativeFallback != true {
            return "This pack includes native components. Enable ‘Try without native extensions’ to attempt offline play. Features that depend on those components will not work."
        }
        return nil
    }
}

final class GameLibrary: ObservableObject {
    private final class ImportCancellationFlag {
        private let lock = NSLock()
        private var stopped = false
        func stop() { lock.lock(); stopped = true; lock.unlock() }
        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    }
    @Published private(set) var games: [Game] = []
    @Published var error: String?
    @Published var notice: String?
    @Published var importing = false
    @Published private(set) var importStatus = ""
    @Published private(set) var importFraction: Double?
    @Published private(set) var stoppingImport = false
    @Published private(set) var pendingImport: ImportCandidate?
    private var manifestUsable = true
    private var importCancellation: ImportCancellationFlag?
    var canCancelGameImport: Bool { importCancellation != nil && !stoppingImport }
    private let files = FileManager.default
    let root: URL
    let saves: URL
    private var manifest: URL { root.appendingPathComponent("library.json") }
    private var manifestBackup: URL { root.appendingPathComponent("library.previous.json") }
    var readOnly: Bool { !manifestUsable }

    private static func decodeManifest(_ data: Data) throws -> [Game] {
        guard data.count <= 16 * 1024 * 1024 else { throw PackError.invalid("The library index is too large.") }
        var result = try JSONDecoder().decode([Game].self, from: data)
        guard Set(result.map(\.id)).count == result.count else { throw PackError.invalid("Duplicate IDs in library manifest.") }
        for index in result.indices {
            result[index].name = String(result[index].name.prefix(120))
            if let seconds = result[index].playedSeconds { result[index].playedSeconds = seconds.isFinite ? min(3_153_600_000, max(0, seconds)) : 0 }
            if let inset = result[index].displayInset { result[index].displayInset = inset.isFinite ? min(48, max(0, inset)) : 0 }
            if let fps = result[index].frameLimit, ![0, 30, 60, 120].contains(fps) { result[index].frameLimit = nil }
        }
        return result
    }

    init(storageRoot: URL? = nil, savesRoot: URL? = nil) {
        root = storageRoot ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GodotPlayer")
        saves = savesRoot ?? files.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("GodotPlayerSaves")
        do {
            try files.createDirectory(at: root.appendingPathComponent("Games"), withIntermediateDirectories: true)
            try files.createDirectory(at: saves, withIntermediateDirectories: true)
            if files.fileExists(atPath: manifest.path) || files.fileExists(atPath: manifestBackup.path) {
                do { games = try Self.decodeManifest(Data(contentsOf: manifest)) }
                catch {
                    let previous = try Data(contentsOf: manifestBackup)
                    let recovered = try Self.decodeManifest(previous)
                    if files.fileExists(atPath: manifest.path) {
                        try files.copyItem(at: manifest, to: root.appendingPathComponent("library-unreadable-\(UUID().uuidString).json"))
                    }
                    try previous.write(to: manifest, options: .atomic)
                    games = recovered
                    notice = "Your library index was recovered from its previous copy. Game and save files were kept. Your latest library edits may need to be repeated."
                }
            }
            try recoverOffloads()
        } catch {
            manifestUsable = false
            self.error = "Cannot load game library: \(error.localizedDescription). Library changes are disabled to preserve existing files."
        }
    }

    func directory(_ id: UUID) -> URL { root.appendingPathComponent("Games/\(id.uuidString)") }
    func packURL(_ game: Game) -> URL { directory(game.id).appendingPathComponent("game.pck") }
    func gameFilesURL(_ game: Game) -> URL { saves.deletingLastPathComponent().appendingPathComponent("GodotPlayerFiles/\(game.id.uuidString)") }
    func saveURL(_ game: Game) -> URL { saves.appendingPathComponent(game.id.uuidString) }

    func persist(_ updated: [Game]) throws {
        guard manifestUsable else { throw PackError.invalid("The library manifest needs recovery before changes can be saved.") }
        let data = try JSONEncoder().encode(updated)
        _ = try Self.decodeManifest(data)
        if files.fileExists(atPath: manifest.path) {
            let previous = try Data(contentsOf: manifest)
            _ = try Self.decodeManifest(previous)
            try previous.write(to: manifestBackup, options: .atomic)
        } else {
            try data.write(to: manifestBackup, options: .atomic)
        }
        try data.write(to: manifest, options: .atomic)
        games = updated
    }

    func update(_ game: Game) {
        do { try persist(games.map { $0.id == game.id ? game : $0 }) }
        catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func saveScreenFit(_ fit: GameScreenFit, for id: UUID) -> Bool {
        guard var game = games.first(where: { $0.id == id }) else { return false }
        var checked = fit
        checked.constrain()
        game.screenFit = checked
        game.displayInset = checked.margin
        do {
            try persist(games.map { $0.id == id ? game : $0 })
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func saveControls(_ profile: ControlProfile, visible: Bool, for id: UUID, layout: String? = nil, portrait: Bool? = nil) -> Bool {
        guard var game = games.first(where: { $0.id == id }) else { error = "Game no longer exists in the library."; return false }
        var checked = profile
        checked.constrain()
        let orientation = portrait.flatMap { game.separateOrientationControls == true ? ($0 ? ".portrait" : ".landscape") : nil }
        if layout != nil || orientation != nil {
            let name = (layout ?? "Default") + (orientation ?? "")
            var layouts = game.controlLayouts ?? [:]
            layouts[name] = checked
            game.controlLayouts = layouts
        } else {
            game.controlProfile = checked
        }
        game.showControls = visible
        do { try persist(games.map { $0.id == id ? game : $0 }); return true }
        catch { self.error = "Could not save controls: \(error.localizedDescription)"; return false }
    }

    func delete(_ game: Game) {
        guard !importing, pendingImport == nil, games.contains(where: { $0.id == game.id }) else { return }
        let staging = root.appendingPathComponent("delete-\(UUID().uuidString)")
        var moved: [(URL, URL)] = []
        do {
            guard manifestUsable else { throw PackError.invalid("Recover the library before removing games.") }
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            for (index, original) in [directory(game.id), saveURL(game), gameFilesURL(game), root.appendingPathComponent("Backups/\(game.id.uuidString)")].enumerated() where files.fileExists(atPath: original.path) {
                let staged = staging.appendingPathComponent(String(index))
                try files.moveItem(at: original, to: staged)
                moved.append((original, staged))
            }
            try persist(games.filter { $0.id != game.id })
        } catch {
            for (original, staged) in moved.reversed() { try? files.moveItem(at: staged, to: original) }
            self.error = "Could not remove the game: \(error.localizedDescription)"
            return
        }
        // The manifest backup must not resurrect a deliberately removed game.
        try? JSONEncoder().encode(games).write(to: manifestBackup, options: .atomic)
        DispatchQueue.global(qos: .utility).async { try? self.files.removeItem(at: staging) }
    }

    // Move files out of the way before committing metadata. A failed manifest
    // write puts them back; saves, backups, keys and settings are never moved.
    func offload(_ game: Game, removeCompanions: Bool = false) {
        guard !importing, pendingImport == nil, var current = games.first(where: { $0.id == game.id }) else { return }
        let staging = root.appendingPathComponent("offload-\(UUID().uuidString)")
        var moved: [(URL, URL)] = []
        do {
            guard manifestUsable else { throw PackError.invalid("Recover the library before offloading games.") }
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            try JSONEncoder().encode(OffloadPlan(game: game.id, companions: removeCompanions)).write(to: staging.appendingPathComponent("plan.json"), options: .atomic)
            let selected = removeCompanions ? [packURL(current), gameFilesURL(current)] : [packURL(current)]
            for (index, original) in selected.enumerated() where files.fileExists(atPath: original.path) {
                let target = staging.appendingPathComponent(String(index))
                try files.moveItem(at: original, to: target); moved.append((original, target))
            }
            current.offloaded = true
            try persist(games.map { $0.id == current.id ? current : $0 })
        } catch {
            for (original, target) in moved.reversed() { try? files.moveItem(at: target, to: original) }
            self.error = "Could not offload the game: \(error.localizedDescription)"; return
        }
        notice = "\(current.displayName) was offloaded. Saves, backups and settings are kept. Reinstall from its game page."
        DispatchQueue.global(qos: .utility).async { try? self.files.removeItem(at: staging) }
    }

    private func recoverOffloads() throws {
        for folder in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) where folder.lastPathComponent.hasPrefix("offload-") {
            guard let properties = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]), properties.isSymbolicLink != true,
                  let data = try? Data(contentsOf: folder.appendingPathComponent("plan.json")),
                  let plan = try? JSONDecoder().decode(OffloadPlan.self, from: data),
                  let game = games.first(where: { $0.id == plan.game }) else { continue }
            if !game.isOffloaded {
                let targets = plan.companions ? [packURL(game), gameFilesURL(game)] : [packURL(game)]
                for (index, target) in targets.enumerated() {
                    let staged = folder.appendingPathComponent(String(index))
                    if files.fileExists(atPath: staged.path) {
                        guard !files.fileExists(atPath: target.path) else { throw PackError.invalid("An interrupted offload has conflicting files. They were preserved for recovery.") }
                        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try files.moveItem(at: staged, to: target)
                    }
                }
            }
            DispatchQueue.global(qos: .utility).async { try? self.files.removeItem(at: folder) }
        }
    }

    func importPack(_ source: URL, companion: URL? = nil, replacing existing: Game? = nil, engineHint: UInt32? = nil) {
        guard !importing, pendingImport == nil else { return }
        guard manifestUsable else { error = "The library manifest needs recovery before importing."; return }
        importing = true
        let cancellation = ImportCancellationFlag()
        importCancellation = cancellation
        importStatus = "Opening game files…"
        let staging = root.appendingPathComponent("import-\(UUID().uuidString).pck")
        DispatchQueue.global(qos: .userInitiated).async {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let companionAccess = companion?.startAccessingSecurityScopedResource() ?? false
            defer { if companionAccess { companion?.stopAccessingSecurityScopedResource() } }
            let result: Result<(PackInfo, String?, Data?, ImportReceipt), Error> = Result {
                if let companion = companion, !companion.isFileURL || companion.pathExtension.lowercased() != "exe" { throw PackError.invalid("The companion must be the original EXE file.") }
                let sourceIsFolder = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                if !sourceIsFolder && ["rar", "7z"].contains(source.pathExtension.lowercased()) {
                    throw PackError.invalid("Extract this archive first. Import the folder with the game's EXE or PCK, or ZIP that folder.")
                }
                guard source.isFileURL, sourceIsFolder || PackageImport.extensions.contains(source.pathExtension.lowercased()) else { throw PackError.invalid("Choose a complete game folder, PCK, ZIP, APK, or embedded-PCK EXE.") }
                var coordinationError: NSError?
                var copyError: Error?
                var note: String?
                var prepared: PreparedGame?
                var selectedPack = source.lastPathComponent
                let storedKey = try existing.flatMap { try self.scriptKey($0) }
                var stageLabel = "Copying game files"
                var stageStarted = ProcessInfo.processInfo.systemUptime
                var lastProgress = -Double.infinity
                let progress: (String) -> Void = { message in
                    stageLabel = message.replacingOccurrences(of: "…", with: "")
                    stageStarted = ProcessInfo.processInfo.systemUptime
                    lastProgress = -.infinity
                    DispatchQueue.main.async {
                        if !cancellation.isStopped { self.importStatus = message; self.importFraction = nil }
                    }
                }
                let transfer: (UInt64, UInt64) -> Bool = { completed, total in
                    guard !cancellation.isStopped else { return false }
                    let now = ProcessInfo.processInfo.systemUptime
                    if total > 0 && (now - lastProgress >= 0.25 || completed == total) {
                        lastProgress = now
                        let rate = Double(completed) / max(0.25, now - stageStarted) / 1_000_000
                        let message = completed > 0 ? stageLabel + String(format: " · %.1f MB/s", rate) : stageLabel
                        DispatchQueue.main.async {
                            if !cancellation.isStopped {
                                self.importFraction = Double(completed) / Double(total)
                                self.importStatus = message
                            }
                        }
                    }
                    return true
                }
                NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
                    do {
                        let values = try readable.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
                        guard (values.isRegularFile == true || values.isDirectory == true), values.isSymbolicLink != true else { throw PackError.invalid("The selected item is not a regular file.") }
                        note = try PackageImport.prepare(readable, destination: staging, engineHint: engineHint, progress: progress, selected: { selectedPack = $0 }, transfer: transfer, preferLowStorage: UserDefaults.standard.bool(forKey: "hollowLowStorageImport"))
                        if cancellation.isStopped { return }
                        if companion == nil && source.pathExtension.lowercased() != "exe" {
                            prepared = try PackageImport.inspectPrepared(staging, source: readable, note: note, existingKey: storedKey, progress: progress)
                        }
                    } catch { copyError = error }
                }
                if let error = coordinationError { throw error }
                if let error = copyError { throw error }
                let installedFiles = try SafeFiles.catalog(GameFiles.staging(for: staging))
                let receipt = ImportReceipt(source: source.lastPathComponent, selected: selectedPack, companions: installedFiles.count,
                    companionBytes: installedFiles.reduce(0) { $0 + $1.bytes }, folders: Array(Set(installedFiles.compactMap { entry in
                        entry.name.firstIndex(of: "/").map { String(entry.name[..<$0]) }
                    }).sorted().prefix(24)), standalone: source.pathExtension.lowercased() == "pck" || source.pathExtension.lowercased() == "exe")
                let original = companion ?? (source.pathExtension.lowercased() == "exe" ? source : nil)
                if let original = original {
                    var recovered: (PackInfo, Data?)?
                    var recoveryError: Error?
                    var recoveryCoordination: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: original, options: [], error: &recoveryCoordination) { readable in
                        do {
                            let values = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw PackError.invalid("Choose a regular original EXE.") }
                            recovered = try ExecutableImport.recover(executable: readable, pack: staging, externalFiles: GameFiles.staging(for: staging))
                        } catch { recoveryError = error }
                    }
                    if let error = recoveryCoordination { throw error }
                    if let error = recoveryError { throw error }
                    guard let recovered = recovered else { throw PackError.invalid("Original executable could not be inspected.") }
                    if recovered.1 != nil { note = (note.map { $0 + " " } ?? "") + "Original runtime key recovered; encrypted directory/scripts validated. Game files are unchanged." }
                    return (recovered.0, note, recovered.1, receipt)
                }
                guard let imported = prepared else { throw PackError.invalid("The game could not be inspected. Try importing its original files again.") }
                return (imported.pack, imported.note, imported.key, receipt)
            }
            DispatchQueue.main.async {
                defer {
                    self.importing = false; self.importStatus = ""; self.importFraction = nil
                    self.importCancellation = nil; self.stoppingImport = false
                }
                if cancellation.isStopped {
                    try? self.files.removeItem(at: staging)
                    try? self.files.removeItem(at: PackageImport.stubURL(for: staging))
                    try? self.files.removeItem(at: GameFiles.staging(for: staging))
                    return
                }
                do {
                    let (info, note, key, receipt) = try result.get()
                    if let game = existing {
                        self.pendingImport = ImportCandidate(game: game, pack: info, note: note, staging: staging, key: key, receipt: receipt)
                        return
                    }
                    defer { try? self.files.removeItem(at: staging) }
                    try self.install(staging: staging, info: info, note: note, name: PackageImport.extensions.contains(source.pathExtension.lowercased()) ? source.deletingPathExtension().lastPathComponent : source.lastPathComponent, existing: nil, key: key, receipt: receipt)
                } catch { try? self.files.removeItem(at: staging); try? self.files.removeItem(at: GameFiles.staging(for: staging)); self.error = "Import failed: \(error.localizedDescription)" }
            }
        }
    }

    func stopImportTransfer() {
        guard let importCancellation else { return }
        importCancellation.stop()
        stoppingImport = true
        importStatus = "Cancelling import…"
    }

    private func install(staging: URL, info: PackInfo, note: String?, name: String, existing: Game?, key: Data?, receipt: ImportReceipt?, retained: Game? = nil) throws {
        defer { try? files.removeItem(at: GameFiles.staging(for: staging)) }
        var game: Game
        if let existing = existing {
            guard let current = games.first(where: { $0.id == existing.id }) else { throw PackError.invalid("The game was removed while importing.") }
            game = current
            if current.pack.major != info.major {
                game.runtime = "automatic"; game.renderer = "project"; game.launchArguments = nil
            }
        } else { game = Game(id: UUID(), name: name, pack: info) }
        game.pack = info
        game.installRevision = UUID()
        game.offloaded = nil
        game.importNote = note
        game.importReceipt = receipt
        try self.files.createDirectory(at: self.directory(game.id), withIntermediateDirectories: true)
        let destination = self.packURL(game)
        let backup = self.directory(game.id).appendingPathComponent("previous.pck")
        let previousKey = try existing.flatMap { try scriptKey($0) }
        let hadPack = self.files.fileExists(atPath: destination.path)
        if existing != nil && hadPack {
            // Atomic replacement leaves the old pack intact on a failed copy.
            if self.files.fileExists(atPath: backup.path) { try self.files.removeItem(at: backup) }
            _ = try self.files.replaceItemAt(destination, withItemAt: staging, backupItemName: "previous.pck", options: .withoutDeletingBackupItem)
        } else {
            try self.files.moveItem(at: staging, to: destination)
        }
        do {
            try storeKey(key, game: game)
            try GameFiles.merge(GameFiles.staging(for: staging), into: gameFilesURL(game)) {
                var updated = existing == nil ? self.games + [game] : self.games.map { $0.id == game.id ? game : $0 }
                if let retained = retained { updated.append(retained) }
                try self.persist(updated)
            }
        } catch {
            try? storeKey(previousKey, game: game)
            if existing != nil && hadPack, self.files.fileExists(atPath: backup.path) {
                _ = try? self.files.replaceItemAt(destination, withItemAt: backup)
            } else if existing == nil {
                try? self.files.removeItem(at: self.directory(game.id))
            } else {
                try? self.files.removeItem(at: destination)
            }
            throw error
        }
        try? self.files.removeItem(at: backup)
    }


    func cancelImport() {
        guard !importing else { return }
        if let pending = pendingImport { try? files.removeItem(at: pending.staging); try? files.removeItem(at: GameFiles.staging(for: pending.staging)) }
        pendingImport = nil
    }
    func confirmImport(backupSaves: Bool? = nil, retainPrevious: Bool = false) {
        guard !importing, let pending = pendingImport else { return }
        importing = true
        importStatus = "Backing up saves and replacing game…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> Game? in
                if let backupSaves = backupSaves {
                    if backupSaves { _ = try self.vault.backup(pending.game.id, label: "Automatic: before replacement") }
                } else {
                    _ = try self.vault.automaticBackup(pending.game.id, event: "replacement")
                }
                return retainPrevious ? try self.copyPreviousVersion(pending.game) : nil
            }
            DispatchQueue.main.async {
                defer { self.importing = false; self.importStatus = ""; self.pendingImport = nil; try? self.files.removeItem(at: pending.staging); try? self.files.removeItem(at: GameFiles.staging(for: pending.staging)) }
                do {
                    let retained = try result.get()
                    do {
                        try self.install(staging: pending.staging, info: pending.pack, note: pending.note, name: pending.game.name, existing: pending.game, key: pending.key, receipt: pending.receipt, retained: retained)
                    } catch {
                        if let retained = retained { self.removeUnlistedVersion(retained) }
                        throw error
                    }
                    if let retained = retained {
                        self.vault.setPolicy(retained.id, self.vault.policy(pending.game.id))
                        self.notice = "The previous version and its saves were kept as ‘\(retained.name)’."
                    }
                } catch { self.error = "Replacement failed: \(error.localizedDescription)" }
            }
        }
    }

    private func copyPreviousVersion(_ original: Game) throws -> Game {
        guard !original.isOffloaded else { throw PackError.invalid("Reinstall the game before keeping a previous version.") }
        var previous = Game(id: UUID(), name: String(original.displayName.prefix(95)) + " (Previous Version)", pack: original.pack)
        previous.runtime = original.runtime; previous.renderer = original.renderer; previous.orientation = original.orientation
        previous.controlProfile = original.controls; previous.showControls = original.showControls; previous.frameLimit = original.frameLimit
        previous.allowNativeFallback = original.allowNativeFallback; previous.spineRuntime = original.spineRuntime; previous.importReceipt = original.importReceipt
        previous.launchArguments = original.launchArguments
        previous.notes = original.notes; previous.savedCheats = original.savedCheats
        previous.importNote = "Preserved before replacing ‘\(original.displayName)’. This copy has independent saves."
        do {
            let companions = try SafeFiles.children(gameFilesURL(original)).reduce(UInt64(0)) { $0 + UInt64($1.2) }
            let saves = try SafeFiles.children(saveURL(original), excluding: SaveVault.excluded).reduce(UInt64(0)) { $0 + UInt64($1.2) }
            let actualPack = (try packURL(original).resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            try PackageImport.checkSpace(root.appendingPathComponent("version-copy"), bytes: UInt64(max(0, actualPack)) + companions + saves)
            try files.createDirectory(at: directory(previous.id), withIntermediateDirectories: false)
            try files.copyItem(at: packURL(original), to: packURL(previous))
            try storeKey(scriptKey(original), game: previous)
            _ = try SafeFiles.copyTree(gameFilesURL(original), to: gameFilesURL(previous))
            _ = try SafeFiles.copyTree(saveURL(original), to: saveURL(previous), excluding: SaveVault.excluded)
            return previous
        } catch {
            removeUnlistedVersion(previous)
            throw error
        }
    }

    private func removeUnlistedVersion(_ game: Game) {
        for path in [directory(game.id), gameFilesURL(game), saveURL(game)] { try? files.removeItem(at: path) }
    }

    @discardableResult
    func prepare(_ game: Game, backupBeforeLaunch: Bool = true) throws -> PackInfo {
        guard !game.isOffloaded, files.fileExists(atPath: packURL(game).path) else {
            throw PackError.invalid("The game data is not installed. Use Reinstall / Replace Game on this game's page. Your saves and settings are still available.")
        }
        // Reinspect the private copy immediately before native initialization.
        let info = try ExecutableImport.inspect(packURL(game), key: scriptKey(game), externalFiles: gameFilesURL(game))
        var checked = game
        checked.pack = info
        if let reason = RuntimeSelection.problem(for: checked) { throw PackError.invalid(reason) }
        try files.createDirectory(at: gameFilesURL(game), withIntermediateDirectories: true)
        let saveFolder = saveURL(game)
        guard (try? files.destinationOfSymbolicLink(atPath: saveFolder.path)) == nil else {
            throw PackError.invalid("The game's save folder is a symbolic link. Choose a regular save folder.")
        }
        try files.createDirectory(at: saveFolder, withIntermediateDirectories: true)
        if backupBeforeLaunch {
            do { _ = try vault.automaticBackup(game.id, event: "launch") }
            catch { throw LaunchPreparationError.backup(error.localizedDescription) }
        }
        return info
    }

    func checkFiles(_ game: Game) -> [GameFileCheck] {
        var checks: [GameFileCheck] = []
        guard !game.isOffloaded, files.fileExists(atPath: packURL(game).path) else {
            return [GameFileCheck(title: "Game data", status: "blocked", detail: "Not installed. Reinstall from the game page; your saves and settings can still be kept.")]
        }
        do {
            let info = try ExecutableImport.inspect(packURL(game), key: scriptKey(game), externalFiles: gameFilesURL(game))
            checks.append(GameFileCheck(title: "Pack structure", status: "pass", detail: "Godot \(info.version), \(info.fileCount) entries. The selected private pack passed inspection."))
            var checked = game; checked.pack = info
            if let reason = RuntimeSelection.problem(for: checked) { checks.append(GameFileCheck(title: "Runtime requirements", status: "blocked", detail: reason)) }
            else { checks.append(GameFileCheck(title: "Runtime requirements", status: "pass", detail: "The selected bundled engine can attempt this pack. Native game initialization and gameplay still need a launch test.")) }
        } catch { checks.append(GameFileCheck(title: "Game data", status: "blocked", detail: error.localizedDescription)) }
        do {
            let entries = try vault.browse(game.id)
            let links = entries.filter { $0.link }
            checks.append(GameFileCheck(title: "Saved files", status: links.isEmpty ? "pass" : "warning", detail: "\(entries.filter { !$0.link }.count) regular files; \(links.count) links. Binary formats are retained even when they cannot be edited."))
            if !links.isEmpty { checks.append(GameFileCheck(title: "Save links", status: "warning", detail: "Backups skip these links: " + links.prefix(8).map(\.name).joined(separator: ", ") + ". Whole-folder restore protects linked entries.")) }
        } catch { checks.append(GameFileCheck(title: "Save folder access", status: "warning", detail: error.localizedDescription)) }
        if vault.policy(game.id).beforeLaunch {
            do { _ = try SafeFiles.children(saveURL(game), excluding: SaveVault.excluded, skipLink: { _ in }); checks.append(GameFileCheck(title: "Pre-launch backup paths", status: "pass", detail: "Regular save files can be backed up. Free space and byte budget are checked when creating the backup.")) }
            catch { checks.append(GameFileCheck(title: "Pre-launch backup paths", status: "warning", detail: error.localizedDescription + " Launching once without this optional backup remains available.")) }
        } else { checks.append(GameFileCheck(title: "Pre-launch backup", status: "info", detail: "Disabled in this game's backup preferences. Manual backups remain available.")) }
        checks.append(GameFileCheck(title: "Companion assets", status: "info", detail: "Hollow preserves folders supplied with the game, but cannot infer every external asset the game's code may request. Import the complete download and use Game Files for extra assets."))
        return checks
    }

    func importGameFiles(_ source: URL, for game: Game, folder: Bool) {
        guard !importing, pendingImport == nil, !readOnly else { return }
        importing = true; importStatus = "Importing companion files…"
        DispatchQueue.global(qos: .userInitiated).async {
            let staging = self.root.appendingPathComponent("content-\(UUID().uuidString)")
            defer { try? self.files.removeItem(at: staging) }
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let result = Result {
                var coordinationError: NSError?, readError: Error?
                NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
                    do {
                        if folder {
                            guard GameFiles.safe(readable.lastPathComponent) else { throw PackError.invalid("Unsafe folder name.") }
                            _ = try SafeFiles.copyTree(readable, to: staging.appendingPathComponent(readable.lastPathComponent))
                        } else { try GameFiles.extract(readable, entries: PackageImport.entries(readable), prefix: "", to: staging) }
                        try GameFiles.merge(staging, into: self.gameFilesURL(game))
                    } catch { readError = error }
                }
                if let error = coordinationError { throw error }; if let error = readError { throw error }
            }
            DispatchQueue.main.async {
                self.importing = false; self.importStatus = ""
                switch result {
                case .success:
                    if var updated = self.games.first(where: { $0.id == game.id }), !(updated.mods ?? []).isEmpty {
                        updated.installRevision = UUID()
                        self.update(updated)
                    }
                    self.notice = "Game Files imported. Their original folder layout was kept."
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }

    var vault: SaveVault { SaveVault(root: root.appendingPathComponent("Backups"), saves: saves) }
    func scriptKey(_ game: Game) throws -> Data? {
        let url = directory(game.id).appendingPathComponent("script-key.bin")
        guard files.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == 32 else { throw PackError.invalid("The private script key needs reimporting from the original EXE.") }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        let data = try handle.read(upToCount: 33) ?? Data()
        guard data.count == 32 else { throw PackError.invalid("Invalid private script key length.") }
        return data
    }
    private func storeKey(_ key: Data?, game: Game) throws {
        let url = directory(game.id).appendingPathComponent("script-key.bin")
        if let key = key {
            guard key.count == 32 else { throw PackError.invalid("Invalid private script key length.") }
            #if os(iOS)
            try key.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try key.write(to: url, options: .atomic)
            #endif
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    }
    func journal(_ game: Game, status: String) {
        do {
            try JSONEncoder().encode(LaunchJournal(status: status, date: Date())).write(to: directory(game.id).appendingPathComponent("launch.json"), options: .atomic)
        } catch { self.error = "Could not record launch status: \(error.localizedDescription)" }
    }
    func previousLaunch(_ game: Game) -> LaunchJournal? {
        guard let data = try? Data(contentsOf: directory(game.id).appendingPathComponent("launch.json")) else { return nil }
        return try? JSONDecoder().decode(LaunchJournal.self, from: data)
    }
    func markPlayed(_ id: UUID, seconds: Double = 0, launchSettings: WorkingLaunchSettings? = nil) {
        guard var game = games.first(where: { $0.id == id }) else { return }
        game.lastPlayed = Date(); game.playedSeconds = (game.playedSeconds ?? 0) + max(0, seconds)
        if let launchSettings = launchSettings { game.lastWorkingLaunch = launchSettings }
        if launchSettings != nil { game.shaderCacheClearedAt = nil }
        update(game)
    }
}

struct LaunchJournal: Codable { let status: String; let date: Date }
struct WorkingLaunchSettings: Codable {
    let engine: UInt32
    let renderer: String
    let orientation: String
    let frameLimit: Int?

    init(_ game: Game) {
        engine = game.pack.major; renderer = game.renderer
        orientation = game.displayOrientation; frameLimit = game.frameLimit
    }
}
enum LaunchPreparationError: LocalizedError {
    case backup(String)
    var errorDescription: String? { if case .backup(let message) = self { return message }; return nil }
}
struct OffloadPlan: Codable { let game: UUID; let companions: Bool }
struct GameFileCheck: Identifiable { let title: String; let status: String; let detail: String; var id: String { title } }
struct ImportCandidate: Identifiable {
    let id = UUID()
    let game: Game
    let pack: PackInfo
    let note: String?
    let staging: URL
    let key: Data?
    let receipt: ImportReceipt?
}

struct ImportReceipt: Codable {
    let source: String
    let selected: String
    let companions: Int
    let companionBytes: Int64
    let folders: [String]
    let standalone: Bool
}

// Portable setup contains no pack, executable, encryption key or save file.
// Pins are optional and never applied/frozen automatically after import.
struct PortableGameSetup: Codable {
    var schema = 1
    let title: String
    let engineMajor: UInt32
    let packBytes: UInt64
    var controls: ControlProfile
    var showControls: Bool
    var renderer: String
    var orientation: String
    var frameLimit: Int
    var pins: [SavedCheat]
    init(game: Game, includePins: Bool) {
        title = game.displayName; engineMajor = game.pack.major; packBytes = game.pack.byteCount
        controls = game.controls; showControls = game.showControls; renderer = game.renderer
        orientation = game.displayOrientation; frameLimit = game.frameLimit ?? 0
        pins = includePins ? (game.savedCheats ?? []) : []
    }
    static func decode(_ data: Data) throws -> PortableGameSetup {
        guard data.count <= 1024 * 1024 else { throw PackError.invalid("Setup files must be at most 1 MB.") }
        var result = try JSONDecoder().decode(Self.self, from: data)
        guard result.schema == 1, [3, 4].contains(result.engineMajor), result.pins.count <= 1000,
              result.title.count <= 240 else { throw PackError.invalid("Unsupported or oversized game setup.") }
        result.controls.constrain()
        guard ["project", "gles2", "gles3", "mobile", "gl_compatibility"].contains(result.renderer),
              ["automatic", "portrait", "landscape"].contains(result.orientation), [0, 30, 60, 120].contains(result.frameLimit) else { throw PackError.invalid("This setup contains invalid launch settings.") }
        for pin in result.pins {
            guard pin.name.count <= 200, pin.label.count <= 4096, pin.value.count <= 512, ["int", "float", "bool", "string"].contains(pin.type) else { throw PackError.invalid("This setup contains an invalid pin.") }
        }
        return result
    }
    func applying(to original: Game, controls applyControls: Bool, launch: Bool, pins importPins: Bool, replacePins: Bool) throws -> Game {
        var game = original
        if applyControls { game.controlProfile = controls; game.showControls = showControls }
        if launch {
            guard engineMajor == original.pack.major else { throw PackError.invalid("Launch settings must match this game's engine family.") }
            let valid = engineMajor == 3 ? ["project", "gles2", "gles3"] : ["project", "mobile", "gl_compatibility"]
            guard valid.contains(renderer) else { throw PackError.invalid("The renderer does not match this engine family.") }
            game.renderer = renderer; game.orientation = orientation; game.frameLimit = frameLimit
        }
        if importPins {
            var selected = replacePins ? [] : (original.savedCheats ?? [])
            for var pin in pins where !selected.contains(where: { $0.label == pin.label && $0.type == pin.type }) {
                pin.id = UUID(); pin.monitored = false; selected.append(pin)
            }
            game.savedCheats = selected
        }
        return game
    }
}
