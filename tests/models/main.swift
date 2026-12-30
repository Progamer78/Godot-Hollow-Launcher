import Foundation
import Combine
import CoreGraphics

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }
let id = UUID()
let pack = PackInfo(format: 4, major: 4, minor: 7, patch: 1, fileCount: 10, byteCount: 1000)
// The installed player's first manifest has none of the new optional fields.
let legacy: [String: Any] = [
    "id": id.uuidString, "name": "Existing game", "pack": ["format": 4, "major": 4, "minor": 7, "patch": 1, "fileCount": 10, "byteCount": 1000],
    "runtime": "automatic", "renderer": "project", "showControls": true, "directionKeys": "arrows", "extraKeys": "Space,Shift"
]
let oldManifest = try JSONSerialization.data(withJSONObject: [legacy])
let decoded = try JSONDecoder().decode([Game].self, from: oldManifest)[0]
require(decoded.id == id && decoded.controlProfile == nil, "Old library IDs and optional settings must migrate")
let legacyArguments = try decoded.checkedLaunchArguments()
require(legacyArguments.isEmpty, "Older library entries use the launch defaults")
var gameWithArguments = decoded
gameWithArguments.launchArguments = ["--disable-steam", "--profile", "Local Player"]
let restoredGameWithArguments = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(gameWithArguments))
let restoredArguments = try restoredGameWithArguments.checkedLaunchArguments()
require(restoredArguments == gameWithArguments.launchArguments, "Game launch arguments retain order and spaces across storage")
gameWithArguments.launchArguments = ["--disable\0steam"]
require((try? gameWithArguments.checkedLaunchArguments()) == nil, "Reject embedded nulls before arguments reach native code")
var profile = decoded.controls
require(profile.buttons.count == 8, "Legacy buttons should be retained")
require(Set(profile.buttons.map(\.id)).count == profile.buttons.count, "Buttons must have stable unique IDs")
profile.buttons[0].key = "Z"
profile.buttons[0].label = "Jump"
profile.buttons[0].x = 0.7
profile.buttons[0].y = 0.3
profile.buttons[0].width = 100
profile.mouseEnabled = true
profile.mouseMode = "direct"
profile.joystick = JoystickControl()
profile.joystick?.up = "W"
profile.joystick?.down = "S"
profile.joystick?.left = "A"
profile.joystick?.right = "D"
let save = temporary.appendingPathComponent("Saves/\(id.uuidString)/proof.cfg")
try FileManager.default.createDirectory(at: save.deletingLastPathComponent(), withIntermediateDirectories: true)
try Data("original game save".utf8).write(to: save)
let storage = temporary.appendingPathComponent("Library")
try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
try oldManifest.write(to: storage.appendingPathComponent("library.json"))
let library = GameLibrary(storageRoot: storage, savesRoot: temporary.appendingPathComponent("Saves"))
require(library.saveControls(profile, visible: false, for: id), "Controls should save atomically")
let reopened = GameLibrary(storageRoot: storage, savesRoot: temporary.appendingPathComponent("Saves"))
require(reopened.games[0].controls == profile, "Positions, sizes, mappings and mouse settings must survive reopening")
require(!reopened.games[0].showControls && reopened.games[0].id == id, "Visibility persists without changing game identity")
let savedText = try String(contentsOf: save, encoding: .utf8)
require(savedText == "original game save", "Editing controls must leave game saves untouched")
require(Set(ControlKeys.all).count == ControlKeys.all.count, "Key picker choices must not duplicate IDs")
let portrait = ControlProfile.legacy(directions: "wasd", extras: "Space,Shift", areaWidth: 359, areaHeight: 600)
require(portrait.buttons[0].key == "W" && portrait.buttons[3].key == "D", "Reset must honor direction mapping")
for first in 0..<6 {
    for second in (first + 1)..<6 {
        let a = portrait.buttons[first], b = portrait.buttons[second]
        let separateX = abs(a.x - b.x) * 359 >= (a.width + b.width) / 2
        let separateY = abs(a.y - b.y) * 600 >= (a.height + b.height) / 2
        require(separateX || separateY, "Default portrait direction and action buttons must not overlap")
    }
}
var malformed = profile
malformed.buttons[0].x = .nan
malformed.buttons[0].height = -100
malformed.mouseSensitivity = .infinity
malformed.constrain()
require(malformed.buttons[0].x == 0.5 && malformed.buttons[0].height == 44 && malformed.mouseSensitivity == 1, "Malformed layouts must be constrained")
var native = Game(id: UUID(), name: "Optional extension", pack: pack)
native.pack.nativeFiles = ["addons/webrtc_native/webrtc_native.gdextension"]
require(RuntimeSelection.problem(for: native) != nil, "Native components require explicit fallback choice")
native.allowNativeFallback = true
require(RuntimeSelection.problem(for: native) == nil, "Compatible projects may attempt startup without native components")
native.allowNativeFallback = false
native.pack.nativeFiles = ["addons/limboai/bin/limboai.gdextension"]
require(RuntimeSelection.problem(for: native) == nil, "Statically bundled LimboAI must satisfy its descriptor without loading a pack DLL")
native.pack.nativeFiles?.append("addons/other/other.gdextension")
require(RuntimeSelection.problem(for: native) != nil, "Bundled LimboAI must not bypass unrelated native dependency checks")
native.pack.nativeFiles = ["addons/steam/Steam_API64.DLL", "addons/steam/Steam_API.DLL"]
require(RuntimeSelection.problem(for: native) == nil, "The Windows Steam API sidecar alone does not block launch")
require(!native.pack.usesOfflineSteam, "The sidecar alone does not imply a GodotSteam singleton")
native.pack.nativeFiles?.append("addons/steam/GodotSteam.gdextension")
require(native.pack.usesOfflineSteam && RuntimeSelection.problem(for: native) == nil,
        "Detect GodotSteam in existing library entries and let the bundled offline singleton handle startup")
native.pack.nativeFiles?.append("addons/steam/unrelated.gdextension")
require(RuntimeSelection.problem(for: native) != nil, "Offline Steam does not satisfy other native extensions")
require(!GameFiles.managed("data_Game_windows_x86_64/Steam_API64.DLL"), "The Windows Steam API stays out of managed companion files")
require(!GameFiles.managed("data_Game_windows_x86_64/Steam_API.DLL"), "The alternate Windows Steam API stays out of managed companion files")
native.allowNativeFallback = true
native.pack = PackInfo(format: 1, major: 3, minor: 6, patch: 3, fileCount: 1, byteCount: 1)
require(RuntimeSelection.problem(for: native) == nil, "Godot 3 packs must select the isolated runtime automatically")
native.runtime = "godot4"
require(RuntimeSelection.problem(for: native) != nil, "Native fallback must not bypass runtime-major checks")
native.runtime = "godot3"
require(RuntimeSelection.problem(for: native) == nil, "Matching Godot 3 override is valid")
native.pack = pack
require(RuntimeSelection.problem(for: native) != nil, "Godot 3 override cannot run a Godot 4 pack")
let priorProfile = try JSONSerialization.data(withJSONObject: ["buttons": [], "mouseEnabled": true, "mouseMode": "direct", "mouseSensitivity": 1])
let migratedProfile = try JSONDecoder().decode(ControlProfile.self, from: priorProfile)
require(migratedProfile.joystick == nil && migratedProfile.mouseEnabled, "Installed mouse/control profiles decode without a joystick field")
let stick = JoystickControl()
for selectedAxis in [nil, 0, 2] as [Int?] {
    var original = JoystickControl()
    original.axis = selectedAxis
    var constrained = original
    constrained.constrain()
    require(constrained == original, "Valid and legacy joystick axes must survive normalization unchanged")
    let persisted = try JSONDecoder().decode(JoystickControl.self, from: JSONEncoder().encode(constrained))
    require(persisted == original, "Unset and explicit joystick axes must survive persistence")
}
var invalidAxis = JoystickControl()
invalidAxis.axis = 99
invalidAxis.constrain()
require(invalidAxis.axis == 0, "Unsupported joystick axes must fall back to the left stick")
let correctedAxis = invalidAxis
invalidAxis.constrain()
require(invalidAxis == correctedAxis, "Joystick normalization must be idempotent")
require(stick.keys(dx: 0.05, dy: 0.05).isEmpty, "Stick deadzone releases all directions")
require(stick.keys(dx: -1, dy: 0) == ["Left"], "Stick cardinal direction")
require(stick.keys(dx: 1, dy: -1) == ["Right", "Up"], "Stick diagonals hold two directions")
require(stick.keys(dx: 0, dy: .nan).isEmpty, "Malformed joystick samples must release")
var floating = profile
floating.joystick?.mode = "floating"
floating.mouseEnabled = true
floating.constrain()
require(!floating.mouseEnabled, "Floating joystick and mouse cannot compete for screen drags")
let restoredFloating = try JSONDecoder().decode(ControlProfile.self, from: JSONEncoder().encode(floating))
require(restoredFloating == floating, "Floating mode and remapped directions must persist")
let fitted = GameViewport.frame(width: 390, height: 780, aspect: 16.0 / 9)
require(fitted.width == 390 && abs(fitted.height - 219.375) < 0.001 && fitted.y > 0, "Portrait fits a landscape game without cropping")
let tall = GameViewport.frame(width: 390, height: 780, aspect: 0.25)
require(tall.height == 780 && tall.width == 195 && tall.x > 0, "Tall games fit inside portrait width and height")
let landscape = GameViewport.frame(width: 780, height: 390, aspect: 16.0 / 9)
require(landscape.width == 780 && landscape.height == 390, "Landscape rendering bounds remain full size")
let displayBounds = CGRect(origin: .zero, size: CGSize(width: 844, height: 390))
let hardwareSafe = CGRect(origin: CGPoint(x: 47, y: 0), size: CGSize(width: 750, height: 369))
let protected = GameViewport.layout(in: displayBounds, safeArea: hardwareSafe, gameAspect: 16.0 / 9,
                                    settings: GameScreenFit(edges: .safeArea))
