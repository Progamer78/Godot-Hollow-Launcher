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
    @State private var shared: URL?
    @State private var sharing = false
    @State private var requestedAction: SaveAction?
    @State private var editingFile: EditableSave?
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
                        HStack {
                            Button("Restore") { requestedAction = .restore(snapshot) }
                            Spacer()
                            Button("Delete") { requestedAction = .delete(snapshot) }.foregroundColor(.red)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                }
            }.disabled(busy)
            Section(header: Text("All saved files"), footer: Text("Binary, encrypted and large saves are listed too, but remain read-only. UTF-8 JSON, CFG, INI, TXT and CSV up to 256 KB can be edited before Play, with a backup. Diagnostic logs and shader caches are excluded.")) {
                if let fileError = fileError { Text("Could not read saves: \(fileError)").foregroundColor(.orange) }
                else if files.isEmpty { Text("No saved files were found in this game's user folder. Some games store progress beside their assets; check Game Files & Companion Folders too.").foregroundColor(.secondary).font(.subheadline) }
                if !files.isEmpty {
                    TextField("Filter saved filenames", text: $fileQuery).autocapitalization(.none).disableAutocorrection(true).onChange(of: fileQuery) { _ in filePage = 0 }
                    Text("\(matchingFiles.count) saved files").font(.caption)
                }
                ForEach(Array(matchingFiles.dropFirst(filePage * 100).prefix(100))) { entry in
                    Button {
                        if entry.editable {
                            do { editingFile = EditableSave(name: entry.name, text: try library.vault.preview(game.id, name: entry.name)) }
                            catch { status = error.localizedDescription; fileInfo = entry }
                        } else { fileInfo = entry }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.name).font(.subheadline)
                            Text("\(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file)) · \(entry.detail)").font(.caption).foregroundColor(.secondary)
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
        .sheet(item: $fileInfo) { entry in
            NavigationView {
                Form {
                    Text(entry.name).textSelection(.enabled)
                    Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                    Text(entry.link ? "This is a symbolic link. Hollow lists it without following it. Backups refuse links to avoid copying unrelated files. The backup error identifies the name, so you can inspect it in Files." : "This file exists, but its format or size cannot be edited here. The game may use a binary or encrypted save format. Ordinary saved files are preserved unchanged by backups and ZIP export.")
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
    init(game: Game, file: EditableSave) {
        self.game = game; self.file = file
        _text = State(initialValue: file.text); _original = State(initialValue: file.text)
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
                            Spacer(); Button("Format JSON") { formatJSON() }
                        }.font(.subheadline)
                    }
                    if !message.isEmpty { Text(message).font(.caption).foregroundColor(HollowStyle.accent) }
                }.padding()
                Divider()
                SaveSourceEditor(text: $text, editable: !saving)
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
            Button("Clear Rebuildable Shader Cache") {
                busy = true
                DispatchQueue.global(qos: .userInitiated).async {
                  do {
                    let gameRoot = library.saveURL(game)
                    let cache = gameRoot.appendingPathComponent("shader_cache")
                    // Only this documented engine cache is disposable. Never
                    // guess that a game's own 'cache' folder can be deleted.
                    if FileManager.default.fileExists(atPath: cache.path) {
                        guard try gameRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                              try cache.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                              cache.resolvingSymlinksInPath().path == gameRoot.resolvingSymlinksInPath().appendingPathComponent("shader_cache").path else { throw PackError.invalid("Unsafe cache link.") }
                        try FileManager.default.removeItem(at: cache)
                    }
                    DispatchQueue.main.async { busy = false; reload() }
                  } catch { DispatchQueue.main.async { busy = false; summary = error.localizedDescription } }
                }
            }
            .disabled(busy)
            Text("Game assets and saves are retained. Shader caches rebuild when the game starts.").font(.caption)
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
