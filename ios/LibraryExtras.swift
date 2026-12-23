import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ShareFiles: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SaveManager: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var snapshots: [SaveSnapshot] = []
    @State private var files: [SaveFileEntry] = []
    @State private var fileQuery = ""
    @State private var filePage = 0
    @State private var fileError: String?
    @State private var backupError: String?
    @State private var fileInfo: SaveFileEntry?
    @State private var status = ""
    @State private var busy = false
    @State private var importing = false
    @State private var choosingSyncFolder = false
    @State private var shared: URL?
    @State private var sharing = false
    @State private var requestedAction: SaveAction?
    @State private var editingFile: EditableSave?
    @State private var browsingBackup: SaveSnapshot?
    @State private var showingSync = false
    @State private var policy = BackupPolicy()
    private var matchingFiles: [SaveFileEntry] { files.filter { fileQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(fileQuery) } }
    var body: some View {
        List {
            Section(header: Text("Protect your progress"), footer: Text("Restore/import is available before Play. Saves are backed up according to your settings below. Manual backups stay until you delete them.")) {
                if busy { ProgressView("Working with your saves…") }
                Button("Create Manual Backup") { work { _ = try library.vault.backup(game.id, label: "Manual backup") } }
                Button("Export Saves as ZIP") {
                    work {
                        let file = FileManager.default.temporaryDirectory.appendingPathComponent("saves-\(UUID().uuidString).zip")
                        try library.vault.export(game.id, to: file)
                        DispatchQueue.main.async { shared = file; sharing = true }
                    }
                }
                Button("Import Saves from ZIP") { importing = true }
                if !status.isEmpty { Text(status).font(.caption) }
            }.disabled(busy)
            Section(header: Text("Transfer between devices"), footer: Text("Publish a dated save ZIP to a folder in Files, including iCloud Drive or other providers. On your other device, use Import Saves from ZIP. Hollow keeps the old export and backs up local saves before replacing them.")) {
                Button { showingSync = true } label: { Label("Save Sync", systemImage: "arrow.triangle.2.circlepath") }
                Button("Copy Saves to a Files Folder…") { choosingSyncFolder = true }
            }.disabled(busy)
            Section(header: Text("Automatic backup options"), footer: Text("Limits apply per game and only to automatic backups. Manual backups are not deleted. Creating a backup temporarily needs space for the new copy before older backups are pruned. Logs and shader caches are excluded. Save restore, import and file editing always require a protective backup. Full previous game downloads are not retained.")) {
                Toggle("Before launching", isOn: $policy.beforeLaunch)
                Toggle("Before opening game tools", isOn: $policy.beforeTools)
                Toggle("Before replacing the game", isOn: $policy.beforeReplacement)
                Stepper("Keep up to \(policy.count) automatic backups", value: $policy.count, in: 1...20)
                Picker("Automatic backup space budget", selection: $policy.budgetMB) {
                    ForEach([64, 128, 256, 512, 1024, 2048, 4096, 8192], id: \.self) { mb in Text(mb < 1024 ? "\(mb) MB" : "\(mb / 1024) GB").tag(mb) }
                }
                Button("Apply Limits to Existing Automatic Backups") { work { try library.vault.pruneAutomatic(game.id) } }
            }.disabled(busy)
            Section(header: Text("Backups")) {
                if let backupError = backupError { Text("Could not read backups: \(backupError)").font(.caption).foregroundColor(.orange) }
                else if snapshots.isEmpty { Text("No backups yet. Create one here, or play a game to create an automatic backup.").font(.subheadline).foregroundColor(.secondary) }
                ForEach(snapshots) { snapshot in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(snapshot.label)
                        Text("\(DateFormatter.localizedString(from: snapshot.created, dateStyle: .short, timeStyle: .short)) - \(ByteCountFormatter.string(fromByteCount: snapshot.bytes, countStyle: .file))").font(.caption).foregroundColor(.secondary)
                        if let omitted = snapshot.omittedLinks, !omitted.isEmpty {
                            Text("\(omitted.count) linked entries skipped").font(.caption).foregroundColor(.orange)
                        }
                        HStack {
                            Button("Browse") { browsingBackup = snapshot }
                            Button("Restore") { requestedAction = .restore(snapshot) }.disabled(snapshot.omittedLinks?.isEmpty == false)
                            Spacer()
                            Button("Delete") { requestedAction = .delete(snapshot) }.foregroundColor(.red)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                }
            }.disabled(busy)
            Section(header: Text("All saved files"), footer: Text("Edit text or JSON saves up to 4 MB before playing. Use Browse on an older backup to see what it contains. Linked entries and diagnostic files are omitted from new backups.")) {
                if let fileError = fileError { Text("Could not read saves: \(fileError)").foregroundColor(.orange) }
                else if files.isEmpty { Text("No saved files were found in this game's user folder. Some games store progress beside their assets; check Game Files & Companion Folders too.").foregroundColor(.secondary).font(.subheadline) }
                if !files.isEmpty {
                    TextField("Filter saved filenames", text: $fileQuery).autocapitalization(.none).disableAutocorrection(true).onChange(of: fileQuery) { _ in filePage = 0 }
                    Text("\(matchingFiles.count) saved files").font(.caption)
                }
                ForEach(Array(matchingFiles.dropFirst(filePage * 100).prefix(100))) { entry in
                    Button {
                        if entry.editable || entry.canInspectContent {
                            do { editingFile = EditableSave(name: entry.name, text: try library.vault.preview(game.id, name: entry.name)) }
                            catch { status = error.localizedDescription; fileInfo = entry }
                        } else { fileInfo = entry }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.name).font(.subheadline)
                            Text(entry.link ? entry.detail : "\(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file)) · \(entry.detail)").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                if matchingFiles.count > 100 { HStack { Button("Previous") { filePage -= 1 }.disabled(filePage == 0); Spacer(); Text("Page \(filePage + 1)").font(.caption); Spacer(); Button("Next") { filePage += 1 }.disabled((filePage + 1) * 100 >= matchingFiles.count) }.buttonStyle(BorderlessButtonStyle()) }
            }.disabled(busy)
        }.navigationTitle("Saves & Backups")
        .onAppear { policy = library.vault.policy(game.id); reload() }
        .onChange(of: policy.beforeLaunch) { _ in library.vault.setPolicy(game.id, policy) }
        .onChange(of: policy.beforeTools) { _ in library.vault.setPolicy(game.id, policy) }
        .onChange(of: policy.beforeReplacement) { _ in library.vault.setPolicy(game.id, policy) }
        .onChange(of: policy.count) { _ in library.vault.setPolicy(game.id, policy) }
        .onChange(of: policy.budgetMB) { _ in library.vault.setPolicy(game.id, policy) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url):
                requestedAction = .importZip(url)
            case .failure(let error): if !ImportCancellation.contains(error) { status = error.localizedDescription }
            }
        }
        .background(Color.clear.fileImporter(isPresented: $choosingSyncFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder):
                let prefix = game.displayName.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
                let prefixName = String(prefix.prefix(40))
                let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                work {
                    let access = folder.startAccessingSecurityScopedResource()
                    defer { if access { folder.stopAccessingSecurityScopedResource() } }
                    let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
                    defer { try? FileManager.default.removeItem(at: archive) }
                    try library.vault.export(game.id, to: archive)
                    let name = "\(prefixName)-\(timestamp)-\(UUID().uuidString.prefix(8)).zip"
                    var coordinationError: NSError?
                    var copyError: Error?
                    NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordinationError) { destination in
                        do { try FileManager.default.copyItem(at: archive, to: destination.appendingPathComponent(name)) }
                        catch { copyError = error }
                    }
                    if let coordinationError { throw coordinationError }
                    if let copyError { throw copyError }
                }
            case .failure(let error):
                if !ImportCancellation.contains(error) { status = error.localizedDescription }
            }
        })
        .alert(item: $requestedAction) { action in
            switch action {
            case .restore(let snapshot):
                return Alert(title: Text("Restore this backup?"), message: Text("Your current saves will be backed up, then replaced."), primaryButton: .destructive(Text("Back Up & Restore")) { work { try library.vault.restore(game.id, snapshot: snapshot) } }, secondaryButton: .cancel())
            case .delete(let snapshot):
                return Alert(title: Text("Delete this backup?"), message: Text("Only this backup is removed. Your current game saves are kept."), primaryButton: .destructive(Text("Delete Backup")) { work { try library.vault.remove(game.id, snapshot: snapshot) } }, secondaryButton: .cancel())
            case .importZip(let url):
                return Alert(title: Text("Replace current saves?"), message: Text("Current saves will be backed up, then replaced by the ZIP contents. Use saves from the same game version."), primaryButton: .destructive(Text("Back Up & Import")) {
                    work {
                        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                        try library.vault.importArchive(game.id, source: url)
                    }
                }, secondaryButton: .cancel())
            }
        }
        .sheet(isPresented: $sharing, onDismiss: { if let file = shared { try? FileManager.default.removeItem(at: file) }; shared = nil }) { if let file = shared { ShareFiles(items: [file]) } }
        .sheet(item: $editingFile, onDismiss: reload) { file in SaveTextEditor(game: game, file: file) }
        .sheet(isPresented: $showingSync, onDismiss: reload) { SaveSyncPanel(game: game, vault: library.vault) }
        .sheet(item: $browsingBackup) { snapshot in
            BackupBrowser(gameID: game.id, snapshot: snapshot, vault: library.vault)
        }
        .sheet(item: $fileInfo) { entry in
            NavigationView {
                Form {
                    Text(entry.name).textSelection(.enabled)
                    if !entry.link { Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file)) }
                    Text(entry.link ? "This entry points to another location. Hollow leaves it alone and backs up regular save files. Check Browse on older backups or check the game’s companion files for the original save data." : "Hollow can’t edit this file in its current format. The original bytes are preserved by backups.")
                    Text("Files → Godot Hollow Launcher → GodotPlayerSaves → \(game.id.uuidString)").font(.caption).textSelection(.enabled)
                    if !status.isEmpty && status != "Ready" { Text(status).font(.caption).foregroundColor(.orange) }
                }.navigationTitle("Save File Info").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { fileInfo = nil } } }
            }.navigationViewStyle(StackNavigationViewStyle())
        }
    }
    private func reload() {
        work {}
    }
    private func work(_ operation: @escaping () throws -> Void) {
        guard !busy else { return }; busy = true; status = "Working..."
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try operation() }
            let snapshotResult = Result { try library.vault.snapshots(game.id) }
            let fileResult = Result { try library.vault.browse(game.id) }
            DispatchQueue.main.async {
                busy = false
                status = "Ready"; fileError = nil; backupError = nil
                do { snapshots = try snapshotResult.get() } catch { backupError = error.localizedDescription }
                do { files = try fileResult.get(); filePage = min(filePage, max(0, (matchingFiles.count - 1) / 100)) }
                catch { fileError = error.localizedDescription }
                if case .failure(let error) = result { status = error.localizedDescription }
            }
        }
    }
}

