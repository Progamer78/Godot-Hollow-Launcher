import SwiftUI

struct QuickGameSetup: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.presentationMode) private var presentation
    @State private var preset = "Keep current layout"
    @State private var orientation = "automatic"
    @State private var cap = 0
    @State private var cameraButton = "none"
    @State private var failure: String?
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Controls for this game")) {
                    Picker("Starting layout", selection: $preset) {
                        Text("Keep current layout").tag("Keep current layout")
                        ForEach(ControlProfile.presetNames, id: \.self) { Text($0).tag($0) }
                    }
                    if preset.hasPrefix("3D -") {
                        Text("Left stick moves; slide on the right half to look. Jump and Use are starting mappings; edit them for your game.").font(.caption)
                        Picker("Camera mouse button", selection: $cameraButton) {
                            Text("No button (FPS / captured mouse)").tag("none")
                            Text("Hold Right Click").tag("right"); Text("Hold Left Click").tag("left")
                        }
                    }
                    Text("Applying a starting layout replaces this game's virtual controls. Keep current layout preserves your custom buttons and controller bindings. You can share your current layout from the game page first.").font(.caption).foregroundColor(.secondary)
                    if preset == "Touch / physical controller" { Text("Touch events and the game's native controller support remain available. No virtual buttons or mouse surface are added.").font(.caption) }
                }
                Section(header: Text("Display & battery")) {
                    Picker("Orientation", selection: $orientation) { Text("Automatic").tag("automatic"); Text("Landscape").tag("landscape"); Text("Portrait · fit").tag("portrait") }
                    Picker("Frame cap", selection: $cap) { Text("Game default").tag(0); Text("30 FPS").tag(30); Text("60 FPS").tag(60); Text("120 FPS").tag(120) }
                }
                Section(header: Text("Once you're playing")) {
                    Text("Use the small ⋯ menu to edit controls, open the keyboard or change mouse gestures. Drag the menu button if it covers a game control.")
                    Text("To switch games, close Hollow from the app switcher and reopen it. Each game keeps separate saves. Offloading a game from Storage keeps its progress and settings.").font(.caption)
                }
                if let failure = failure { Text(failure).foregroundColor(.red) }
            }.navigationTitle("Quick Game Setup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply() } }
            }
        }.navigationViewStyle(StackNavigationViewStyle())
        .onAppear { orientation = game.displayOrientation; cap = game.frameLimit ?? 0 }
    }
    private func apply() {
        guard var current = library.games.first(where: { $0.id == game.id }) else { return }
        if preset != "Keep current layout" {
            var controls = ControlProfile.preset(preset)
            controls.controller = current.controls.controller
            controls.opacity = current.controls.opacity; controls.highContrast = current.controls.highContrast; controls.haptics = current.controls.haptics
            if preset.hasPrefix("3D -") { controls.gestures?.cameraButton = cameraButton }
            controls.constrain(); current.controlProfile = controls; current.showControls = !controls.buttons.isEmpty || !controls.sticks.isEmpty
        }
        current.orientation = orientation; current.frameLimit = cap
        do { try library.persist(library.games.map { $0.id == current.id ? current : $0 }); presentation.wrappedValue.dismiss() }
        catch { failure = error.localizedDescription }
    }
}

struct HollowGettingStarted: View {
    @Environment(\.presentationMode) private var presentation
    var body: some View {
        NavigationView {
            List {
                Section { Text("Bring your games. Keep your progress.").font(.title2.bold()); Text("Hollow runs games you supply, locally on your iPhone. No account is required and no games are bundled.") }
                Section(header: Text("1 · Import the complete download")) {
                    Text("Use a game ZIP or folder when available. Some games need data, bin or managed-assembly folders beside the PCK. A standalone PCK cannot include files the download stored separately.")
                    Text("Encrypted Windows games may need their original EXE and PCK together. Android APK import uses Godot assets; Android plugins do not run on iOS.").font(.caption)
                }
                Section(header: Text("2 · Set up controls")) { Text("Open the game's page and choose Quick Game Setup. Select a layout that fits the game, then customize it in the ⋯ menu while playing.") }
                Section(header: Text("3 · Protect your progress")) { Text("Saves & Backups controls automatic backups and exports. Storage lets you offload game data while keeping progress. Deleting the app removes its local data, so export important saves first.") }
                Section(header: Text("If something doesn't run")) { Text("Importing validates the files; gameplay still depends on compatibility. Try Safe Launch and export a support report from the game page. Godot 3.6.3, Godot 4.7.2 and compatible Godot 4 C# games are supported; desktop-only native libraries are not.") }
                Section { Text("One game runs per app session. Close Hollow from the app switcher and reopen it to choose another game.").font(.headline) }
            }.navigationTitle("Welcome to Hollow")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Get Started") { presentation.wrappedValue.dismiss() } } }
        }.navigationViewStyle(StackNavigationViewStyle())
    }
}

