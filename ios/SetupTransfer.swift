import SwiftUI
import UniformTypeIdentifiers

struct SetupTransfer: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var includePins = false
    @State private var importing = false
    @State private var incoming: PortableGameSetup?
    @State private var applyControls = true
    @State private var applyLaunch = false
    @State private var applyPins = false
    @State private var replacePins = false
    @State private var shared: URL?
    @State private var sharing = false
    @State private var message = ""
    private var current: Game { library.games.first { $0.id == game.id } ?? game }
    var body: some View {
        Form {
            Section(header: Text("Share or keep a portable setup"), footer: Text("Contains virtual/controller controls and launch preferences. It never includes a game, executable, encryption key, save file, library notes or play history. Pins can contain game variable names and values; include them only when intended.")) {
                Toggle("Include pinned variables", isOn: $includePins)
                Button("Export Game Setup") { export() }
                Button("Import Game Setup…") { importing = true }
                Text("Your existing layout-only JSON files can still be imported from the game page. Portable setups use a separate format so importing them can be reviewed.").font(.caption)
            }
            if let setup = incoming {
                Section(header: Text("Review before applying")) {
                    Text("Source: \(setup.title)").font(.headline)
                    Text("Godot \(setup.engineMajor) · \(setup.pins.count) pins")
                    if setup.engineMajor != current.pack.major || setup.packBytes != current.pack.byteCount {
                        Text("The source pack's metadata differs. Controls may need adjustment, and pin paths may not exist in this game/version.").font(.caption).foregroundColor(.orange)
                    }
                    Toggle("Import controls", isOn: $applyControls)
                    Toggle("Import renderer, orientation and frame cap", isOn: $applyLaunch).disabled(setup.engineMajor != current.pack.major)
                    Toggle("Import pins (not applied automatically)", isOn: $applyPins)
                    if applyPins { Toggle("Replace existing pin list", isOn: $replacePins); Text(replacePins ? "Your current pin list will be replaced." : "Adds new variable paths without overwriting existing pins. Monitor selection is off for imported pins.").font(.caption) }
                    Button("Apply Selected Parts") { apply(setup) }.disabled(!applyControls && !applyLaunch && !applyPins)
                    Button("Discard Imported Setup", role: .cancel) { incoming = nil }
                }
            }
            if !message.isEmpty { Text(message).font(.caption) }
        }.navigationTitle("Portable Game Setup")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard attributes.isRegularFile == true, attributes.isSymbolicLink != true, (attributes.fileSize ?? Int.max) <= 1024 * 1024 else { throw PackError.invalid("Choose a regular setup JSON up to 1 MB.") }
                let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
                incoming = try PortableGameSetup.decode(file.read(upToCount: 1024 * 1024 + 1) ?? Data())
                applyControls = true; applyLaunch = false; applyPins = false; replacePins = false; message = "Review the selected parts before applying. Your saves are not changed."
            } catch { if !ImportCancellation.contains(error) { message = error.localizedDescription } }
        }
        .sheet(isPresented: $sharing, onDismiss: { if let file = shared { try? FileManager.default.removeItem(at: file) }; shared = nil }) { if let file = shared { ShareFiles(items: [file]) } }
    }
    private func export() {
        do {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Hollow-game-setup-\(UUID().uuidString).json")
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(PortableGameSetup(game: current, includePins: includePins)).write(to: file, options: .atomic)
            shared = file; sharing = true
        } catch { message = error.localizedDescription }
    }
    private func apply(_ setup: PortableGameSetup) {
        do {
            let updated = try setup.applying(to: current, controls: applyControls, launch: applyLaunch, pins: applyPins, replacePins: replacePins)
            try library.persist(library.games.map { $0.id == updated.id ? updated : $0 })
            incoming = nil; message = "Selected setup parts saved. Your game files and saves were kept. Imported pins are not applied or frozen automatically."
        } catch { message = error.localizedDescription }
    }
}