private struct BackupBrowser: View {
    let gameID: UUID
    let snapshot: SaveSnapshot
    let vault: SaveVault
    @Environment(\.dismiss) private var dismiss
    @State private var files: [SaveFileEntry] = []
    @State private var query = ""
    @State private var shown = 100
    @State private var error: String?
    @State private var preview: EditableSave?

    var body: some View {
        NavigationView {
            List {
                if let error { Text(error).foregroundColor(.orange) }
                let matches = files.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty && error == nil { Text(files.isEmpty ? "No files in this backup." : "No matching files.") }
                ForEach(matches.prefix(shown)) { entry in
                    Button(entry.name) {
                        do { preview = EditableSave(name: entry.name, text: try vault.preview(gameID, snapshot: snapshot, name: entry.name)); error = nil }
                        catch { self.error = error.localizedDescription }
                    }.disabled(!entry.editable && !entry.canInspectContent)
                }
                if matches.count > shown { Button("Show More") { shown += 100 } }
                if let preview { Section(preview.name) { Text(preview.text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) } }
            }
            .searchable(text: $query)
            .onChange(of: query) { _ in shown = 100 }
            .navigationTitle("Backup Files")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                let id = gameID, snapshot = snapshot, vault = vault
                let result = await Task.detached(priority: .userInitiated) { Result { try vault.browse(id, snapshot: snapshot) } }.value
                do { files = try result.get() } catch { self.error = error.localizedDescription }
            }
        }.navigationViewStyle(StackNavigationViewStyle())
    }
}

