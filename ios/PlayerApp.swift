import SwiftUI
import UniformTypeIdentifiers

@main
struct GodotPlayerApp: App {
    @UIApplicationDelegateAdaptor(GDTApplicationDelegate.self) var appDelegate
    @StateObject private var library = GameLibrary()
    var body: some Scene {
        WindowGroup { PlayerRoot().environmentObject(library).accentColor(HollowStyle.accent) }
    }
}

struct GameSession: Identifiable {
    let id: UUID
    let controller: UIViewController
    let game: Game
    let aspectRatio: Double
    let safeLaunch: Bool
    var shaderWarmup = false
}

struct PlayerRoot: View {
    @EnvironmentObject var library: GameLibrary
    @State private var session: GameSession?
    @State private var picker = false
    @State private var replacement: Game?
    @State private var replacementBackup = true
    @State private var retainPrevious = false
    @State private var starting = false
    @State private var search = ""
    @State private var favoritesOnly = false
    @State private var importEngine = "automatic"
    @State private var sharedReport: URL?
    @State private var sharingReport = false
    @State private var layoutTarget: UUID?
    @State private var controllerTarget: Game?
    @State private var showingHelp = false
    @State private var quickSetupGame: Game?
    @State private var coverPhotoGame: Game?
    @State private var coverFileGame: Game?
    @State private var screenFitGame: Game?
    @State private var pickingCoverFile = false
    @State private var backupRetryGame: Game?
    @State private var backupRetryMessage = ""
    @State private var backupRetryClean = false
    @State private var showingBackupRetry = false
    @State private var syncRetry: Game?
    @State private var syncRetryMessage = ""
    @State private var showingSyncRetry = false
    @State private var reviewingSync: Game?
    @State private var showingGettingStarted = false
    @AppStorage("hollowOnboardingComplete") private var onboardingComplete = false
    @State private var confirmDeletion = false
    @State private var pendingDeletion: [Game] = []
    @State private var collection = ""
    @AppStorage("hollowLibrarySort") private var sortOrder = LibrarySort.recent.rawValue
    @Environment(\.scenePhase) private var phase

    private var visibleGames: [Game] {
        LibraryQuery.games(library.games, search: search, collection: collection, favoritesOnly: favoritesOnly,
                           sort: LibrarySort(rawValue: sortOrder) ?? .recent)
    }
    private var busy: Bool { starting || library.importing }
    private func importGame() {
        replacement = nil; layoutTarget = nil; picker = true
    }
    private func clearFilters() { search = ""; collection = ""; favoritesOnly = false }