struct JSONSaveFieldsEditor: View {
    @Binding var text: String
    @Environment(\.presentationMode) private var presentation
    @State private var fields: [JSONSaveField] = []
    @State private var query = ""
    @State private var page = 0
    @State private var selected: JSONSaveField?
    @State private var error: String?
    private var matches: [JSONSaveField] { fields.filter { query.isEmpty || ($0.label + " " + $0.value).localizedCaseInsensitiveContains(query) } }
    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("Changes stay in the editor until you tap Save on the save-file screen. Saving creates a backup. Field edits normalize JSON formatting; nulls are read-only.").font(.caption)
                    TextField("Field name, path or value", text: $query).autocapitalization(.none).disableAutocorrection(true).onChange(of: query) { _ in page = 0 }
                    Text("\(matches.count) matching fields").font(.caption).foregroundColor(.secondary)
                    if let error = error { Text(error).foregroundColor(.orange) }
                }
                ForEach(Array(matches.dropFirst(page * 100).prefix(100))) { field in
                    Button { selected = field } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(field.label).font(.caption).foregroundColor(.secondary).lineLimit(3)
                            Text(field.value.isEmpty ? "(empty text)" : field.value).font(.system(.body, design: .monospaced)).lineLimit(3).foregroundColor(.primary)
                            Text(field.kind).font(.caption2).foregroundColor(.secondary)
                        }
                    }.disabled(field.kind == "null")
                }
                HStack {
                    Button("Previous") { page -= 1 }.disabled(page == 0)
                    Spacer(); Text("Page \(page + 1) of \(max(1, (matches.count + 99) / 100))").font(.caption); Spacer()
                    Button("Next") { page += 1 }.disabled((page + 1) * 100 >= matches.count)
                }.buttonStyle(BorderlessButtonStyle())
            }.navigationTitle("JSON Fields")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { presentation.wrappedValue.dismiss() } } }
        }.navigationViewStyle(StackNavigationViewStyle()).onAppear(perform: reload)
        .sheet(item: $selected) { field in
            JSONSaveFieldEditor(field: field) { value in
                do { text = try JSONSaveDocument.updating(text, field: field, value: value); selected = nil; reload() }
                catch { self.error = error.localizedDescription; selected = nil }
            }
        }
    }
    private func reload() {
        do { fields = try JSONSaveDocument.fields(text); page = min(page, max(0, (matches.count - 1) / 100)); error = nil }
        catch { fields = []; self.error = error.localizedDescription }
    }
}

private struct JSONSaveFieldEditor: View {
    let field: JSONSaveField
    let apply: (String) -> Void
    @Environment(\.presentationMode) private var presentation
    @State private var value = ""
    var body: some View {
        NavigationView {
            Form {
                Text(field.label).font(.caption).textSelection(.enabled)
                if field.kind == "boolean" {
                    Picker("Value", selection: $value) { Text("True").tag("true"); Text("False").tag("false") }
                } else if field.kind == "text" {
                    TextEditor(text: $value).frame(minHeight: 180).autocapitalization(.none).disableAutocorrection(true)
                } else {
                    TextField("Number", text: $value).autocapitalization(.none).disableAutocorrection(true)
                }
                Text("This edits the value without changing its type. Apply updates the unsaved document; Save on the file screen writes it to disk with a backup.").font(.caption)
            }.navigationTitle("Edit \(field.kind.capitalized)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(value) } }
            }
        }.navigationViewStyle(StackNavigationViewStyle()).onAppear { value = field.value }
    }
}