private enum SaveAction: Identifiable {
    case restore(SaveSnapshot), delete(SaveSnapshot), importZip(URL)
    var id: String {
        switch self {
        case .restore(let snapshot): return "restore-" + snapshot.id.uuidString
        case .delete(let snapshot): return "delete-" + snapshot.id.uuidString
        case .importZip(let url): return "import-" + url.absoluteString
        }
    }
}

private struct EditableSave: Identifiable {
    let id = UUID()
    let name: String
    let text: String
}

private struct SaveTextEditor: View {
    let game: Game
    let file: EditableSave
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.presentationMode) private var presentation
    @State private var text: String
    @State private var original: String
    @State private var saving = false
    @State private var message = ""
    @State private var error: String?
    @State private var discarding = false
    @State private var showingFields = false
    @State private var viewRaw: Bool
    init(game: Game, file: EditableSave) {
        self.game = game; self.file = file
        _text = State(initialValue: file.text); _original = State(initialValue: file.text)
        _viewRaw = State(initialValue: !file.name.lowercased().hasSuffix(".json") || file.text.utf8.count < 256 * 1024)
    }
    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("A backup is created before saving", systemImage: "shield.lefthalf.filled").font(.subheadline)
                    Text("JSON syntax is checked. Other formats keep the text you enter; the game decides which values it accepts.").font(.caption).foregroundColor(.secondary)
                    if file.name.lowercased().hasSuffix(".json") {
                        HStack {
                            Button("Browse & Edit Fields") { showingFields = true }
                            Spacer()
                            if viewRaw { Button("Format JSON") { formatJSON() } }
                            else { Button("Open Raw Text") { viewRaw = true } }
                        }.font(.subheadline)
                    }
                    if !message.isEmpty { Text(message).font(.caption).foregroundColor(HollowStyle.accent) }
                }.padding()
                Divider()
                if viewRaw {
                    SaveSourceEditor(text: $text, editable: !saving)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Large JSON save").font(.headline)
                        Text("Browse & Edit Fields opens a searchable list of values. Tap Save here after editing to write your changes.").foregroundColor(.secondary)
                    }.padding()
                    Spacer()
                }
                if saving { ProgressView("Backing up and saving…").padding() }
            }.navigationTitle((file.name as NSString).lastPathComponent).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { if text != original { discarding = true } else { presentation.wrappedValue.dismiss() } }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(saving || text == original) }
            }
        }.navigationViewStyle(StackNavigationViewStyle()).interactiveDismissDisabled(saving || text != original)
        .sheet(isPresented: $showingFields) { JSONSaveFieldsEditor(text: $text) }
        .alert(isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Alert(title: Text("Couldn't save this file"), message: Text(error ?? ""), dismissButton: .default(Text("OK"))) }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { presentation.wrappedValue.dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }
    private func formatJSON() {
        do { text = try SaveTextFormat.json(text); message = "Formatted for reading. Tap Save to keep these changes." }
        catch { self.error = "This file isn't valid JSON yet. Check quotes, commas and brackets." }
    }
    private func save() {
        guard !saving else { return }
        saving = true
        let edited = text, expected = original
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try library.vault.edit(game.id, name: file.name, original: expected, text: edited) }
            DispatchQueue.main.async {
                saving = false
                switch result {
                case .success: original = edited; message = "Saved. Your previous file is in Backups."
                case .failure(let failure): error = failure.localizedDescription
                }
            }
        }
    }
}