require(protected == hardwareSafe, "Landscape safe area keeps the game inside the asymmetric hardware insets")
let customFit = GameScreenFit(edges: .safeArea, aspect: .classic, scale: 0.8, margin: 10)
let customFrame = GameViewport.layout(in: displayBounds, safeArea: hardwareSafe, gameAspect: 16.0 / 9, settings: customFit)
let customRatio = Double(customFrame.width) / Double(customFrame.height)
let expectedHeight = Double(hardwareSafe.height - 20) * 0.8
require(hardwareSafe.contains(customFrame), "The custom viewport fits entirely inside the safe area")
require(abs(customRatio - 4.0 / 3.0) < 0.001, "The custom viewport keeps the selected 4:3 ratio")
require(abs(Double(customFrame.height) - expectedHeight) < 0.001, "Screen scale applies after the extra margin")
require(abs(customFrame.midX - hardwareSafe.midX) < 0.001, "Screen scale preserves the horizontal center")
require(abs(customFrame.midY - hardwareSafe.midY) < 0.001, "Screen scale preserves the vertical center")
let fullFrame = GameViewport.layout(in: displayBounds, safeArea: hardwareSafe, gameAspect: 4.0 / 3,
                                    settings: GameScreenFit(edges: .fullScreen))
require(fullFrame == displayBounds, "Full screen remains an explicit opt-out of hardware insets")
let screenFitData = try JSONEncoder().encode(customFit)
let restoredScreenFit = try JSONDecoder().decode(GameScreenFit.self, from: screenFitData)
require(restoredScreenFit == customFit, "The independent screen fit choices persist in a game profile")
var olderDisplay = decoded
olderDisplay.displayInset = 12
require(olderDisplay.displayFit == GameScreenFit(margin: 12), "Existing per-game margins migrate without changing the default display treatment")
let toolWire = Data("{\"object\":\"18446744073709551615\",\"path\":[{\"kind\":\"property\",\"name\":\"money\"}],\"label\":\"/root/Game.money\",\"type\":\"int\",\"value\":\"9223372036854775807\"}".utf8)
let stat = try JSONDecoder().decode(ToolStat.self, from: toolWire)
require(stat.object == "18446744073709551615" && stat.value == "9223372036854775807", "Game tools must preserve 64-bit identifiers and integer text")
let statReloaded = try JSONDecoder().decode(ToolStat.self, from: JSONEncoder().encode(stat))
require(statReloaded == stat && statReloaded.id == stat.id, "Stat references round trip without changing paths")
require(decoded.pack.scriptVersions == nil, "Old manifests must migrate without script-version metadata")
print("Control profile migration, persisted layouts, key mappings, save preservation and compatibility gating passed")

// Archive importer and save-vault checks run with the actual native MiniZip
// bridge on macOS, including streamed APK wrapping and ordinary ZIP exchange.
do {
    let archiveRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: archiveRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: archiveRoot) }
    let gameID = UUID(), savesRoot = archiveRoot.appendingPathComponent("Saves")
    let gameSaves = savesRoot.appendingPathComponent(gameID.uuidString)
    try FileManager.default.createDirectory(at: gameSaves, withIntermediateDirectories: true)
    let save = gameSaves.appendingPathComponent("save.json")
    try Data("{\"money\":55}".utf8).write(to: save)
    try Data("private diagnostic text".utf8).write(to: gameSaves.appendingPathComponent("player.log"))
    try FileManager.default.createDirectory(at: gameSaves.appendingPathComponent("shader_cache"), withIntermediateDirectories: true)
    try Data("rebuildable GPU cache".utf8).write(to: gameSaves.appendingPathComponent("shader_cache/test.bin"))
    try FileManager.default.createDirectory(at: gameSaves.appendingPathComponent("slots/empty"), withIntermediateDirectories: true)
    let vault = SaveVault(root: archiveRoot.appendingPathComponent("Backups"), saves: savesRoot)
    let expectedSaveBytes = Int64(Data("{\"money\":55}".utf8).count)
    let included = try SafeFiles.children(gameSaves, excluding: ["player.log", "shader_cache"])
    require(included.map { $0.1 } == ["save.json"], "Canonical save paths must preserve relative names and exclusions: \(included.map { $0.1 })")
    // Reproduce /var -> /private/var independently of the runner's temp path.
    // Ancestor aliases are allowed; links inside the save tree remain forbidden.
    let alias = archiveRoot.appendingPathComponent("save-parent-alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: savesRoot)
    let aliasedSaves = alias.appendingPathComponent(gameID.uuidString)
    var aliasedDirectories: [String] = []
    let aliasedFiles = try SafeFiles.children(aliasedSaves, excluding: ["player.log", "shader_cache"], directory: { aliasedDirectories.append($0) })
    require(aliasedFiles.map { $0.1 } == ["save.json"], "Ancestor aliases must not corrupt filenames or bypass exclusions")
    require(Set(aliasedDirectories) == Set(["slots", "slots/empty"]), "Directory names must remain relative through ancestor aliases")
    let copied = archiveRoot.appendingPathComponent("alias-copy")
    let copiedBytes = try SafeFiles.copyTree(aliasedSaves, to: copied, excluding: ["player.log", "shader_cache"])
    let copiedSave = try Data(contentsOf: copied.appendingPathComponent("save.json"))
    require(copiedBytes == expectedSaveBytes && copiedSave == Data("{\"money\":55}".utf8), "Copying through an ancestor alias must retain exact save bytes")
    let copiedFiles = try SafeFiles.children(copied)
    require(copiedFiles.map { $0.1 } == ["save.json"], "Excluded files must not be copied through ancestor aliases")
    let original = try vault.backup(gameID, label: "Manual")
    require(original.bytes == expectedSaveBytes, "Save backups must omit logs and rebuildable shader caches: expected \(expectedSaveBytes), got \(original.bytes)")
    try Data("{\"money\":99}".utf8).write(to: save)
    try vault.restore(gameID, snapshot: original)
    let restored = try String(contentsOf: save, encoding: .utf8)
    require(restored.contains("55"), "Restore must recover original progress")
    require(FileManager.default.fileExists(atPath: gameSaves.appendingPathComponent("slots/empty").path), "Backup restoration must retain empty save directories")
    let restoreHistory = try vault.snapshots(gameID)
    require(restoreHistory.count == 2, "Restore must also preserve the replaced progress")
    let zip = archiveRoot.appendingPathComponent("saves.zip")
    try vault.export(gameID, to: zip)
    try Data("{\"money\":1}".utf8).write(to: save)
    try vault.importArchive(gameID, source: zip)
    let importedPreview = try vault.preview(gameID, name: "save.json")
    require(importedPreview.contains("55"), "Save ZIP transfer round trips original bytes")
    require(FileManager.default.fileExists(atPath: gameSaves.appendingPathComponent("slots/empty").path), "Save ZIP transfer must retain empty directories")
    for _ in 0..<7 { _ = try vault.backup(gameID, label: "Automatic: test") }
    let automatic = try vault.snapshots(gameID).filter { $0.label.hasPrefix("Automatic:") }
    require(automatic.count == 5, "Automatic retention keeps five; manual backups are separate")
    try vault.restore(gameID, snapshot: automatic[automatic.count - 1])
    let restoredOldest = try vault.preview(gameID, name: "save.json")
    require(restoredOldest.contains("55"), "Restoring the oldest automatic backup must stage it before retention prunes it")
    let link = gameSaves.appendingPathComponent("escape")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: archiveRoot)
    let partial = try vault.backup(gameID, label: "Skip symbolic links")
    require(partial.omittedLinks == ["escape"], "Backing up regular files records and skips an external link")
    try FileManager.default.removeItem(at: link)
    let project = archiveRoot.appendingPathComponent("project.godot")
    try Data("config_version=4\n".utf8).write(to: project)
    let apk = archiveRoot.appendingPathComponent("legacy.apk")
    try GPArchive.create(apk.path, files: [project.path], names: ["assets/project.godot"])
    let wrapped = archiveRoot.appendingPathComponent("legacy.pck")
    _ = try PackageImport.prepare(apk, destination: wrapped)
    let legacy = try PCKInspector.inspect(wrapped)
    require(legacy.major == 3 && legacy.format == 1, "Plaintext Godot 3 APK assets use the matching pack family")
    let executable = archiveRoot.appendingPathComponent("game.exe")
    let bytes = try Data(contentsOf: wrapped)
    var size = UInt64(bytes.count).littleEndian
    var embedded = Data("not an executable; original test fixture\n".utf8) + bytes
    embedded += withUnsafeBytes(of: &size) { Data($0) }; embedded += Data("GDPC".utf8)
    try embedded.write(to: executable)
    let extracted = archiveRoot.appendingPathComponent("extracted.pck")
    _ = try PackageImport.prepare(executable, destination: extracted)
    let extractedBytes = try Data(contentsOf: extracted)
    require(extractedBytes == bytes, "Embedded-PCK import must preserve every pack byte")
    let apk4 = URL(fileURLWithPath: "build/archive-tests/movement-assets.apk")
    if FileManager.default.fileExists(atPath: apk4.path) {
        let output = URL(fileURLWithPath: "build/archive-tests/imported-apk.pck")
        _ = try PackageImport.prepare(apk4, destination: output, engineHint: 4)
        let metadata = try PCKInspector.inspect(output)
        require(metadata.major == 4 && metadata.nativeFiles == nil, "APK import must omit non-asset Android native libraries")
    }
    for name in ControlProfile.presetNames {
        var preset = ControlProfile.preset(name); preset.constrain()
        let migrated = try JSONDecoder().decode(ControlProfile.self, from: JSONEncoder().encode(preset))
        require(migrated == preset, "Shared presets and optional input/accessibility fields must round trip")
    }
    let analog = JoystickControl().analog(dx: 0.7, dy: 0)
    require(analog.0 > 0 && analog.0 < 1 && analog.1 == 0, "Analog sticks retain intermediate strength")
}
print("Native archives, APK assets, embedded PCKs, save backup/restore/transfer/retention and analog/control presets passed")

if CommandLine.arguments.contains("--rar") {
    let fs = FileManager.default
    let source = URL(fileURLWithPath: "build/archive-tests")
    let root = fs.temporaryDirectory.appendingPathComponent("hollow-rar-test-\(UUID().uuidString)")
    try fs.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fs.removeItem(at: root) }
    let original = try Data(contentsOf: URL(fileURLWithPath: "build/proof/movement.pck"))
    for name in ["standalone-rar4", "embedded-rar5"] {
        let archive = source.appendingPathComponent(name + ".rar")
        let pack = root.appendingPathComponent(name + ".pck")
        var selected = ""
        let note = try PackageImport.prepare(archive, destination: pack, selected: { selected = $0 })
        let prepared = try PackageImport.inspectPrepared(pack, source: archive, note: note)
        let extracted = try Data(contentsOf: pack)
        let companions = GameFiles.staging(for: pack)
        let map = try Data(contentsOf: companions.appendingPathComponent("Maps/level.txt"))
        require(prepared.pack.major == 4 && extracted == original, "RAR imports preserve the game pack")
        require(selected == (name == "standalone-rar4" ? "Game/Main.pck" : "Game/Main.exe"), "RAR receipts identify the main file")
        require(map == Data("companion".utf8), "RAR imports preserve companion paths and bytes")
        require(!fs.fileExists(atPath: companions.appendingPathComponent("ignored.exe").path) &&
                !fs.fileExists(atPath: companions.appendingPathComponent("ignored.so").path), "Ignore native executable companions")
    }
    let unsafe = source.appendingPathComponent("unsafe-rar5.rar")
    let pack = root.appendingPathComponent("unsafe.pck")
    do {
        _ = try PackageImport.prepare(unsafe, destination: pack)
        require(false, "Reject RAR traversal paths")
    } catch let error as PackError {
        require(error.localizedDescription.contains("Unsafe RAR file path"), "Report RAR traversal before writing files")
    }
    require(!fs.fileExists(atPath: pack.path), "Unsafe RARs must not write a staged pack")
    print("RAR4 standalone pack, RAR5 embedded pack, companion files and unsafe path rejection passed")
}

