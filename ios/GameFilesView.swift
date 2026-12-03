import SwiftUI
import UniformTypeIdentifiers
import QuickLook

struct ImportReceiptView: View {
    let game: Game
    let receipt: ImportReceipt

    var body: some View {
        List {
            Section(header: Text("Selected game data")) {
                Text(receipt.source).font(.headline)
                Text(receipt.selected).textSelection(.enabled)
                Text("Godot \(game.pack.version) · \(game.pack.fileCount) pack entries").font(.caption)
                if let note = game.importNote { Text(note).font(.caption) }
            }
            Section(header: Text("Companion files")) {
                Text("\(receipt.companions) files copied at import · \(ByteCountFormatter.string(fromByteCount: receipt.companionBytes, countStyle: .file))")
                ForEach(receipt.folders, id: \.self) { Label($0, systemImage: "folder") }
                Text(receipt.standalone ? "Single-file import. Use the complete ZIP or folder if the game needs external assets." :
                     "Desktop executables and native libraries are excluded from companion files. Other archive folders outside the selected game folder are skipped.")
                    .font(.caption)
            }
        }.navigationTitle("Import Receipt")
    }
}

struct GameFilesManager: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var importing = false
    @State private var folder = false
    @State private var entries: [SaveFileEntry] = []
    @State private var query = ""
    @State private var page = 0
    @State private var reading = false
    @State private var message = ""
    @State private var preview: CompanionPreview?
    @State private var shared: URL?
    @State private var sharing = false
    private var matches: [SaveFileEntry] { entries.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        Form {
            Section(header: Text("Companion assets")) {
                Text("Keep the same folder layout as the original download: data, bin, maps and other asset folders belong here. These files are separate from your saves.")
                Button("Add Files from ZIP") { folder = false; importing = true }
                Button("Add a Folder") { folder = true; importing = true }
                Text("Folder imports keep the selected folder's name. ZIP imports keep their contents; put data and bin at the ZIP's root.").font(.caption)
            }.disabled(library.importing)
            Section(header: Text("Access in Files")) {
                Text("On My iPhone → Godot Hollow Launcher → GodotPlayerFiles → \(game.id.uuidString)").font(.caption).textSelection(.enabled)
                Text("You can also copy or replace folders there in Files. Fully close Hollow before changing files used by a running game. Native Windows/Android programs and plugins cannot execute on iOS.").font(.caption)
            }
            Section(header: Text("Browse companion files"), footer: Text("Browse, preview supported formats or share individual files without changing the game's folder layout. Symbolic links are listed but never followed. Close the running game before changing assets in Files.")) {
                Button("Refresh Files", action: reload).disabled(reading || library.importing)
                if reading { ProgressView("Reading filenames…") }
                if !message.isEmpty { Text(message).font(.caption).foregroundColor(.secondary) }
                TextField("Filename or folder filter", text: $query).autocapitalization(.none).disableAutocorrection(true).onChange(of: query) { _ in page = 0 }
                Text("\(matches.count) matching files").font(.caption)
                ForEach(Array(matches.dropFirst(page * 100).prefix(100))) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.name).font(.subheadline).textSelection(.enabled)
                        Text(entry.link ? "Symbolic link · not followed" : ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file)).font(.caption).foregroundColor(.secondary)
                        if !entry.link {
                            HStack {
                                Button("Preview") { open(entry, share: false) }
                                Spacer(); Button("Share File") { open(entry, share: true) }
                            }.buttonStyle(BorderlessButtonStyle())
                        }
                    }
                }
                if matches.count > 100 { HStack { Button("Previous") { page -= 1 }.disabled(page == 0); Spacer(); Text("Page \(page + 1)").font(.caption); Spacer(); Button("Next") { page += 1 }.disabled((page + 1) * 100 >= matches.count) }.buttonStyle(BorderlessButtonStyle()) }
            }
            if library.importing { ProgressView(library.importStatus) }
        }.navigationTitle("Game Files").onAppear(perform: reload)
        .onChange(of: library.importing) { value in if !value { reload() } }
        .sheet(item: $preview) { value in CompanionQuickLook(url: value.url).ignoresSafeArea() }
        .sheet(isPresented: $sharing) { if let shared = shared { ShareFiles(items: [shared]) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: folder ? [.folder] : [.zip], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { library.importGameFiles(url, for: game, folder: folder) }
            case .failure(let error): if !ImportCancellation.contains(error) { library.error = error.localizedDescription }
            }
        }
    }
    private func reload() {
        guard !reading else { return }; reading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try SafeFiles.catalog(library.gameFilesURL(game)) }
            DispatchQueue.main.async {
                reading = false
                do { entries = try result.get(); page = min(page, max(0, (matches.count - 1) / 100)); message = entries.isEmpty ? "No companion files added yet." : "Files are kept separately from saves." }
                catch { entries = []; message = error.localizedDescription }
            }
        }
    }
    private func open(_ entry: SaveFileEntry, share: Bool) {
        do {
            let root = library.gameFilesURL(game).standardizedFileURL.resolvingSymlinksInPath()
            let url = root.appendingPathComponent(entry.name)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard !entry.link, values.isSymbolicLink != true, values.isRegularFile == true,
                  url.resolvingSymlinksInPath().pathComponents.starts(with: root.pathComponents) else { throw PackError.invalid("This file moved or is a link. Refresh the list before opening it.") }
            if share { shared = url; sharing = true }
            else if QLPreviewController.canPreview(url as NSURL) { preview = CompanionPreview(url: url) }
            else { message = "iOS cannot preview this file type. You can still share the file." }
        } catch { message = error.localizedDescription }
    }
}

private struct CompanionPreview: Identifiable { let id = UUID(); let url: URL }
private struct CompanionQuickLook: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url) }
    func makeUIViewController(context: Context) -> QLPreviewController { let controller = QLPreviewController(); controller.dataSource = context.coordinator; return controller }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