private struct SaveSourceEditor: UIViewRepresentable {
    @Binding var text: String
    let editable: Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = UIFontMetrics.default.scaledFont(for: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular))
        view.layoutManager.allowsNonContiguousLayout = true
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear; view.textColor = .label
        view.autocapitalizationType = .none; view.autocorrectionType = .no; view.spellCheckingType = .no
        view.smartQuotesType = .no; view.smartDashesType = .no; view.smartInsertDeleteType = .no
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.accessibilityLabel = "Save file contents"
        if #available(iOS 16.0, *) { view.isFindInteractionEnabled = true }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }
        view.isEditable = editable
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SaveSourceEditor
        init(_ parent: SaveSourceEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text ?? "" }
    }
}

struct StorageManager: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var summary = ""
    @State private var busy = false
    @State private var confirmingOffload = false
    @State private var keepCompanions = true
    private var current: Game { library.games.first { $0.id == game.id } ?? game }
    var body: some View {
        List {
            if busy { ProgressView("Checking storage…") }
            Text(summary)
            Section(header: Text("Free space, keep your progress")) {
                if current.isOffloaded { Label("Game pack offloaded", systemImage: "icloud.and.arrow.down") }
                else {
                    Toggle("Keep companion files and mods", isOn: $keepCompanions)
                    Text("Offloading removes the imported game pack but keeps its library entry, saves, backups, pins and control settings. Keep companion files if you added maps, mods or files you do not have elsewhere. Reinstall from the game page using your original download.").font(.caption)
                    Button("Offload Game…", role: .destructive) { confirmingOffload = true }.disabled(busy || library.importing || library.readOnly)
                }
            }
            Section(header: Text("Shader cache")) { ShaderCacheControls(game: game) }
        }.navigationTitle("Storage").onAppear { reload() }
        .confirmationDialog("Offload \(current.displayName)?", isPresented: $confirmingOffload, titleVisibility: .visible) {
            Button(keepCompanions ? "Remove Game Pack, Keep Progress" : "Remove Game Pack & Companion Files", role: .destructive) {
                library.offload(current, removeCompanions: !keepCompanions); reload()
            }
        } message: { Text(keepCompanions ? "Your saves, backups, settings and companion files stay on this device. You need the original game download to reinstall." : "Companion folders and mods will also be removed. Saves and settings are kept. Make sure you have another copy of your companion files.") }
    }
    private func reload() {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            func measure(_ folder: URL) -> String {
                do {
                    let entries = try SafeFiles.catalog(folder)
                    let bytes = entries.reduce(Int64(0)) { $0 + $1.bytes }
                    let links = entries.filter(\.link).count
                    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + (links == 0 ? "" : " (\(links) links not followed)")
                } catch { return "Could not measure: \(error.localizedDescription)" }
            }
            let saves = measure(library.saveURL(game))
            let backups: String
            do { backups = ByteCountFormatter.string(fromByteCount: try library.vault.snapshots(game.id).reduce(Int64(0)) { $0 + $1.bytes }, countStyle: .file) }
            catch { backups = "Could not measure: \(error.localizedDescription)" }
            let packBytes = ((try? FileManager.default.attributesOfItem(atPath: library.packURL(game).path)[.size]) as? NSNumber)?.int64Value ?? 0
            let companionSize = measure(library.gameFilesURL(game))
            let result = "Installed game pack: \(ByteCountFormatter.string(fromByteCount: packBytes, countStyle: .file))\nCompanion files: \(companionSize)\nSaves and caches: \(saves)\nBackups: \(backups)"
            DispatchQueue.main.async { summary = result; busy = false }
        }
    }
}