do {
    let incoming = temporary.appendingPathComponent("incoming-assets")
    let content = temporary.appendingPathComponent("game-assets")
    try FileManager.default.createDirectory(at: incoming.appendingPathComponent("data/maps"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: content.appendingPathComponent("data/maps"), withIntermediateDirectories: true)
    try Data("old map".utf8).write(to: content.appendingPathComponent("data/maps/level.cfg"))
    try Data("keep".utf8).write(to: content.appendingPathComponent("unrelated.txt"))
    try Data("new map".utf8).write(to: incoming.appendingPathComponent("data/maps/level.cfg"))
    try Data("new file".utf8).write(to: incoming.appendingPathComponent("added.txt"))
    do {
        try GameFiles.merge(incoming, into: content) { throw PackError.invalid("Simulated manifest failure") }
        fatalError("Failed companion import did not roll back")
    } catch {}
    let restoredMap = try String(contentsOf: content.appendingPathComponent("data/maps/level.cfg"), encoding: .utf8)
    require(restoredMap == "old map" && !FileManager.default.fileExists(atPath: content.appendingPathComponent("added.txt").path), "Asset replacement rolls back together when commit fails")
    try Data("new map".utf8).write(to: incoming.appendingPathComponent("data/maps/level.cfg"))
    try GameFiles.merge(incoming, into: content)
    let newMap = try String(contentsOf: content.appendingPathComponent("data/maps/level.cfg"), encoding: .utf8)
    require(newMap == "new map" && FileManager.default.fileExists(atPath: content.appendingPathComponent("unrelated.txt").path), "Companion updates preserve unrelated files and folder layout")
    require(!GameFiles.safe("../outside") && !GameFiles.safe("/absolute") && !GameFiles.safe("data\\escape"), "Companion paths reject traversal and absolute paths")
    require(!GameFiles.installable("bin/windows/ffmpeg.exe") && GameFiles.installable("data/maps/song.ogg"), "Asset imports retain data without installing desktop programs")
    require(reopened.gameFilesURL(reopened.games[0]) != reopened.saveURL(reopened.games[0]), "Companion assets and saves use separate roots")
    var gestures = TouchGestures(); gestures.enabled = true; gestures.twoFingerDrag = true; gestures.twoFingerDoubleTap = "Mouse Right"
    let decoded = try JSONDecoder().decode(TouchGestures.self, from: JSONEncoder().encode(gestures))
    require(decoded.twoFingerDrag == true && decoded.twoFingerDoubleTap == "Mouse Right", "Drag and double-tap choices persist")
}

do {
    let source = temporary.appendingPathComponent("steam-download")
    let companionName = "data_Game_windows_x86_64/Steam_API64.DLL"
    let invalidName = "fake/steam_api64.dll"
    let dll = source.appendingPathComponent(companionName)
    let invalid = source.appendingPathComponent(invalidName)
    for file in [dll, invalid] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    var pe = Data(repeating: 0, count: 152)
    pe[0] = 0x4d; pe[1] = 0x5a; pe[60] = 128
    pe[128] = 0x50; pe[129] = 0x45
    pe[132] = 0x64; pe[133] = 0x86; pe[151] = 0x20
    try pe.write(to: dll)
    try Data(repeating: 0xff, count: pe.count).write(to: invalid)

    let folderOutput = temporary.appendingPathComponent("steam-folder-output")
    try GameFiles.copyCompanions(from: source, to: folderOutput, excluding: [])
    let zip = temporary.appendingPathComponent("steam-companions.zip")
    try GPArchive.create(zip.path, files: [dll.path, invalid.path], names: [companionName, invalidName])
    let zipOutput = temporary.appendingPathComponent("steam-zip-output")
    try GameFiles.extract(zip, entries: PackageImport.entries(zip), prefix: "", to: zipOutput)
    for output in [folderOutput, zipOutput] {
        let preserved = try Data(contentsOf: output.appendingPathComponent(companionName))
        require(preserved == pe && !GameFiles.externalAssembly(in: output), "Keep the original Steam DLL as data in both import paths")
        require(!FileManager.default.fileExists(atPath: output.appendingPathComponent(invalidName).path), "Reject non-PE data named like the Steam DLL")
    }
}

do {
    let folder=URL(fileURLWithPath:"build/archive-tests")
    let pack=folder.appendingPathComponent("encrypted-fixture.pck")
    let recovered=try ExecutableImport.recover(executable:folder.appendingPathComponent("original-fixture.exe"),pack:pack)
    require(recovered.0.major == 3 && recovered.0.encryptedScriptCount == 1 && recovered.0.scriptVersions == [13],"Actual PE discovery and AES validation must accept the original encrypted-script fixture")
    require(recovered.1 == Data((0..<32).map { UInt8($0) }),"Recovered fixture key must match its original runtime data")
    do { _ = try ExecutableImport.inspect(pack,key:Data(repeating:0,count:32)); fatalError("Mismatched executable key accepted") } catch {}
    do { _ = try ExecutableImport.inspect(pack,key:nil); fatalError("Encrypted scripts accepted without original runtime") } catch {}
    var controls=ControlProfile.legacy(directions:"arrows",extras:"")
    var first=JoystickControl();first.identifier=UUID();first.mode="floating";first.zone="left"
    first.up="F13"
    var second=JoystickControl();second.identifier=UUID();second.mode="floating";second.zone="right";second.axis=2
    controls.joystick=first;controls.additionalJoysticks=[second];controls.controller=ControllerProfile();controls.gestures=TouchGestures()
    controls.controller?.enabled=true;controls.controller?.rightMode="mouse";controls.controller?.bindings["A"]="Mouse Left"
    controls.constrain()
    let decoded=try JSONDecoder().decode(ControlProfile.self,from:JSONEncoder().encode(controls))
    require(decoded == controls && decoded.sticks.count == 2 && decoded.sticks[0].up == "F13","Multiple stick identities, custom keys, controller mappings and gestures must persist")
    require(decoded.controller?.mouseEnabled == true && decoded.controller?.target("A") == "Mouse Left","Controller stick mouse and click mappings persist")
    var duplicateControls = decoded
    duplicateControls.buttons[0].id = first.id
    duplicateControls.buttons.append(duplicateControls.buttons[0])
    duplicateControls.additionalJoysticks = [first, second, second]
    duplicateControls.constrain()
    require(duplicateControls.buttons.count == decoded.buttons.count && duplicateControls.sticks.map(\.id) == [first.id, second.id], "Button and stick IDs must be deduplicated independently, retaining distinct control kinds sharing an ID")
    require(duplicateControls.buttons[0].id == duplicateControls.sticks[0].id, "A button ID must not remove a joystick with the same ID")
    let neutral=decoded.controller!.stick(0.01,0)
    let moving=decoded.controller!.stick(0.7,0)
    require(neutral.0 == 0 && moving.0 > 0 && moving.0 < 1,"Physical controller deadzone retains analog strength")
    var controllerWheel = decoded.controller!
    controllerWheel.leftMode = "wheel"
    controllerWheel.wheelRate = 40
    controllerWheel.reverseWheel = true
    controllerWheel.bindings["R3"] = ControllerShortcut.pause.rawValue
    controllerWheel.constrain()
    let reopenedWheel = try JSONDecoder().decode(ControllerProfile.self, from: JSONEncoder().encode(controllerWheel))
    require(reopenedWheel == controllerWheel && reopenedWheel.usesWheel && reopenedWheel.wheelRate == 30, "Wheel rate, direction and controller shortcuts persist safely")
    var wheelMotion = ControllerWheelMotion()
    require(wheelMotion.steps(tilt: -1, elapsed: 0.05, rate: 20, reverse: false) == 1, "A new controller deflection responds immediately")
    require(wheelMotion.steps(tilt: -1, elapsed: 0.025, rate: 20, reverse: false) == 0 && wheelMotion.steps(tilt: -1, elapsed: 0.025, rate: 20, reverse: false) == 1, "Continued wheel scrolling respects the configured rate")
    require(wheelMotion.steps(tilt: 0, elapsed: 0.05, rate: 20, reverse: false) == 0 && wheelMotion.steps(tilt: -1, elapsed: 0.05, rate: 20, reverse: true) == -1, "Centering the stick clears the wheel and reversal changes direction")
    var shortcutEdges = ControllerShortcutEdges()
    require(shortcutEdges.presses([.menu]).isEmpty && shortcutEdges.presses([]).isEmpty, "A held button at connection does not trigger a shortcut")
    require(shortcutEdges.presses([.menu]) == [.menu] && shortcutEdges.presses([.menu]).isEmpty, "An ongoing menu press fires once")
    _ = shortcutEdges.presses([])
    require(shortcutEdges.presses([.menu]) == [.menu], "Releasing the button allows the next menu press")
    let storedGame=reopened.games[0]
    let privateFolder=reopened.directory(storedGame.id)
    try FileManager.default.createDirectory(at:privateFolder,withIntermediateDirectories:true)
    let privateKeyFile=privateFolder.appendingPathComponent("script-key.bin")
    try recovered.1!.write(to:privateKeyFile)
    let storedKey=try reopened.scriptKey(storedGame)
    require(storedKey == recovered.1,"Private key is read for the same stable game identity")
    try Data(repeating:0,count:33).write(to:privateKeyFile)
    do { _ = try reopened.scriptKey(storedGame); fatalError("Oversized private key accepted") } catch {}
    try FileManager.default.removeItem(at:privateKeyFile)
    var pinGame=storedGame
    pinGame.savedCheats=[SavedCheat(name:"Coins",label:"/root/Game.coins",type:"int",value:"10")]
    reopened.update(pinGame)
    pinGame.savedCheats?[0].value="9223372036854775807"
    reopened.update(pinGame)
    let editedPins=GameLibrary(storageRoot:storage,savesRoot:temporary.appendingPathComponent("Saves"))
    require(editedPins.games[0].savedCheats?[0].value == "9223372036854775807","Editing a pinned value persists exact integer text")
}
print("Original EXE key discovery, real AES validation, multiple sticks and controller profile persistence passed")

do {
    let folder = URL(fileURLWithPath: "build/archive-tests")
    let zip = temporary.appendingPathComponent("encrypted-game.zip")
    let pack = folder.appendingPathComponent("encrypted-fixture.pck")
    let executable = folder.appendingPathComponent("original-fixture.exe")
    var wrong = try Data(contentsOf: executable)
    wrong.replaceSubrange(0x800..<0x820, with: Data(repeating: 0, count: 32))
    let unrelated = temporary.appendingPathComponent("unrelated.exe")
    try wrong.write(to: unrelated)
    try GPArchive.create(zip.path, files: [pack.path, unrelated.path, executable.path], names: ["download/game.pck", "download/a.exe", "download/z.EXE"])
    let prepared = temporary.appendingPathComponent("zip-game.pck")
    let note = try PackageImport.prepare(zip, destination: prepared)
    let imported = try PackageImport.inspectPrepared(prepared, source: zip, note: note)
    require(imported.key == Data((0..<32).map { UInt8($0) }) && imported.pack.encryptedScriptCount == 1, "ZIP import must skip a mismatched EXE and recover from the matching original EXE")
    require(imported.note?.contains("EXE found in ZIP") == true, "ZIP key recovery must be visible in import metadata")
    let copied = try Data(contentsOf: prepared)
    let original = try Data(contentsOf: pack)
    require(copied == original, "ZIP recovery must not rewrite game data")
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: temporary.path).filter { $0.hasPrefix("original-") }
    require(leftovers.isEmpty, "Candidate executables must be removed after ZIP inspection")
    let noEXE = temporary.appendingPathComponent("missing-exe.zip")
    try GPArchive.create(noEXE.path, files: [pack.path], names: ["nested/game.pck"])
    do { _ = try PackageImport.inspectPrepared(prepared, source: noEXE, note: nil); fatalError("Encrypted ZIP without an EXE accepted") }
    catch { require(error.localizedDescription.contains("ZIP") && error.localizedDescription.contains("EXE"), "Missing ZIP companion must have an actionable error") }
    let retained = try PackageImport.inspectPrepared(prepared, source: noEXE, note: nil, existingKey: imported.key)
    require(retained.key == imported.key, "Replacing an encrypted game may reuse its validated private key")
    let mismatch = temporary.appendingPathComponent("mismatch.zip")
    try GPArchive.create(mismatch.path, files: [pack.path, unrelated.path], names: ["game.pck", "game.exe"])
    do { _ = try PackageImport.inspectPrepared(prepared, source: mismatch, note: nil); fatalError("Mismatched ZIP pair accepted") }
    catch { require(error.localizedDescription.contains("No matching script key"), "Mismatched ZIP pair must be refused") }
}
print("ZIP-contained EXE/PCK recovery, wrong/missing companion rejection and original byte preservation passed")