    var body: some View {
        Group {
            if let session = session {
                GameScreen(session: session)
            } else {
                libraryScreen
            }
        }
        .sheet(isPresented: $showingHelp) { HollowHelp() }
        .sheet(item: $quickSetupGame) { game in QuickGameSetup(game: game) }
        .sheet(item: $screenFitGame) { game in
            ScreenFitEditor(initial: game.displayFit, aspect: 16.0 / 9.0, portrait: game.displayOrientation == "portrait") {
                library.saveScreenFit($0, for: game.id)
            }
        }
        .sheet(item: $reviewingSync) { game in SaveSyncPanel(game: game, vault: library.vault) }
        .confirmationDialog("Save sync needs attention", isPresented: $showingSyncRetry, titleVisibility: .visible) {
            Button("Review Save Sync") { reviewingSync = syncRetry; syncRetry = nil }
            Button("Play With Local Saves") {
                if let game = syncRetry { syncRetry = nil; play(game, skipSync: true) }
            }
            Button("Cancel", role: .cancel) { syncRetry = nil }
        } message: { Text(syncRetryMessage) }
        .sheet(item: $coverPhotoGame) { game in
            CoverPhotoPicker { data in
                coverPhotoGame = nil
                if let data { saveCover(data, for: game) }
            }
        }
        .background(Color.clear.fileImporter(isPresented: $pickingCoverFile, allowedContentTypes: [.image]) { result in
            guard let game = coverFileGame else { return }
            coverFileGame = nil
            switch result {
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? .max) <= 24 * 1024 * 1024 else {
                        throw PackError.invalid("Choose a regular image file up to 24 MB.")
                    }
                    saveCover(try Data(contentsOf: url), for: game)
                } catch { library.error = error.localizedDescription }
            case .failure(let error):
                if !ImportCancellation.contains(error) { library.error = error.localizedDescription }
            }
        })
        .sheet(isPresented: $showingGettingStarted, onDismiss: { onboardingComplete = true }) { HollowGettingStarted() }
        .onAppear { if !onboardingComplete && library.games.isEmpty { showingGettingStarted = true } }
        .confirmationDialog(pendingDeletion.count == 1 ? "Delete \(pendingDeletion.first?.displayName ?? "game")?" : "Delete these games?", isPresented: $confirmDeletion, titleVisibility: .visible) {
            Button("Delete \(pendingDeletion.count == 1 ? "Game" : "Games")", role: .destructive) {
                let selected = pendingDeletion; pendingDeletion = []
                for game in selected { library.delete(game) }
            }
            Button("Cancel", role: .cancel) { pendingDeletion = [] }
        } message: {
            Text("This removes the imported game, its saves and backups. Export saves from the game page first if you want to keep your progress. The original download is kept.")
        }
        .onChange(of: library.importing) { importing in UIApplication.shared.isIdleTimerDisabled = importing && phase == .active }
        .onChange(of: library.games.count) { _ in
            if !collection.isEmpty && !LibraryQuery.collections(library.games).contains(collection) { collection = "" }
        }
        .onChange(of: phase) { value in if session == nil { UIApplication.shared.isIdleTimerDisabled = library.importing && value == .active } }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data, .zip, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                let target = layoutTarget, replacingGame = replacement
                layoutTarget = nil; replacement = nil
                guard let url = urls.first else { return }
                if let id = target {
                    guard urls.count == 1 else { library.error = "Choose one layout JSON."; return }
                    let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 256 * 1024 else { throw PackError.invalid("Choose a regular layout JSON file up to 256 KB.") }
                        let input = try FileHandle(forReadingFrom: url); defer { try? input.close() }
                        let data = try input.read(upToCount: 256 * 1024 + 1) ?? Data()
                        guard data.count <= 256 * 1024 else { throw PackError.invalid("Layout JSON exceeds 256 KB.") }
                        var profile = try JSONDecoder().decode(ControlProfile.self, from: data); profile.constrain()
                        _ = library.saveControls(profile, visible: true, for: id)
                    } catch { library.error = error.localizedDescription }
                } else if urls.count == 1 { library.importPack(url, replacing: replacingGame, engineHint: UInt32(importEngine)) }
                else if urls.count == 2, let pack = urls.first(where: { $0.pathExtension.lowercased() == "pck" }), let exe = urls.first(where: { $0.pathExtension.lowercased() == "exe" }) {
                    library.importPack(pack, companion: exe, replacing: replacingGame, engineHint: UInt32(importEngine))
                } else { library.error = "Choose one game archive, or select its original EXE and PCK together for encrypted Godot 3 or 4 games." }
            case .failure(let error): layoutTarget = nil; replacement = nil; if !ImportCancellation.contains(error) { library.error = error.localizedDescription }
            }
        }
        .sheet(item:$controllerTarget) { game in
            ControllerEditor(profile:game.controls.controller ?? ControllerProfile(),onSave:{ controller in
                var profile=(library.games.first { $0.id == game.id } ?? game).controls
                profile.controller=controller
                _ = library.saveControls(profile,visible:game.showControls,for:game.id)
            })
        }
        .onOpenURL { url in
            if session == nil { library.importPack(url) }
            else { library.error = "Close the app from the app switcher and reopen it before importing another game." }
        }
        .sheet(isPresented: $sharingReport, onDismiss: { if let file = sharedReport { try? FileManager.default.removeItem(at: file) }; sharedReport = nil }) { if let file = sharedReport { ShareFiles(items: [file]) } }
        .sheet(item: Binding(get: { library.pendingImport }, set: { _ in library.cancelImport() })) { candidate in
            NavigationView {
                Form {
                    Text("\(candidate.game.isOffloaded ? "Reinstall" : "Replace") \(candidate.game.name)?").font(.headline)
                    Text("Engine metadata: \(candidate.game.pack.version) -> \(candidate.pack.version)")
                    Text("Files: \(candidate.game.pack.fileCount) -> \(candidate.pack.fileCount)")
                    Text("Size: \(ByteCountFormatter.string(fromByteCount: Int64(clamping: candidate.game.pack.byteCount), countStyle: .file)) -> \(ByteCountFormatter.string(fromByteCount: Int64(clamping: candidate.pack.byteCount), countStyle: .file))")
                    Text("Native descriptors: \((candidate.pack.nativeFiles ?? []).joined(separator: ", "))").font(.caption)
                    if let note = candidate.note { Text(note).font(.caption) }
                    Text("Saves and control layouts keep their identity. The old and incoming game temporarily coexist while importing.")
                    Toggle("Back up saves before replacement", isOn: $replacementBackup)
                    if !candidate.game.isOffloaded {
                        Toggle("Keep previous version as a separate game", isOn: $retainPrevious)
                        Text("Copies the previous pack, original companion files and current saves before updating. The copy can be opened independently and uses additional storage.").font(.caption)
                    }
                    Text("Automatic-backup limits are configured on the game page under Saves & Backups. New versions may use an incompatible save format.").font(.caption)
                    if candidate.game.pack.major != candidate.pack.major { Text("The engine family changed. Runtime and renderer overrides will reset to automatic/project defaults.").foregroundColor(.orange) }
                    Button(library.importing ? "Replacing..." : (replacementBackup ? "Back Up & Replace" : "Replace Game")) {
                        library.confirmImport(backupSaves: replacementBackup, retainPrevious: retainPrevious && !candidate.game.isOffloaded)
                    }.disabled(library.importing)
                    Button("Cancel") { library.cancelImport() }.disabled(library.importing)
                }.navigationTitle("Review Game Update")
            }.navigationViewStyle(StackNavigationViewStyle()).interactiveDismissDisabled(library.importing)
                .onAppear { replacementBackup = library.vault.policy(candidate.game.id).beforeReplacement; retainPrevious = false }
        }
        .alert(isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            let message = library.error ?? "Please try again."
            return Alert(title: Text("Hollow couldn't finish that"), message: Text(message), primaryButton: .default(Text("Copy Details")) { UIPasteboard.general.string = message }, secondaryButton: .cancel(Text("Close")))
        }
    }

    private var libraryScreen: some View {
        NavigationView {
            List {
                Section {
                    HollowWelcome(count: library.games.count).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if let notice = library.notice {
                    Section {
                        Label(notice, systemImage: "info.circle").font(.subheadline)
                        Button("Dismiss") { library.notice = nil }
                    }
                }
                if library.readOnly {
                    Section { Label("Library changes are disabled to protect your files. Keep the app installed and preserve its files before troubleshooting.", systemImage: "exclamationmark.shield").font(.subheadline) }
                }
                if !library.games.isEmpty {
                    Section {
                        Toggle(isOn: $favoritesOnly) { Label("Favorites", systemImage: "star") }
                        HStack {
                            Picker("Sort", selection: $sortOrder) {
                                ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                            }
                        }
                        if !LibraryQuery.collections(library.games).isEmpty {
                            Picker("Collection", selection: $collection) {
                                Text("All games").tag("")
                                ForEach(LibraryQuery.collections(library.games), id: \.self) { Text($0).tag($0) }
                            }
                        }
                    }
                }
                Section(header: Text(visibleGames.isEmpty ? "" : "Your games")) {
                    if visibleGames.isEmpty {
                        HollowEmptyState(filtered: !library.games.isEmpty) {
                            if library.games.isEmpty { importGame() } else { clearFilters() }
                        }.disabled(busy || library.readOnly)
                    }
                    ForEach(visibleGames) { game in
                        NavigationLink(destination: HollowDestination { self.details(game) }) { HollowGameRow(game: game) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { pendingDeletion = [game]; confirmDeletion = true } label: { Label("Delete", systemImage: "trash") }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button { var value = game; value.favorite = game.favorite != true; library.update(value) } label: {
                                    Label(game.favorite == true ? "Unfavorite" : "Favorite", systemImage: game.favorite == true ? "star.slash" : "star")
                                }.tint(HollowStyle.brand)
                            }
                    }.onDelete { offsets in
                        pendingDeletion = offsets.map { visibleGames[$0] }; confirmDeletion = true
                    }
                }
                Section {
                    NavigationLink("Library Storage", destination: HollowDestination { LibraryStorageView() })
                    NavigationLink("Library Backup & Restore", destination: HollowDestination { LibraryBackupView() })
                    Button { showingHelp = true } label: { Label("Settings & Help", systemImage: "gearshape") }
                } footer: {
                    Text("PCK · ZIP · APK · EXE · Game folder. To switch games, close Hollow from the app switcher and reopen it.")
                }
            }.listStyle(InsetGroupedListStyle())
            .searchable(text: $search, prompt: "Games or collections")
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showingHelp = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings, help and app information")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button("Import & Getting Started Help") { showingGettingStarted = true }
                        Button(action: importGame) { Label("Import Game", systemImage: "plus") }
                        Picker("APK engine hint", selection: $importEngine) {
                            Text("Detect automatically").tag("automatic")
                            Text("Godot 3 assets").tag("3")
                            Text("Godot 4 assets").tag("4")
                        }
                    } label: { Label("Import", systemImage: "plus") }.disabled(busy || library.readOnly)
                }
            }
            .overlay(alignment: .bottom) {
                if busy {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(starting ? "Preparing your game…" : library.importStatus).font(.subheadline.bold())
                            if let fraction = library.importFraction {
                                ProgressView(value: fraction)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                        if library.importing && !starting {
                            Button("Cancel", action: library.stopImportTransfer).disabled(!library.canCancelGameImport)
                        }
                    }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial).cornerRadius(16).padding()
                        .accessibilityElement(children: .combine)
                }
            }
            .disabled(starting)
        }.navigationViewStyle(StackNavigationViewStyle()).accentColor(HollowStyle.accent)
        .confirmationDialog("Save backup could not finish", isPresented: $showingBackupRetry, titleVisibility: .visible) {
            Button("Launch Once Without This Backup") {
                if let game = backupRetryGame { backupRetryGame = nil; play(game, skipBackup: true, clean: backupRetryClean) }
            }
            Button("Cancel", role: .cancel) { backupRetryGame = nil }
        } message: { Text(backupRetryMessage + "\n\nYour files were kept. Continuing skips only this optional backup; game validation still runs. Existing backups and your backup preferences are unchanged.") }
    }

    private func details(_ original: Game) -> some View {
        let game = library.games.first { $0.id == original.id } ?? original
        return Form {
            Section {
                HollowGameRow(game: game)
                Button {
                    if game.isOffloaded { replacement = game; layoutTarget = nil; picker = true } else { play(game) }
                } label: { Label(game.isOffloaded ? "Reinstall Game" : (starting ? "Preparing…" : "Play Game"), systemImage: game.isOffloaded ? "square.and.arrow.down" : "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }
                    .buttonStyle(.borderedProminent).tint(HollowStyle.brand)
                    .disabled(busy || (!game.isOffloaded && RuntimeSelection.problem(for: game) != nil))
                if game.isOffloaded { Text("Game data was removed to free space. Reinstall the original game here to keep using the same saves, controls and pins.").font(.caption) }
            }
            Section(header: Text("Your game")) {
                Menu {
                    Button("Choose from Photos…") { coverPhotoGame = game }
                    Button("Choose from Files…") { coverFileGame = game; pickingCoverFile = true }
                    if FileManager.default.fileExists(atPath: GameCover.custom(library.directory(game.id)).path) {
                        Button("Use Game Icon", role: .destructive) {
                            let file = GameCover.custom(library.directory(game.id))
                            do {
                                try FileManager.default.removeItem(at: file)
                                GameCover.cache.removeObject(forKey: file.path as NSString)
                                var updated = library.games.first { $0.id == game.id } ?? game
                                updated.coverRevision = UUID()
                                library.update(updated)
                            } catch { library.error = error.localizedDescription }
                        }
                    }
                } label: { Label("Cover Art", systemImage: "photo") }
                TextField("Name", text: field(game, \.name)).accessibilityLabel("Game name")
                Toggle("Favorite", isOn: Binding(get: { game.favorite == true }, set: { value in var copy = game; copy.favorite = value; library.update(copy) }))
                TextField("Collection", text: Binding(get: { game.collection ?? "" }, set: { value in var copy = game; copy.collection = String(value.prefix(60)); library.update(copy) }))
                TextField("Your notes", text: Binding(get: { game.notes ?? "" }, set: { value in var copy = game; copy.notes = String(value.prefix(2000)); library.update(copy) }))
                Text("Detected engine: \(game.pack.version)")
                Text("Pack format: \(game.pack.format) · \(game.pack.fileCount) files")
                if let versions = game.pack.scriptVersions {
                    Text("Compiled scripts: \(versions.map { String($0) }.joined(separator: ", "))").font(.caption)
                }
                Text("Size: \(ByteCountFormatter.string(fromByteCount: Int64(clamping: game.pack.byteCount), countStyle: .file))")
                if let note = game.importNote { Text(note).font(.caption).foregroundColor(.secondary) }
                if let receipt = game.importReceipt {
                    NavigationLink("Import Receipt", destination: HollowDestination { ImportReceiptView(game: game, receipt: receipt) })
                }
                if let played = game.lastPlayed { Text("Last played: \(DateFormatter.localizedString(from: played, dateStyle: .medium, timeStyle: .short))").font(.caption) }
            }
            Section(header: Text("Launch & Compatibility")) {
                NavigationLink("Check Installed Game & Save Files", destination: HollowDestination { GameFileCheckView(game: game) })
                if let journal = library.previousLaunch(game), ["starting", "running", "failed"].contains(journal.status) {
                    Text(journal.status == "starting" || journal.status == "failed" ? "The previous launch did not finish. Try Safe Launch and export a support report." : "The previous session ended without a recorded background transition. It may have been closed or interrupted.").font(.caption).foregroundColor(.orange)
                }
                if let working = game.lastWorkingLaunch, working.engine == game.pack.major,
                   working.renderer != game.renderer || working.orientation != game.displayOrientation || working.frameLimit != game.frameLimit {
                    Button("Try Last Working Display Settings") {
                        var retry = game
                        retry.renderer = working.renderer; retry.orientation = working.orientation; retry.frameLimit = working.frameLimit
                        play(retry)
                    }.disabled(busy || game.isOffloaded || RuntimeSelection.problem(for: game) != nil)
                }
                Text(RuntimeSelection.problem(for: game) ?? "Candidate for Godot \(game.pack.major == 3 ? "3.6.3" : "4.7.2"). Execution compatibility is checked by the engine.")
                if game.pack.usesOfflineSteam {
                    Label("Offline Steam compatibility · single-player", systemImage: "person")
                    Text("Steam multiplayer, achievements and online leaderboards are unavailable. Choose the game's single-player mode.").font(.caption)
                }
                if game.pack.major == 4 {
                    NavigationLink("Game Launch Arguments", destination: HollowDestination { GameLaunchArguments(game: game) })
                }
                if let nativeFiles = game.pack.nativeFiles, !nativeFiles.isEmpty {
                    Text("Native descriptors in this pack: \(nativeFiles.joined(separator: ", "))").font(.caption)
                    if nativeFiles.contains(where: PackInfo.isWindowsSteamAPI) {
                        Text("Hollow skips the Windows Steam API library on iOS.").font(.caption).foregroundColor(.secondary)
                    }
                    if game.pack.major == 4 && nativeFiles.contains(where: { $0.lowercased().hasSuffix("/limboai.gdextension") }) {
                        Text("LimboAI is built into this player. The pack's external library is not loaded.").font(.caption).foregroundColor(.secondary)
                    }
                    if !RuntimeSelection.unbundledNativeFiles(for: game).isEmpty {
                    Toggle("Try without native extensions", isOn: Binding(get: {
                        (library.games.first { $0.id == game.id } ?? game).allowNativeFallback == true
                    }, set: { value in
                        var updated = library.games.first { $0.id == game.id } ?? game
                        updated.allowNativeFallback = value
                        library.update(updated)
                    }))
                    Text("The original pack stays unchanged. Optional features such as WebRTC multiplayer may be unavailable; required native classes can prevent launch.").font(.caption)
                    }
                }
                Button("Reinstall / Replace Game (keep progress)") { layoutTarget = nil; replacement = game; picker = true }.disabled(library.importing)
                Button("Safe Launch") {
                    var safe = game; safe.renderer = game.pack.major == 3 ? "gles2" : "gl_compatibility"; safe.showControls = false; safe.frameLimit = 30; var controls = safe.controls; controls.controller?.enabled = false; controls.mouseEnabled = false; safe.controlProfile = controls
                    play(safe, clean: true)
                }.disabled(starting || library.importing || game.isOffloaded || RuntimeSelection.problem(for: game) != nil)
                Text("Safe Launch uses OpenGL, a 30 FPS cap and the original companion files, with virtual controls and controller remapping disabled for the session.").font(.caption)
                if game.pack.major == 4 && !game.isOffloaded {
                    ShaderCacheControls(game: game).disabled(busy)
                    if game.renderer == "mobile" {
                        Button { play(game, shaderWarmup: true) } label: { Label("Warm Shader Cache", systemImage: "flame") }
                            .disabled(busy || RuntimeSelection.problem(for: game) != nil)
                        Text("Play the scenes you want to warm. The HUD shows graphics pipeline activity during this session.").font(.caption).foregroundColor(.secondary)
                    }
                }
                ExtensionDiagnosticRow(log: library.saveURL(game).appendingPathComponent("player.log"),
                                       nativeDescriptors: game.pack.nativeFiles ?? [], engine: game.pack.major)
            }
            Section(header: Text("Saves & support")) {
                NavigationLink("Game Files & Companion Folders", destination: HollowDestination { GameFilesManager(game: game) })
                NavigationLink("Mods & Map Packs", destination: HollowDestination { GameModsView(game: game) })
                NavigationLink("Saves, Backups & Transfers", destination: HollowDestination { SaveManager(game: game) })
                NavigationLink("Storage, Offload & Shader Cache", destination: HollowDestination { StorageManager(game: game) })
                Button("Export Support Report") {
                    do { sharedReport = try SupportReport.export(game: game, library: library); sharingReport = true }
                    catch { library.error = error.localizedDescription }
                }
                Text("Play time: \(Int((game.playedSeconds ?? 0) / 60)) minutes").font(.caption)
            }
            Section(header: Text("Control layouts")) {
                NavigationLink("Portable Setup: Controls, Pins & Launch Settings", destination: HollowDestination { SetupTransfer(game: game) })
                Button { quickSetupGame = game } label: { Label("Quick Game Setup", systemImage: "wand.and.stars") }
                Button("Controller Bindings & Stick Mouse") { controllerTarget=game }
                Menu("Apply a Preset") {
                    ForEach(ControlProfile.presetNames, id: \.self) { name in
                        Button(name) { _ = library.saveControls(.preset(name), visible: true, for: game.id) }
                    }
                }
                Button("Import Layout JSON") { layoutTarget = game.id; picker = true }
                Button("Share Layout JSON") {
                    do {
                        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Hollow-layout-\(UUID().uuidString).json")
                        try JSONEncoder().encode(game.controls).write(to: file, options: .atomic)
                        sharedReport = file; sharingReport = true
                    } catch { library.error = error.localizedDescription }
                }
                Slider(value: profileField(game, \.opacity, fallback: 0.85), in: 0.2...1).accessibilityLabel("Control opacity")
                Text("Control opacity: \(Int((game.controls.opacity ?? 0.85) * 100))%").font(.caption)
                Toggle("High contrast borders", isOn: profileField(game, \.highContrast, fallback: false))
                Picker("Touch haptics", selection: profileField(game, \.hapticStyle, fallback: game.controls.effectiveHapticStyle)) {
                    Text("Off").tag("off")
                    Text("Light").tag("light")
                    Text("Medium").tag("medium")
                    Text("Rigid").tag("rigid")
                }
                Toggle("Separate portrait and landscape layouts", isOn: gameOption(game, \.separateOrientationControls, default: false))
            }
            Section(header: Text("Launch settings")) {
                Picker("Runtime override", selection: field(game, \.runtime)) {
                    Text("Automatic").tag("automatic")
                    Text("Godot 4.7.2").tag("godot4")
                    Text("Godot 3.6.3").tag("godot3")
                }
                Picker("Renderer", selection: field(game, \.renderer)) {
                    Text("Project default").tag("project")
                    if game.pack.major == 3 {
                        Text("OpenGL ES 2").tag("gles2")
                        Text("OpenGL ES 3").tag("gles3")
                    } else {
                        Text("Mobile / Metal").tag("mobile")
                        Text("Compatibility / OpenGL").tag("gl_compatibility")
                    }
                }
                if let suggestion = game.rendererSuggestion(lastLaunchStatus: library.previousLaunch(game)?.status) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Renderer suggestion", systemImage: "speedometer").font(.subheadline.weight(.semibold))
                        Text(suggestion.reason).font(.caption).foregroundColor(.secondary)
                        Button(suggestion.renderer == "mobile" ? "Switch to Mobile" : "Switch to OpenGL") {
                            var updated = library.games.first { $0.id == game.id } ?? game
                            updated.renderer = suggestion.renderer
                            library.update(updated)
                        }.buttonStyle(.bordered).tint(HollowStyle.brand)
                    }.padding(.vertical, 4)
                }
                if game.pack.major == 4 {
                    Picker("Spine runtime", selection: Binding(get: { game.spineRuntime ?? "auto" }, set: { value in
                        var updated = library.games.first { $0.id == game.id } ?? game
                        updated.spineRuntime = value == "auto" ? nil : value
                        library.update(updated)
                    })) {
                        Text("Automatic").tag("auto")
                        Text("4.2").tag("4.2")
                        Text("4.3").tag("4.3")
                        Text("Off").tag("none")
                    }
                    Toggle("Match asset paths ignoring case on a miss", isOn: gameOption(game, \.ignorePackPathCase, default: false))
                    let scaling = gameOption(game, \.scale3D, default: 1)
                    Toggle("Override 3D resolution", isOn: Binding(get: { game.scale3D != nil }, set: { enabled in
                        var update = library.games.first { $0.id == game.id } ?? game
                        update.scale3D = enabled ? 0.85 : nil
                        library.update(update)
                    }))
                    if game.scale3D != nil {
                        Slider(value: scaling, in: 0.5...1, step: 0.05).accessibilityLabel("3D resolution scale")
                        Text("3D resolution \(Int(scaling.wrappedValue * 100))%").font(.caption)
                        Picker("Upscaling", selection: gameOption(game, \.upscaler, default: 0)) {
                            Text("Bilinear").tag(0)
                            Text("MetalFX Spatial (Mobile)").tag(3)
                        }
                    }
                }
                Picker("Frame cap", selection: Binding(get: { game.frameLimit ?? 0 }, set: { value in var copy = game; copy.frameLimit = value; library.update(copy) })) {
                    Text("Game default").tag(0); Text("Battery - 30 FPS").tag(30); Text("Balanced - 60 FPS").tag(60); Text("120 FPS").tag(120)
                }
            }
            Section(header: Text("Display")) {
                Button { screenFitGame = game } label: {
                    Label("Screen Fit", systemImage: "rectangle.inset.filled")
                }.disabled(busy || library.readOnly)
                Picker("Orientation", selection: Binding(get: {
                    (library.games.first { $0.id == game.id } ?? game).displayOrientation
                }, set: { value in
                    var updated = library.games.first { $0.id == game.id } ?? game
                    updated.orientation = value
                    library.update(updated)
                })) {
                    Text("Rotate automatically").tag("automatic")
                    Text("Portrait · Fit").tag("portrait")
                    Text("Landscape").tag("landscape")
                }
                Text("Change safe area, game size, or aspect ratio in Screen Fit. You can also open it from the in-game ⋯ menu.").font(.caption)
            }
            Section(header: Text("During Play")) {
                Slider(value: gameOption(game, \.audioPercent, default: 100), in: 0...100, step: 5).accessibilityLabel("Game volume")
                Text("Game volume \(Int(game.audioPercent ?? 100))%").font(.caption)
                Picker("Other apps’ audio", selection: Binding(get: { game.mixAudio.map { $0 ? "mix" : "exclusive" } ?? "default" }, set: { mode in
                    var update = library.games.first { $0.id == game.id } ?? game
                    update.mixAudio = mode == "default" ? nil : mode == "mix"
                    library.update(update)
                })) {
                    Text("Game default").tag("default")
                    Text("Mix with other apps").tag("mix")
                    Text("Exclusive").tag("exclusive")
                }
                Toggle("Battery saver in Low Power Mode or high heat", isOn: gameOption(game, \.batterySaver, default: false))
                if game.pack.major == 4 && game.batterySaver == true {
                    Toggle("Reduce 3D resolution in Battery Saver", isOn: gameOption(game, \.batteryScale3D, default: false))
                }
                Toggle("Show memory warnings", isOn: gameOption(game, \.pressureWarning, default: false))
                Toggle("Floating speed control", isOn: gameOption(game, \.speedPill, default: false))
                if game.pack.major == 4 { Toggle("Show frame spikes and graphics pipeline activity", isOn: gameOption(game, \.frameSpikeHUD, default: false)) }
            }
            Section(header: Text("Controls & Diagnostics")) {
                Toggle("Virtual controls", isOn: field(game, \.showControls))
                Picker("Reset layout directions", selection: field(game, \.directionKeys)) {
                    Text("Arrow keys").tag("arrows")
                    Text("WASD").tag("wasd")
                }
                TextField("Extra keys for reset layout", text: field(game, \.extraKeys))
                Text("While playing, tap the small ⋯ button for mouse settings and Edit Controls. Drag ⋯ if it covers a game button. The menu starts closed, and layouts save separately for each game.").font(.caption)
                Text("Diagnostic log: Files → Godot Hollow Launcher → GodotPlayerSaves → \(game.id.uuidString) → player.log").font(.caption)
            }
            Section(header: Text("Bundled compatibility components")) {
                Text("Godot 3.6.3 / 4.7.2; Spine (version selected during build); LimboAI 1.8.1 in Godot 4; compiled-script reader v100/v101.").font(.caption)
                Text("Compatible Godot 4 C# assemblies run through the bundled managed interpreter. Godot 3 C#, required Android plugins and other unbundled native components are not supported.").font(.caption).foregroundColor(.secondary)
            }
            Section {
                Button(role: .destructive) { pendingDeletion = [game]; confirmDeletion = true } label: { Label("Delete Game", systemImage: "trash") }.disabled(busy || library.readOnly)
            }
        }.navigationTitle(game.displayName)
    }

    private func field<Value>(_ game: Game, _ path: WritableKeyPath<Game, Value>) -> Binding<Value> {
        Binding(get: { (library.games.first { $0.id == game.id } ?? game)[keyPath: path] }, set: { value in
            var updated = library.games.first { $0.id == game.id } ?? game
            updated[keyPath: path] = value
            library.update(updated)
        })
    }
    private func profileField<Value>(_ game: Game, _ path: WritableKeyPath<ControlProfile, Value?>, fallback: Value) -> Binding<Value> {
        Binding(get: { (library.games.first { $0.id == game.id } ?? game).controls[keyPath: path] ?? fallback }, set: { value in
            var profile = (library.games.first { $0.id == game.id } ?? game).controls
            profile[keyPath: path] = value; _ = library.saveControls(profile, visible: (library.games.first { $0.id == game.id } ?? game).showControls, for: game.id)
        })
    }
    private func gameOption<Value>(_ game: Game, _ path: WritableKeyPath<Game, Value?>, default fallback: Value) -> Binding<Value> {
        Binding(get: { (library.games.first { $0.id == game.id } ?? game)[keyPath: path] ?? fallback }, set: { value in
            var updated = library.games.first { $0.id == game.id } ?? game
            updated[keyPath: path] = value
            library.update(updated)
        })
    }
    private func saveCover(_ data: Data, for game: Game) {
        guard !library.readOnly else { return }
        let directory = library.directory(game.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try GameCover.write(data, directory: directory) }
            DispatchQueue.main.async {
                do {
                    try result.get()
                    guard var updated = library.games.first(where: { $0.id == game.id }) else { return }
                    updated.coverRevision = UUID()
                    library.update(updated)
                } catch { library.error = error.localizedDescription }
            }
        }
    }

    private func play(_ game: Game, skipBackup: Bool = false, clean: Bool = false, skipSync: Bool = false, shaderWarmup: Bool = false) {
        guard !busy, !library.readOnly else { return }
        starting = true
        // Validate the directory off the UI thread before starting Godot on main.
        DispatchQueue.global(qos: .userInitiated).async {
            if !clean, !skipSync, !skipBackup, let issue = SaveSync.beforePlay(game.id, vault: library.vault) {
                DispatchQueue.main.async {
                    starting = false
                    syncRetry = game
                    syncRetryMessage = issue
                    showingSyncRetry = true
                }
                return
            }
            let result = Result {
                let arguments = game.pack.major == 4 ? try game.checkedLaunchArguments() : []
                let info = try library.prepare(game, backupBeforeLaunch: !skipBackup)
                let content = try GameMods.launchFolder(for: game, library: library, clean: clean)
                return (content, info, arguments)
            }
            DispatchQueue.main.async {
                defer { starting = false }
                do {
                    let (content, info, arguments) = try result.get()
                    library.journal(game, status: "starting")
                    guard PlayerRuntime.configureScriptKey(try library.scriptKey(game)) else { throw PackError.invalid("Close the app from the app switcher and reopen it before retrying a launch or starting another game.") }
                    PlayerRuntime.configureController(game.controls.controller?.enabled == true)
                    setenv("HOLLOW_IGNORE_PACK_PATH_CASE", game.ignorePackPathCase == true && info.major == 4 ? "1" : "0", 1)
                    setenv("HOLLOW_SPINE_VERSION", info.major == 4 ? (game.spineRuntime ?? "auto") : "none", 1)
                    let started: UIViewController? = try PlayerRuntime.startPack(
                        library.packURL(game).path, savePath: library.saveURL(game).path, contentPath: content.path,
                        offlineSteam: info.usesOfflineSteam, legacyGDScript: info.major == 4 && info.minor <= 1,
                        gameArguments: arguments, renderer: game.renderer, engineMajor: Int(info.major), orientation: game.displayOrientation)
                    guard let controller = started else { throw PackError.invalid("The runtime did not create a game view.") }
                    session = GameSession(id: game.id, controller: controller, game: game, aspectRatio: PlayerRuntime.gameAspectRatio(), safeLaunch: clean, shaderWarmup: shaderWarmup)
                } catch let failure as LaunchPreparationError {
                    backupRetryMessage = failure.localizedDescription; backupRetryGame = game; backupRetryClean = clean; showingBackupRetry = true
                } catch { library.journal(game, status: "failed"); library.error = error.localizedDescription }
            }
        }
    }
}

private struct GameLaunchArguments: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var arguments: String
    @State private var error: String?

    init(game: Game) {
        self.game = game
        _arguments = State(initialValue: game.launchArguments?.joined(separator: "\n") ?? "")
    }

    var body: some View {
        Form {
            Text("Enter one argument per line using the game's documented launch options. Leave blank to use Hollow’s defaults.").font(.footnote)
            TextEditor(text: $arguments)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 150)
                .accessibilityLabel("Game launch arguments")
            if let error { Text(error).font(.footnote).foregroundColor(.red) }
            Button("Save", action: save).disabled(library.readOnly)
        }.navigationTitle("Game Launch Arguments")
    }

    private func save() {
        guard var current = library.games.first(where: { $0.id == game.id }) else { dismiss(); return }
        let lines = arguments.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        current.launchArguments = lines.isEmpty ? nil : lines
        do {
            _ = try current.checkedLaunchArguments()
            try library.persist(library.games.map { $0.id == current.id ? current : $0 })
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