struct ShaderCacheControls: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var size = Int64(0)
    @State private var busy = false
    @State private var confirming = false
    @State private var failure: String?
    private var current: Game { library.games.first { $0.id == game.id } ?? game }
    var body: some View {
        HStack {
            Text("Shader cache"); Spacer()
            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).foregroundColor(.secondary)
        }.accessibilityElement(children: .combine)
        Toggle("Protect shader cache", isOn: Binding(get: { current.shaderCacheLocked == true }, set: { value in
            var updated = current
            updated.shaderCacheLocked = value
            library.update(updated)
        })).disabled(busy || library.readOnly)
        if current.shaderCacheLocked == true {
            Label("Reset is locked. Safe Launch and game replacement keep this cache.", systemImage: "lock.shield")
                .font(.caption).foregroundColor(.secondary)
        }
        Button("Reset Shaders…") { confirming = true }.disabled(size == 0 || busy || library.readOnly || current.shaderCacheLocked == true)
            .confirmationDialog("Reset this game's shaders?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Reset Shader Cache", role: .destructive) { measure(clear: true) }
            } message: { Text("The game will rebuild this cache on its next launch. Expect more stutter the first time you visit an area.") }
        if let failure { Text(failure).font(.caption).foregroundColor(.orange) }
        if current.shaderCacheClearedAt != nil {
            Text("Shaders will rebuild as you play next time.").font(.caption).foregroundColor(.secondary)
        }
        Color.clear.frame(height: 0).accessibilityHidden(true).onAppear { measure(clear: false) }
    }
    private func measure(clear: Bool) {
        guard !busy && (!clear || current.shaderCacheLocked != true) else { return }
        let root = library.saveURL(game)
        let folder = root.appendingPathComponent("shader_cache")
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let result = Result {
                let fm = FileManager.default
                if clear {
                    guard (try? fm.destinationOfSymbolicLink(atPath: root.path)) == nil,
                          (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil else { throw PackError.invalid("Shader cache folder is a symbolic link.") }
                    if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
                    return Int64(0)
                }
                return try SafeFiles.catalog(folder).reduce(Int64(0)) { $0 + $1.bytes }
            }
            DispatchQueue.main.async {
                busy = false
                do {
                    size = try result.get()
                    failure = nil
                    if clear, var current = library.games.first(where: { $0.id == game.id }) {
                        current.shaderCacheClearedAt = Date()
                        library.update(current)
                    }
                } catch { failure = error.localizedDescription }
            }
        }
    }
}