do {
    let fixtures = URL(fileURLWithPath: "build/archive-tests")
    let key = Data((0..<32).map { UInt8($0) })
    let executable = fixtures.appendingPathComponent("original4-fixture.exe")
    for mode in ["directory", "files", "both"] {
        let pack = fixtures.appendingPathComponent("encrypted4-\(mode).pck")
        let original = try Data(contentsOf: pack)
        do { _ = try ExecutableImport.inspect(pack, key: nil); fatalError("Godot 4 encrypted pack accepted without a key") } catch {}
        do { _ = try ExecutableImport.inspect(pack, key: Data(repeating: 0, count: 32)); fatalError("Wrong Godot 4 key accepted") } catch {}
        let result = try ExecutableImport.recover(executable: executable, pack: pack)
        require(result.1 == key && result.0.major == 4 && result.0.needsKey, "Original Godot 4 EXE must recover directory-only, asset-only and combined encryption")
        require(result.0.encryptedDirectory == (mode != "files"), "Directory encryption is recorded independently from asset encryption")
        let after = try Data(contentsOf: pack)
        require(after == original, "Godot 4 recovery must preserve every original game byte")
        var corrupt = original
        if mode != "files" {
            let directory = original[32..<40].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
            corrupt[Int(directory) + 44] ^= 1
            let broken = temporary.appendingPathComponent("corrupt4.pck"); try corrupt.write(to: broken)
            do { _ = try ExecutableImport.inspect(broken, key: key); fatalError("Corrupt encrypted directory accepted") } catch {}
        }
        let zip = temporary.appendingPathComponent("encrypted4-\(mode).zip")
        try GPArchive.create(zip.path, files: [pack.path, executable.path], names: ["game/Game.pck", "game/Game.exe"])
        let copied = temporary.appendingPathComponent("copy4-\(mode).pck")
        let note = try PackageImport.prepare(zip, destination: copied)
        let prepared = try PackageImport.inspectPrepared(copied, source: zip, note: note)
        require(prepared.key == key && prepared.pack.needsKey, "ZIP import must recover Godot 4 encrypted directories and assets")
        let retained = try PackageImport.inspectPrepared(copied, source: zip, note: note, existingKey: key)
        require(retained.key == key, "Directory-only keys must survive reimport and compatibility rechecks")
    }
    do {
        _ = try ExecutableImport.recover(executable: executable, pack: fixtures.appendingPathComponent("encrypted4-csharp.pck"))
        fatalError("C# game accepted before the managed runtime is integrated")
    } catch {
        require(error.localizedDescription.contains("unlocked") && error.localizedDescription.contains("C#/.NET"), "A successfully unlocked C# game must report the real remaining runtime blocker")
    }
}
print("Godot 4 encrypted directory/assets, real AES-CFB integrity, original EXE/ZIP recovery and key persistence passed")

do {
    let fixtures = URL(fileURLWithPath: "build/archive-tests")
    let original = fixtures.appendingPathComponent("encrypted4-external.pck")
    let executable = fixtures.appendingPathComponent("original4-fixture.exe")
    let dll = temporary.appendingPathComponent("Game.dll")
    try Data("Assembly presence fixture; never executed".utf8).write(to: dll)
    for prefix in ["", "download/"] {
        let archive = temporary.appendingPathComponent("external-\(UUID().uuidString).zip")
        try GPArchive.create(archive.path, files: [original.path, executable.path, dll.path], names: [prefix + "Game.pck", prefix + "Game.exe", prefix + "data_Game_windows_x86_64/Game.dll"])
        let copied = temporary.appendingPathComponent("external-\(UUID().uuidString).pck")
        let note = try PackageImport.prepare(archive, destination: copied)
        require(GameFiles.externalAssembly(in: GameFiles.staging(for: copied)), "Root and nested ZIPs must stage external game assemblies before key recovery")
        let result = try PackageImport.inspectPrepared(copied, source: archive, note: note, allowDotnet: true)
        require(result.pack.requiresDotnet == true && result.key == Data((0..<32).map { UInt8($0) }), "Complete encrypted Windows C# ZIP must import with its actual key and external assembly")
    }
    let folder = temporary.appendingPathComponent("loose-Windows-game")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("data_Game_windows_x86_64"), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: original, to: folder.appendingPathComponent("Game.pck"))
    try FileManager.default.copyItem(at: executable, to: folder.appendingPathComponent("Game.exe"))
    try FileManager.default.copyItem(at: dll, to: folder.appendingPathComponent("data_Game_windows_x86_64/Game.dll"))
    let folderPack = temporary.appendingPathComponent("folder-copy.pck")
    let folderNote = try PackageImport.prepare(folder, destination: folderPack)
    let folderResult = try PackageImport.inspectPrepared(folderPack, source: folder, note: folderNote, allowDotnet: true)
    require(folderResult.pack.requiresDotnet == true && folderResult.key == Data((0..<32).map { UInt8($0) }), "Complete folder import must preserve external C# assemblies and recover the original key")
    do {
        _ = try ExecutableImport.recover(executable: executable, pack: original, allowDotnet: true)
        fatalError("Missing external C# assembly accepted")
    } catch {
        require(error.localizedDescription.contains("unlocked") && error.localizedDescription.contains("data_"), "A verified key must expose the missing assembly error instead of claiming no matching key")
    }
}
print("Root/nested encrypted Windows C# ZIPs, external assembly staging and verified-key diagnostics passed")

do {
    let identity = UUID(), base = temporary.appendingPathComponent("TextSaves")
    let gameFolder = base.appendingPathComponent(identity.uuidString)
    try FileManager.default.createDirectory(at: gameFolder, withIntermediateDirectories: true)
    let file = gameFolder.appendingPathComponent("stats.json")
    let original = "{\"money\":10,\"large\":9223372036854775807}"
    try Data(original.utf8).write(to: file)
    let vault = SaveVault(root: temporary.appendingPathComponent("TextBackups"), saves: base)
    let formatted = try SaveTextFormat.json(original)
    require(formatted.contains("\n") && formatted.contains("9223372036854775807"), "Pretty printing must retain full 64-bit integers")
    let changed = "{\"money\":999,\"large\":9223372036854775807}"
    try vault.edit(identity, name: "stats.json", original: original, text: changed)
    let edited = try vault.preview(identity, name: "stats.json")
    let snapshots = try vault.snapshots(identity)
    require(edited == changed && snapshots.count == 1, "Text editing must write exact bytes and back up first")
    do { try vault.edit(identity, name: "stats.json", original: changed, text: "{broken"); fatalError("Invalid JSON accepted") } catch {}
    let afterInvalid = try vault.preview(identity, name: "stats.json")
    require(afterInvalid == changed, "Invalid JSON must leave the original save untouched")
    do { try vault.edit(identity, name: "stats.json", original: original, text: original); fatalError("Stale save edit accepted") } catch {}
    let beforeRestore = try vault.preview(identity, name: "stats.json")
    require(beforeRestore == changed, "Stale edits must not overwrite newer progress")
    try vault.restore(identity, snapshot: snapshots[0])
    let restored = try vault.preview(identity, name: "stats.json")
    require(restored == original, "The automatic pre-edit backup must restore the original save")
    try Data([0,1,2]).write(to: gameFolder.appendingPathComponent("state.sav"))
    do { try vault.edit(identity, name: "state.sav", original: "", text: "new"); fatalError("Binary save edited") } catch {}
    do { try vault.edit(identity, name: "../stats.json", original: "", text: "new"); fatalError("Save traversal accepted") } catch {}
}
print("Text save editing, JSON validation/formatting, stale-write rejection and backup restore passed")

do {
    let storage = temporary.appendingPathComponent("RecoveryLibrary"), saves = temporary.appendingPathComponent("RecoverySaves")
    let library = GameLibrary(storageRoot: storage, savesRoot: saves)
    var first = Game(id: UUID(), name: "Alpha", pack: pack)
    first.collection = "RPG"; first.lastPlayed = Date(timeIntervalSince1970: 10)
    var second = Game(id: UUID(), name: "Beta", pack: pack)
    second.favorite = true; second.lastPlayed = Date(timeIntervalSince1970: 20)
    try library.persist([first, second])
    require(LibraryQuery.games(library.games, search: " rpg ", collection: "", favoritesOnly: false, sort: .name).map(\.id) == [first.id], "Search must trim whitespace and include collections")
    require(LibraryQuery.games(library.games, search: "", collection: "", favoritesOnly: true, sort: .recent).map(\.id) == [second.id], "Favorite filtering must retain only favorites")
    require(LibraryQuery.games(library.games, search: "", collection: "", favoritesOnly: false, sort: .recent).map(\.id) == [second.id, first.id], "Recent sort must reflect play time")
    second.name = "Newest edit"; library.update(second)
    try Data("broken library index".utf8).write(to: storage.appendingPathComponent("library.json"))
    let recovered = GameLibrary(storageRoot: storage, savesRoot: saves)
    require(!recovered.readOnly && recovered.notice != nil && recovered.games.map(\.name) == ["Alpha", "Beta"], "A corrupt manifest must recover its previous valid copy without deleting game files")
    let unreadable = try FileManager.default.contentsOfDirectory(atPath: storage.path).filter { $0.hasPrefix("library-unreadable-") }
    require(unreadable.count == 1, "The unreadable manifest must be preserved during recovery")
    try FileManager.default.createDirectory(at: recovered.directory(first.id), withIntermediateDirectories: true)
    try Data("pack fixture".utf8).write(to: recovered.packURL(first))
    let saveFolder = recovered.saveURL(first)
    try FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)
    let saveFile = saveFolder.appendingPathComponent("progress.txt")
    try Data("keep progress".utf8).write(to: saveFile)
    _ = try recovered.vault.backup(first.id, label: "Manual backup")
    let manifest = storage.appendingPathComponent("library.json")
    let manifestBytes = try Data(contentsOf: manifest)
    try FileManager.default.removeItem(at: manifest)
    try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
    recovered.delete(first)
    require(recovered.games.count == 2 && FileManager.default.fileExists(atPath: recovered.packURL(first).path) && FileManager.default.fileExists(atPath: saveFile.path), "Failed manifest persistence must roll back game/save deletion")
    try FileManager.default.removeItem(at: manifest)
    try manifestBytes.write(to: manifest)
    recovered.delete(first)
    require(recovered.games.map(\.id) == [second.id] && !FileManager.default.fileExists(atPath: saveFolder.path), "Confirmed deletion must remove the selected game and its saves")
    let remaining = try recovered.vault.snapshots(first.id)
    require(remaining.isEmpty, "Confirmed deletion must also remove that game's backups")
    let backup = try JSONDecoder().decode([Game].self, from: Data(contentsOf: storage.appendingPathComponent("library.previous.json")))
    require(backup.map(\.id) == [second.id], "Manifest recovery must not resurrect a deliberately deleted game")
    var controls = ControlProfile.legacy(directions: "arrows", extras: "")
    var one = JoystickControl(); one.mode = "floating"; one.identifier = UUID()
    var two = one; two.identifier = UUID()
    controls.joystick = one; controls.additionalJoysticks = [two]
    controls.setMouseEnabled(true); controls.constrain()
    require(controls.mouseEnabled && controls.sticks.allSatisfy { $0.mode == "fixed" }, "Enabling touch mouse must convert every floating stick, not only the first")
}
print("Library recovery, filtering/sorting, deletion rollback and multi-stick mouse transition passed")

do {
    var gestures = TouchGestures(); gestures.edgeScroll = "right"; gestures.cameraLook = "right"; gestures.cameraButton = "none"
    gestures.scrollSpeed = 2; gestures.reverseScroll = true
    let decoded = try JSONDecoder().decode(TouchGestures.self, from: JSONEncoder().encode(gestures))
    require(decoded.cameraLook == "right" && decoded.cameraMouseButton == nil && decoded.edgeScroll == "right", "Camera and scroll choices persist")
    var motion = MouseWheelMotion()
    require(motion.steps(delta: 5, profile: decoded) == 0 && motion.steps(delta: 7, profile: decoded) == -1, "Small scroll motions accumulate with speed and reverse direction")
    require(abs(motion.steps(delta: 1_000_000, profile: decoded)) == 24 && motion.steps(delta: 0, profile: decoded) == 0, "Scroll jumps are bounded without delayed event flooding")
    gestures.scrollSpeed = .nan; gestures.edgeScrollWidth = .infinity; gestures.cameraLook = "bad"; gestures.constrain()
    require(gestures.scrollSpeed == 1 && gestures.edgeScrollWidth == 36 && gestures.cameraLook == nil, "Invalid gesture settings normalize safely")
    let identity = UUID(), saveBase = temporary.appendingPathComponent("PolicySaves"), backupBase = temporary.appendingPathComponent("PolicyBackups")
    let vault = SaveVault(root: backupBase, saves: saveBase)
    let folder = saveBase.appendingPathComponent(identity.uuidString)
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("logs"), withIntermediateDirectories: true)
    try Data("diagnostics only".utf8).write(to: folder.appendingPathComponent("logs/modloader.log"))
    let emptyBackup = try vault.automaticBackup(identity, event: "launch")
    require(emptyBackup == nil, "Diagnostics alone do not create empty automatic backups")
    try Data("progress".utf8).write(to: folder.appendingPathComponent("save.dat"))
    var policy = BackupPolicy(); policy.count = 2; policy.budgetMB = 64; policy.beforeLaunch = false; vault.setPolicy(identity, policy)
    let disabledBackup = try vault.automaticBackup(identity, event: "launch")
    require(disabledBackup == nil && vault.policy(identity).count == 2, "Optional launch backup and retention policy persist")
    _ = try vault.backup(identity, label: "Manual backup")
    for _ in 0..<4 { _ = try vault.automaticBackup(identity, event: "tools") }
    let snapshots = try vault.snapshots(identity)
    require(snapshots.count == 3 && snapshots.filter { $0.label.hasPrefix("Automatic:") }.count == 2, "Automatic retention never deletes manual backups")
    let sparse = folder.appendingPathComponent("large.dat")
    FileManager.default.createFile(atPath: sparse.path, contents: Data())
    let handle = try FileHandle(forWritingTo: sparse); try handle.truncate(atOffset: 65 * 1024 * 1024); try handle.close()
    do { _ = try vault.automaticBackup(identity, event: "tools"); preconditionFailure("Oversize automatic backup accepted") }
    catch { let remaining = try vault.snapshots(identity); require(remaining.count == 3, "Budget failure leaves previous backups intact") }
    UserDefaults.standard.removeObject(forKey: "hollowBackupPolicy.\(identity.uuidString)")
}

do {
    var gestures = TouchGestures()
    gestures.secondFingerClick = "right"; gestures.constrain()
    let decoded = try JSONDecoder().decode(TouchGestures.self, from: JSONEncoder().encode(gestures))
    require(decoded.secondFingerButton == 2, "Second-finger right click persists")
    gestures.secondFingerClick = "left"; gestures.constrain()
    require(gestures.secondFingerButton == 1, "Second-finger left click is supported")
    gestures.secondFingerClick = "unknown"; gestures.constrain()
    require(gestures.secondFingerButton == nil, "Unknown second-finger modes normalize to off")
    require(gestures.dragMouseButton == 1, "Existing drag profiles default to left click")
    gestures.twoFingerDrag = true; gestures.twoFingerDragButton = "right"
    let rightDrag = try JSONDecoder().decode(TouchGestures.self, from: JSONEncoder().encode(gestures))
    require(rightDrag.dragMouseButton == 2 && rightDrag.twoFingerDrag == true, "Right-button drag choice persists")
    gestures.twoFingerDragButton = "unknown"; gestures.constrain()
    require(gestures.twoFingerDragButton == nil && gestures.dragMouseButton == 1, "Invalid drag buttons normalize to left click")
    let status = try JSONDecoder().decode(ToolReply.self, from: Data("{\"ok\":true,\"fps\":60,\"frameMs\":16.6667,\"processMs\":2,\"physicsMs\":1,\"engineMemoryBytes\":1048576}".utf8))
    require(status.fps == 60 && status.engineMemoryBytes == 1_048_576 && status.processMs == 2, "Performance HUD decodes typed runtime metrics")
    let oldPin = try JSONDecoder().decode(SavedCheat.self, from: Data("{\"id\":\"00000000-0000-0000-0000-000000000001\",\"name\":\"Money\",\"label\":\"/root/Game.money\",\"type\":\"int\",\"value\":\"99\"}".utf8))
    require(oldPin.monitored == nil, "Existing pins migrate with the monitor off")
    var watchedPin = oldPin; watchedPin.monitored = true
    let watchedAgain = try JSONDecoder().decode(SavedCheat.self, from: JSONEncoder().encode(watchedPin))
    require(watchedAgain.monitored == true && watchedAgain.value == "99", "Monitor selection persists without changing the pinned edit value")
    var legacyBoolean = SavedCheat(name: "Flag", label: "/root/Game.flag", type: "bool", value: "True")
    require(legacyBoolean.editorValue == "true" && legacyBoolean.value == "True", "Godot 3 capitalized boolean pins must have a valid picker selection without rewriting the saved pin")
    legacyBoolean.editorValue = "false"
    require(legacyBoolean.value == "false", "Editing a migrated boolean pin updates its reusable value")
    let longPath = "/root/Game/VeryLongNodeName.player.relationships.money"
    var unnamed = SavedCheat(name: longPath, label: longPath, type: "int", value: "1234567890123456789", monitored: true)
    require(unnamed.displayName == "money", "Existing default names use the variable leaf instead of the entire structure")
    require(SavedCheat.defaultName(for: "/root/Game.inventory[2000]") == "inventory[2000]", "Default names retain useful array indices")
    unnamed.name = "  Spending Money  "
    let renamed = try JSONDecoder().decode(SavedCheat.self, from: JSONEncoder().encode(unnamed))
    require(renamed.displayName == "Spending Money" && renamed.label == longPath && renamed.value == "1234567890123456789" && renamed.monitored == true, "Renaming persists without altering target, value or monitor selection")
    unnamed.name = " \n "
    require(unnamed.displayName == "money", "Blank names fall back to a useful short label")
}

do {
    let state = GameToolsState()
    state.query = "money"; state.kind = "number"; state.comparison = "changed"
    state.consoleHistory = ["last expression"]
    let data = Data(#"{"ok":true,"searchStarted":true,"searchKind":"any","searchFilter":"","candidateCount":2505,"page":2,"pageCount":26,"searchSteps":1,"searchUndoCount":1,"rows":[{"object":"123","path":[{"kind":"property","name":"money"}],"label":"/root/Game.money","type":"int","value":"81","previous":"80","frozen":true}]}"#.utf8)
    let reply = try JSONDecoder().decode(ToolReply.self, from: data)
    require(state.receive(reply) && state.rows.first?.previous == "80" && state.rows.first?.frozen == true, "Search state retains typed baseline and freeze data")
    require(state.query == "money" && state.kind == "number" && state.comparison == "changed", "Reopening/refreshing never erases draft combined filters")
    require(state.candidateCount == 2505 && state.page == 2 && state.pageCount == 26, "Visible page is independent from complete candidate count")
    let failed = try JSONDecoder().decode(ToolReply.self, from: Data(#"{"ok":false,"message":"Invalid value"}"#.utf8))
    require(!state.receive(failed) && state.rows.count == 1 && state.candidateCount == 2505 && state.page == 2, "Failed searches leave existing candidates and page intact")
    state.scope = "456"
    require(state.scopeChanged, "Changing scope requires an explicit new search")
    state.receive(reply, restoreFilters: true)
    require(state.kind == "any" && state.query.isEmpty, "Undo can restore the native filter snapshot explicitly")
    let scene = try JSONDecoder().decode(ToolReply.self, from: Data(#"{"ok":true,"node":{"object":"123","name":"Button","path":"/root/Game/Button","className":"Button","scriptPath":"res://button.gd","scenePath":"","visible":true,"processing":false,"inputProcessing":true},"actions":[{"signal":"pressed","method":"buy","targetPath":"/root/Game","targetObject":"456"}]}"#.utf8))
    require(scene.node?.inputProcessing == true && scene.actions?.first?.method == "buy", "Inspector decodes real node and connected method information")

    let stored = temporary.appendingPathComponent("pin-order-library")
    var game = decoded
    let firstPin = SavedCheat(name: "Money", label: "/root/Game.money", type: "int", value: "99", monitored: true)
    let topPin = SavedCheat(name: "Flag", label: "/root/Game.flag", type: "bool", value: "true", monitored: false)
    game.savedCheats = [topPin, firstPin]
    try FileManager.default.createDirectory(at: stored, withIntermediateDirectories: true)
    try JSONEncoder().encode([game]).write(to: stored.appendingPathComponent("library.json"))
    let loaded = GameLibrary(storageRoot: stored, savesRoot: stored.appendingPathComponent("Saves"))
    require(loaded.games.first?.savedCheats?.map(\.id) == [topPin.id, firstPin.id], "Per-game pin ordering survives library reload")
    require(loaded.games.first?.savedCheats?.filter { $0.monitored == true }.map(\.id) == [firstPin.id], "Monitor displays only explicitly selected pins after reload")
    game.savedCheats = [firstPin, topPin]; loaded.update(game)
    let reordered = GameLibrary(storageRoot: stored, savesRoot: stored.appendingPathComponent("Saves"))
    require(reordered.games.first?.savedCheats?.map(\.id) == [firstPin.id, topPin.id] && reordered.games.first?.savedCheats?.last?.monitored == false, "Library update persists new pin ordering without changing monitor choices")
}
print("Persistent search state, pagination, scene inspector and pin ordering/selection passed")

do {
    let state = GameToolsState(); state.candidateCount = 123
    let busy = try JSONDecoder().decode(ToolReply.self, from: Data(#"{"ok":true,"searching":true}"#.utf8))
    let done = try JSONDecoder().decode(ToolReply.self, from: Data(#"{"ok":true,"searching":false,"snapshotCount":2505}"#.utf8))
    state.sceneReply = busy; state.activityReply = busy
    var calls = 0
    state.setInspectionActive(true, send: { _ in calls += 1; return done })
    let deadline = Date().addingTimeInterval(2)
    while calls < 2 && Date() < deadline { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(calls == 2 && state.activityReply?.searching == false && state.sceneReply?.searching == false && state.candidateCount == 123, "Scene jobs finish independently without consuming Search candidates")
    state.activityReply = busy; state.scheduleInspection(); state.setInspectionActive(false)
    _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
    require(calls == 2, "Closing tools invalidates queued scene work")
}

do {
    let state = GameToolsState()
    let numericPool = try JSONDecoder().decode(ToolReply.self, from: Data(#"{"ok":true,"searchStarted":true,"searchKind":"any","searchTypes":["number"],"candidateCount":200000,"rows":[{"object":"123","path":[{"kind":"property","name":"money"}],"label":"/root/Game.money","type":"int","value":"0"}]}"#.utf8))
    state.receive(numericPool)
    state.kind = "number"
    require(!state.needsNewSearch, "A supported type narrows the existing pool")
    state.kind = "bool"
    require(state.needsNewSearch, "Boolean searches must start fresh after a number-only pool, even if it was created with Any type")
    var mixed = numericPool; mixed.searchTypes = ["number", "bool"]
    state.receive(mixed)
    require(!state.needsNewSearch && state.rows.first?.type == "int", "Offscreen boolean candidates remain narrowable using whole-pool metadata, not visible rows")
    state.scope = "456"
    require(state.needsNewSearch, "A scope change explicitly searches the selected scene again")
    state.scope = ""
    var empty = ToolReply(ok: true, message: nil, rows: [], truncated: false, visited: nil, undoCount: nil)
    empty.searchStarted = true; empty.candidateCount = 0; empty.searchTypes = []
    state.receive(empty)
    require(state.needsNewSearch, "An empty result offers a fresh search rather than narrowing an empty set forever")
    var flags = mixed; flags.searchTypes = ["bool"]; flags.candidateCount = 200003
    state.receive(flags)
    require(!state.needsNewSearch && state.candidateTypes == ["bool"], "A boolean pool is retained for repeated change searches")
}
print("Boolean search type switching, offscreen type availability and empty-pool recovery passed")

do {
    func searchReply(busy: Bool, rows: [ToolStat]?, examined: Int) -> ToolReply {
        var reply = ToolReply(ok: true, message: nil, rows: rows, truncated: false, visited: nil, undoCount: nil)
        reply.searching = busy; reply.searchDiscovery = busy; reply.searchStarted = !busy
        reply.examined = examined; reply.workingMatches = busy ? 0 : 1; reply.candidateCount = busy ? 0 : 1
        return reply
    }
    let row = try JSONDecoder().decode(ToolStat.self, from: Data(#"{"object":"123","path":[{"kind":"property","name":"money"}],"label":"/root/Game.money","type":"int","value":"81"}"#.utf8))
    let state = GameToolsState()
    var calls = 0
    var progressOnlyCalls = 0
    var uiUpdates = 0
    let observer = state.$examined.sink { _ in uiUpdates += 1 }
    state.setSearchActive(true, send: { command in
        require(command["action"] as? String == "continue_search", "Search pump only advances its existing search")
        calls += 1
        if command["progressOnly"] as? Bool == true { progressOnlyCalls += 1 }
        return searchReply(busy: calls < 80, rows: calls == 80 ? [row] : nil, examined: calls * 512)
    })
    state.receive(searchReply(busy: true, rows: [row], examined: 0))
    require(state.rows == [row] && state.discovering, "Initial matches are usable before complete discovery")
    let started = Date()
    while state.searching && Date().timeIntervalSince(started) < 2 {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    require(!state.searching && calls == 80, "80 batches finish within 2 seconds; the old heartbeat needed at least 16 seconds")
    require(state.rows == [row] && state.hasSearch && !state.discovering, "Completion replaces preview with the final result")
    require(progressOnlyCalls > 0 && uiUpdates < calls / 2, "Progress work avoids per-batch row reads and excessive UI publications")
    let afterCompletion = calls
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    require(calls == afterCompletion, "Idle search schedules no additional engine work")
    observer.cancel()
    print("Search scheduling: 80 batches completed in \(Int(Date().timeIntervalSince(started) * 1000)) ms, \(uiUpdates) progress updates")

    let paused = GameToolsState()
    var resumedCalls = 0
    paused.setSearchActive(true, send: { _ in resumedCalls += 1; return searchReply(busy: false, rows: [], examined: 1) })
    paused.receive(searchReply(busy: true, rows: [row], examined: 0))
    paused.setSearchActive(false)
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    require(resumedCalls == 0 && paused.rows == [row] && paused.searching, "Backgrounding invalidates pending callbacks without discarding a search")
    paused.setSearchActive(true)
    let resumeDeadline = Date().addingTimeInterval(1)
    while paused.searching && Date() < resumeDeadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(resumedCalls == 1 && !paused.searching && paused.rows.isEmpty, "Foregrounding resumes once and an empty completed result clears preview rows")

    let cancelled = GameToolsState()
    var obsoleteCalls = 0
    cancelled.setSearchActive(true, send: { _ in obsoleteCalls += 1; return searchReply(busy: false, rows: [], examined: 0) })
    cancelled.receive(searchReply(busy: true, rows: [row], examined: 0))
    cancelled.receive(searchReply(busy: false, rows: [], examined: 0))
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    require(obsoleteCalls == 0, "Cancelling invalidates the queued callback before it can touch the engine")
}
print("Fast yielding search pump, progress throttling, preview retention and lifecycle cancellation passed")

do {
    let text = #"{"enabled":false,"money":1.0,"large":9007199254740993,"slots":["a",true,null],"a.b":5}"#
    let fields = try JSONSaveDocument.fields(text)
    let boolean = fields.first { $0.label == "$root.enabled" }!
    require(boolean.kind == "boolean" && boolean.value == "false", "JSON fields distinguish false from zero and text")
    let changed = try JSONSaveDocument.updating(text, field: boolean, value: "true")
    let parsed = try JSONSerialization.jsonObject(with: Data(changed.utf8)) as! [String: Any]
    require((parsed["large"] as! NSNumber).stringValue == "9007199254740993" && parsed["enabled"] as? Bool == true, "Editing booleans preserves large integer siblings")
    let money = fields.first { $0.label == "$root.money" }!
    let updatedMoney = try JSONSaveDocument.updating(text, field: money, value: "-12.5")
    let updatedMoneyFields = try JSONSaveDocument.fields(updatedMoney)
    require(updatedMoneyFields.first { $0.label == "$root.money" }?.value == "-12.5", "Numeric fields accept negative decimals")
    do { _ = try JSONSaveDocument.updating(text, field: money, value: "true"); fatalError("Boolean replaced a numeric field") } catch {}
    do { _ = try JSONSaveDocument.updating(changed, field: boolean, value: "false"); fatalError("Stale JSON edit accepted") } catch {}
    let arrayText = String(decoding: try JSONSerialization.data(withJSONObject: Array(0..<2505)), as: UTF8.self)
    let arrayFields = try JSONSaveDocument.fields(arrayText)
    require(arrayFields.count == 2505 && Set(arrayFields.map(\.id)).count == 2505, "JSON browser retains every field beyond 2000 with distinct paths")
    let threeD = ControlProfile.preset("3D - WASD + camera")
    require(threeD.joystick?.up == "W" && threeD.gestures?.cameraLook == "right" && threeD.mouseEnabled, "3D setup combines movement and right-side camera look")
    let touch = ControlProfile.preset("Touch / physical controller")
    require(touch.buttons.isEmpty && !touch.mouseEnabled && touch.sticks.isEmpty, "Native input preset avoids intercepting the game")
}

do {
    let base = temporary.appendingPathComponent("SaveBrowserChecks"), identity = UUID()
    let vault = SaveVault(root: base.appendingPathComponent("Backups"), saves: base.appendingPathComponent("Saves"))
    let folder = vault.saves.appendingPathComponent(identity.uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data([0, 255, 0, 1]).write(to: folder.appendingPathComponent("slot.sav"))
    try Data("{\"value\":1}".utf8).write(to: folder.appendingPathComponent("state.json"))
    let outside = base.appendingPathComponent("outside")
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("shader_cache"), withDestinationURL: outside)
    let snapshot = try vault.backup(identity, label: "Manual")
    require(snapshot.bytes == 15, "An excluded cache link is skipped without following it")
    try FileManager.default.removeItem(at: folder.appendingPathComponent("shader_cache"))
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("shader_cache"), withDestinationURL: base.appendingPathComponent("missing-cache"))
    let withBrokenCache = try SafeFiles.catalog(folder)
    require(withBrokenCache.count == 3 && withBrokenCache.first { $0.name == "shader_cache" }?.link == true, "Read-only catalogs retain dangling links without resolving the leaf")
    try vault.edit(identity, name: "state.json", original: "{\"value\":1}", text: "{\"value\":2}")
    let edited = try vault.preview(identity, name: "state.json")
    require(edited == "{\"value\":2}", "An excluded broken cache link does not block a backed-up save edit")
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("linked-save"), withDestinationURL: outside)
    let listed = try vault.browse(identity)
    require(listed.count == 3 && listed.first { $0.name == "slot.sav" }?.editable == false && listed.first { $0.name == "linked-save" }?.link == true, "Save browser lists binary files and links without pretending the folder is empty")
    let preview = try vault.preview(identity, name: "state.json")
    require(preview.contains("value"), "A separate link does not prevent reading a safe text file")
    let slots = folder.appendingPathComponent("saves")
    try FileManager.default.createDirectory(at: slots, withIntermediateDirectories: true)
    let largeSave = "{\"settings\":\"\(String(repeating: "x", count: 890_000))\",\"value\":1}"
    try Data(largeSave.utf8).write(to: slots.appendingPathComponent("save_12.json"))
    let mixed = try vault.browse(identity)
    require(mixed.first { $0.name == "saves/save_12.json" }?.editable == true, "A nested 890 KB save next to UUID-style links is visible and editable")
    let partial = try vault.backup(identity, label: "Manual")
    let archived = try vault.preview(identity, snapshot: partial, name: "saves/save_12.json")
    require(partial.omittedLinks == ["linked-save"] && archived == largeSave, "Partial backup preserves the nested save and skips the link")
    let newSave = largeSave.replacingOccurrences(of: "\"value\":1", with: "\"value\":2")
    try vault.edit(identity, name: "saves/save_12.json", original: largeSave, text: newSave)
    let afterEdit = try vault.preview(identity, name: "saves/save_12.json")
    require(afterEdit == newSave, "A regular nested slot can be edited without removing links")
    let automatic = try vault.automaticBackup(identity, event: "tools")
    require(automatic?.omittedLinks == ["linked-save"], "Tools backup records skipped links")
    do { try vault.restore(identity, snapshot: snapshot); fatalError("Restore removed a live link") }
    catch { require(error.localizedDescription.contains("linked-save"), "Whole-folder restore protects unresolved links") }
    do { try vault.restore(identity, snapshot: partial); fatalError("Partial snapshot replaced the save tree") }
    catch { require(error.localizedDescription.contains("skipped"), "Partial backup is available for browsing only") }
    var toolsPolicy = vault.policy(identity); toolsPolicy.beforeTools = false; vault.setPolicy(identity, toolsPolicy)
    let toolsBackup = try vault.automaticBackup(identity, event: "tools")
    require(toolsBackup == nil && vault.policy(identity).beforeLaunch, "Disabling the optional Tools backup leaves launch protection enabled")
}

do {
    let location = temporary.appendingPathComponent("OffloadLibrary")
    let library = GameLibrary(storageRoot: location, savesRoot: location.appendingPathComponent("Saves"))
    let fixture = URL(fileURLWithPath: "build/proof/movement.pck")
    library.importPack(fixture)
    var deadline = Date().addingTimeInterval(10)
    while library.importing && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(library.games.count == 1, "Offload fixture must import")
    var game = library.games[0]; game.notes = "keep notes"; game.controlProfile = .preset("3D - WASD + camera"); library.update(game)
    try FileManager.default.createDirectory(at: library.saveURL(game), withIntermediateDirectories: true)
    try Data("binary progress".utf8).write(to: library.saveURL(game).appendingPathComponent("progress.sav"))
    try FileManager.default.createDirectory(at: library.gameFilesURL(game), withIntermediateDirectories: true)
    try Data("custom map".utf8).write(to: library.gameFilesURL(game).appendingPathComponent("map.dat"))
    _ = try library.vault.backup(game.id, label: "Manual")
    library.offload(game)
    require(library.games[0].isOffloaded && !FileManager.default.fileExists(atPath: library.packURL(game).path), "Offload removes only installed data")
    require(FileManager.default.fileExists(atPath: library.saveURL(game).appendingPathComponent("progress.sav").path) && FileManager.default.fileExists(atPath: library.gameFilesURL(game).appendingPathComponent("map.dat").path), "Offload retains progress and companion files by default")
    let reopened = GameLibrary(storageRoot: location, savesRoot: library.saves)
    require(!reopened.readOnly && reopened.games[0].id == game.id && reopened.games[0].isOffloaded, "Offloaded state survives reopening")
    library.importPack(fixture, replacing: library.games[0])
    deadline = Date().addingTimeInterval(10)
    while library.importing && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(library.pendingImport != nil, "Reinstallation is reviewed before replacing files")
    library.confirmImport(backupSaves: false)
    deadline = Date().addingTimeInterval(10)
    while library.importing && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(!library.games[0].isOffloaded && library.games[0].id == game.id && library.games[0].notes == "keep notes" && library.games[0].controls == game.controls && FileManager.default.fileExists(atPath: library.packURL(game).path), "Reinstall preserves identity, notes, controls and progress")
    // Simulate a force-close between moving the pack and committing offload metadata.
    let interrupted = location.appendingPathComponent("offload-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: interrupted, withIntermediateDirectories: true)
    try JSONEncoder().encode(OffloadPlan(game: game.id, companions: false)).write(to: interrupted.appendingPathComponent("plan.json"))
    try FileManager.default.moveItem(at: library.packURL(game), to: interrupted.appendingPathComponent("0"))
    let recovered = GameLibrary(storageRoot: location, savesRoot: library.saves)
    require(!recovered.readOnly && FileManager.default.fileExists(atPath: recovered.packURL(game).path), "Interrupted uncommitted offload restores the original game data")
    try FileManager.default.createSymbolicLink(at: library.saveURL(game).appendingPathComponent("linked-progress"), withDestinationURL: library.gameFilesURL(game))
    try library.prepare(library.games[0])
    let launchSnapshots = try library.vault.snapshots(game.id)
    require(launchSnapshots.contains { $0.label == "Automatic: before launch" && $0.omittedLinks == ["linked-progress"] }, "Launch backup records skipped links")
    try FileManager.default.removeItem(at: library.saveURL(game).appendingPathComponent("linked-progress"))
    let backupRoot = library.vault.root.appendingPathComponent(game.id.uuidString)
    let savedBackups = location.appendingPathComponent("saved-backups-\(UUID().uuidString)")
    try FileManager.default.moveItem(at: backupRoot, to: savedBackups)
    defer {
        if FileManager.default.fileExists(atPath: savedBackups.path) {
            try? FileManager.default.removeItem(at: backupRoot)
            try? FileManager.default.moveItem(at: savedBackups, to: backupRoot)
        }
    }
    try Data("blocked".utf8).write(to: backupRoot)
    do { try library.prepare(library.games[0]); fatalError("Backup failure not surfaced before launch") }
    catch { require(error is LaunchPreparationError, "Only optional backup failure offers the launch-without-backup path") }
    try library.prepare(library.games[0], backupBeforeLaunch: false)
    try FileManager.default.removeItem(at: backupRoot)
    try FileManager.default.moveItem(at: savedBackups, to: backupRoot)
    library.importPack(URL(fileURLWithPath: "build/proof/counter.pck"), replacing: library.games[0])
    deadline = Date().addingTimeInterval(10)
    while library.importing && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(library.pendingImport != nil, "Replacement is staged before keeping a previous version")
    library.confirmImport(backupSaves: false, retainPrevious: true)
    deadline = Date().addingTimeInterval(10)
    while library.importing && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    require(library.games.count == 2 && library.games[0].id == game.id, "Replacement retains the old version as an independent entry")
    let previous = library.games[1]
    let previousSave = try Data(contentsOf: library.saveURL(previous).appendingPathComponent("progress.sav"))
    let previousPack = try Data(contentsOf: library.packURL(previous))
    let beforeUpdate = try Data(contentsOf: fixture)
    require(previous.id != game.id && previousSave == Data("binary progress".utf8) && previousPack == beforeUpdate,
            "Keeping a previous version pairs its unchanged pack with an independent copy of the save")
}
print("Public release: structured JSON, complete save browser, safe cache links, setup presets and offload/reinstall recovery passed")

do {
    func revision(_ parents: [UUID]) -> SaveSyncRevision {
        SaveSyncRevision(id: UUID(), parents: parents, fingerprint: String(repeating: "1", count: 64), created: Date(), archiveBytes: 10)
    }
    let base = revision([]), one = revision([]), two = revision([])
    let left = revision([base.id, one.id]), right = revision([base.id, two.id])
    var history = Dictionary(uniqueKeysWithValues: [base, one, two, left, right].map { ($0.id, $0) })
    require(Set(SaveSyncRevision.heads(history).map(\.id)) == [left.id, right.id], "Offline save edits produce two heads")
    let resolved = revision([left.id, right.id])
    history[resolved.id] = resolved
    require(SaveSyncRevision.heads(history).map(\.id) == [resolved.id], "A confirmed resolution joins both histories")
    require(resolved.descends(from: base.id, revisions: history), "Only descendants of the local baseline may be pulled automatically")
    let stage = temporary.appendingPathComponent("SaveSyncModel")
    let vault = SaveVault(root: stage.appendingPathComponent("Backups"), saves: stage.appendingPathComponent("Saves"))
    let source = UUID(), target = UUID()
    for id in [source, target] {
        try FileManager.default.createDirectory(at: vault.saves.appendingPathComponent(id.uuidString), withIntermediateDirectories: true)
    }
    let sourceFile = vault.saves.appendingPathComponent(source.uuidString).appendingPathComponent("save.json")
    let targetFile = vault.saves.appendingPathComponent(target.uuidString).appendingPathComponent("save.json")
    try Data("{\"level\":6}".utf8).write(to: sourceFile)
    try Data("{\"level\":4}".utf8).write(to: targetFile)
    let limit: UInt64 = 16 << 20
    guard let published = try vault.syncFingerprint(source, limit: limit),
          let prior = try vault.syncFingerprint(target, limit: limit) else { fatalError("Missing sync fingerprint") }
    let archive = stage.appendingPathComponent("transfer.zip")
    try vault.makeSyncArchive(source, archive: archive, expected: published, limit: limit)
    do {
        try vault.importSyncedArchive(target, source: archive, expectedLocal: published, expectedRemote: published, limit: limit)
        fatalError("A stale sync overwrote the local save")
    } catch {}
    let unchanged = try vault.syncFingerprint(target, limit: limit)
    require(unchanged == prior, "A conflicted sync leaves local progress as it was")
    try vault.importSyncedArchive(target, source: archive, expectedLocal: prior, expectedRemote: published, limit: limit)
    let updated = try vault.syncFingerprint(target, limit: limit)
    let backups = try vault.snapshots(target)
    require(updated == published && !backups.isEmpty, "A successful pull preserves a local backup")
}

do {
    var source = Game(id: UUID(), name: "Portable source", pack: pack)
    source.controlProfile = .preset("3D - WASD + camera"); source.renderer = "gl_compatibility"; source.orientation = "landscape"; source.frameLimit = 60
    source.savedCheats = [SavedCheat(name: "Coins", label: "/root/Game.coins", type: "int", value: "42", monitored: true)]
    let privateSetup = PortableGameSetup(game: source, includePins: false)
    require(privateSetup.pins.isEmpty, "Setup export omits pins unless requested")
    let encoded = try JSONEncoder().encode(PortableGameSetup(game: source, includePins: true))
    let portable = try PortableGameSetup.decode(encoded)
    var target = Game(id: UUID(), name: "Keep target name", pack: pack); target.notes = "private note"; target.renderer = "mobile"
    let applied = try portable.applying(to: target, controls: true, launch: false, pins: true, replacePins: false)
    require(applied.id == target.id && applied.name == target.name && applied.notes == target.notes && applied.renderer == "mobile", "Portable setup never changes identity, notes or unselected settings")
    require(applied.controls == source.controls && applied.savedCheats?.count == 1 && applied.savedCheats?.first?.monitored == false && applied.savedCheats?.first?.id != source.savedCheats?.first?.id, "Imported pins have fresh IDs and monitoring disabled")
    let duplicate = try portable.applying(to: applied, controls: false, launch: true, pins: true, replacePins: false)
    require(duplicate.savedCheats?.count == 1 && duplicate.renderer == source.renderer && duplicate.frameLimit == 60, "Setup merge avoids duplicate pin paths and applies selected launch preferences")
    var wrongFamily = target; wrongFamily.pack = PackInfo(format: 1, major: 3, minor: 6, patch: 3, fileCount: 1, byteCount: 1)
    do { _ = try portable.applying(to: wrongFamily, controls: false, launch: true, pins: false, replacePins: false); fatalError("Cross-engine renderer settings accepted") } catch {}
    var unsupported = portable; unsupported.schema = 999
    do { _ = try PortableGameSetup.decode(JSONEncoder().encode(unsupported)); fatalError("Unknown setup format accepted") } catch {}
    require(!String(decoding: encoded, as: UTF8.self).contains("private note"), "Portable setup does not export library notes")
}
print("Portable setup privacy, selective imports, pin identity, merge and runtime validation passed")

do {
    func little<T: FixedWidthInteger>(_ value: T) -> Data {
        var encoded = value.littleEndian
        return withUnsafeBytes(of: &encoded) { Data($0) }
    }
    let name = Data("res://project.binary".utf8)
    let base = UInt64(100 + 4 + name.count + 36)
    let prefix = Data(repeating: 0, count: 8192)
    var bytes = Data("GDPC".utf8)
    for number in [UInt32(2), 4, 1, 1, 0] { bytes.append(little(number)) }
    bytes.append(little(base + UInt64(prefix.count)))
    bytes.append(Data(repeating: 0, count: 64))
    bytes.append(little(UInt32(1)))
    bytes.append(little(UInt32(name.count))); bytes.append(name)
    bytes.append(little(UInt64(0))); bytes.append(little(UInt64(4)))
    bytes.append(Data(repeating: 0, count: 16)); bytes.append(little(UInt32(0)))
    bytes.append(Data("ECFG".utf8))
    let original = prefix + bytes + little(UInt64(bytes.count)) + Data("GDPC".utf8)
    let source = temporary.appendingPathComponent("legacy-absolute.exe")
    try original.write(to: source)
    let destination = temporary.appendingPathComponent("legacy-rebased.pck")
    let note = try PackageImport.prepare(source, destination: destination)
    let inspected = try PCKInspector.inspect(destination)
    require(inspected.version == "4.1.1" && note?.contains("corrected") == true, "Older embedded PCKs with EXE-relative assets import")
    bytes.replaceSubrange(24..<32, with: little(base))
    let actual = try Data(contentsOf: destination)
    let unchanged = try Data(contentsOf: source)
    require(actual == bytes && unchanged == original, "Rebasing modifies only the extracted pack header")
}

do {
    let fm = FileManager.default
    let sourceRoot = temporary.appendingPathComponent("library-transfer-source")
    let targetRoot = temporary.appendingPathComponent("library-transfer-target")
    let source = GameLibrary(storageRoot: sourceRoot, savesRoot: sourceRoot.appendingPathComponent("Saves"))
    let target = GameLibrary(storageRoot: targetRoot, savesRoot: targetRoot.appendingPathComponent("Saves"))
    var game = Game(id: UUID(), name: "Transfer saves", pack: pack)
    game.notes = "Private library note"; game.controlProfile = .preset("3D - WASD + camera")
    let save = source.saveURL(game)
    try fm.createDirectory(at: save, withIntermediateDirectories: true)
    try Data("save bytes".utf8).write(to: save.appendingPathComponent("state.sav"))
    let archive = temporary.appendingPathComponent("whole-library.zip")
    let skipped = try LibraryArchive.export([game], vault: source.vault, destination: archive)
    require(skipped.isEmpty, "Library export copies regular save files")
    let plan = try LibraryArchive.prepareRestore(archive, existing: [], saves: target.saves)
    let restored = try LibraryArchive.apply(plan, to: target)
    let data = try Data(contentsOf: target.saveURL(game).appendingPathComponent("state.sav"))
    require(restored == 1 && target.games[0].id == game.id && target.games[0].isOffloaded && data == Data("save bytes".utf8), "Library restore pairs progress and controls with the original UUID")
    let again = try LibraryArchive.prepareRestore(archive, existing: [game.id], saves: target.saves)
    let duplicated = try LibraryArchive.apply(again, to: target)
    require(duplicated == 0 && target.games.count == 1, "Library restore never overwrites an existing game")

    let baseFolder = source.gameFilesURL(game)
    try fm.createDirectory(at: baseFolder, withIntermediateDirectories: true)
    try Data("original".utf8).write(to: baseFolder.appendingPathComponent("map.txt"))
    let first = GameMod(id: UUID(), name: "A", enabled: true)
    let second = GameMod(id: UUID(), name: "B", enabled: true)
    game.mods = [first, second]
    for mod in [first, second] {
        let folder = GameMods.modFolder(source, game: game, mod: mod.id)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(mod.name.utf8).write(to: folder.appendingPathComponent("map.txt"))
    }
    let conflicts = try GameMods.conflicts(for: game, library: source)
    let modded = try GameMods.launchFolder(for: game, library: source, clean: false)
    let clean = try GameMods.launchFolder(for: game, library: source, clean: true)
    let moddedMap = try String(contentsOf: modded.appendingPathComponent("map.txt"), encoding: .utf8)
    let originalMap = try String(contentsOf: clean.appendingPathComponent("map.txt"), encoding: .utf8)
    require(conflicts.count == 1 && moddedMap == "B" && originalMap == "original", "Last enabled mod wins in an isolated copy; Safe Launch keeps original assets")
}

do {
    let watchState = GameToolsState()
    let initial = ToolStat(object: "1", path: [ToolPathStep(kind: "property", name: "coins", index: nil)], label: "coins", type: "int", value: "1")
    require(watchState.watch(initial), "A live variable can be watched")
    let changed = watchState.sampleWatches { stat in
        ToolStat(object: stat.object, path: stat.path, label: stat.label, type: stat.type, value: "2")
    }
    require(changed && watchState.watchEvents.first?.before == "1" && watchState.watchEvents.first?.after == "2", "Watching reports previous and current values")
    require(!watchState.sampleWatches { $0 } && watchState.watchEvents.count == 1, "An unchanged sample does not repeat an event")
    require(!watchState.sampleWatches { _ in nil } && watchState.watchedVariables.isEmpty, "An unavailable target stops being watched without triggering a pause")
}
print("Old embedded pack offsets, library transfers, mod isolation and watchpoint history passed")
