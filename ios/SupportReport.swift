import Foundation
import UIKit
import SwiftUI

private struct NativeCompatibilityNote {
    let title: String
    let markers: [String]
    let detail: String

    // Add a note together with its reviewed runtime adapter. Unknown native
    // classes remain visible as diagnostics and are never registered as stubs.
    static let supportedNotes = [
        Self(title: "OpenXR", markers: ["openxr"], detail: "Hollow answers capability checks with unavailable on iOS."),
        Self(title: "Steam", markers: ["godotsteam", "steamworks", "steam"], detail: "Some Godot 4 exports can use the offline adapter. Online services remain unavailable."),
        Self(title: "GoZen / FFmpeg", markers: ["gozen", "audiostreamffmpeg"], detail: "The compatibility classes are present in Godot 4. Playback and decoding remain unavailable."),
        Self(title: "LimboAI", markers: ["limboai", "btplayer"], detail: "Godot 4 bundles LimboAI. The original desktop library is not loaded."),
        Self(title: "Sentry", markers: ["sentry"], detail: "Crash reporting is disabled on iOS; the desktop library is not loaded."),
        Self(title: "FMOD", markers: ["fmod"], detail: Bundle.main.object(forInfoDictionaryKey: "HollowFmodRuntime") != nil ? "Godot 4 includes statically linked FMOD iOS audio. The desktop library is not loaded." : "FMOD audio is not included in this build. The desktop library is not loaded.")
    ]

    static func find(references: [String]) -> [Self] {
        let lowered = references.map { $0.lowercased() }
        return supportedNotes.filter { note in
            note.markers.contains { marker in lowered.contains { $0.contains(marker) } }
        }
    }
}

struct ExtensionDiagnosticRow: View {
    let log: URL
    let nativeDescriptors: [String]
    let engine: UInt32
    @State private var clues: [String] = []
    var body: some View {
        Group {
            let notes = engine == 4 ? NativeCompatibilityNote.find(references: clues + nativeDescriptors) : []
            if !clues.isEmpty || !notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(clues.isEmpty ? "Native compatibility" : "Missing script or extension clues", systemImage: "puzzlepiece.extension")
                    if !clues.isEmpty {
                        Text(clues.prefix(6).joined(separator: ", ")).textSelection(.enabled)
                        Text("A missing type can also come from a script that failed to load.")
                    }
                    ForEach(notes, id: \.title) { note in
                        Text("\(note.title): \(note.detail)")
                    }
                }.font(.caption).foregroundColor(.secondary)
            }
        }.task(id: log) {
            let file = log
            let result = await Task.detached(priority: .utility) { SupportReport.extensionClues((try? SupportReport.logTail(file)) ?? "") }.value
            if !Task.isCancelled { clues = result }
        }
    }
}

enum SupportReport {
    static func logTail(_ log: URL) throws -> String {
        let properties = try log.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard properties.isSymbolicLink != true, properties.isRegularFile == true else { return "" }
        let input = try FileHandle(forReadingFrom: log)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        try input.seek(toOffset: length > 65536 ? length - 65536 : 0)
        return String(decoding: try input.read(upToCount: 65536) ?? Data(), as: UTF8.self)
    }
    static func extensionClues(_ text: String) -> [String] {
        let patterns = [
            #"Could not find type ["']([^"']{1,120})["']"#,
            #"Cannot get class ["']([^"']{1,120})["']"#,
            #"(res://[^\s"']{1,200}\.gdextension)"#
        ]
        var result: [String] = []
        var seen = Set<String>()
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[range])
                if seen.insert(name).inserted { result.append(name) }
                if result.count == 20 { return result }
            }
        }
        return result
    }
    static func export(game: Game, library: GameLibrary) throws -> URL {
        var diagnostics: [String] = []
        let log = library.saveURL(game).appendingPathComponent("player.log")
        let text = (try? logTail(log)) ?? ""
        if !text.isEmpty {
            diagnostics = text.components(separatedBy: .newlines).filter { line in
                ["ERROR", "WARNING", "SCRIPT ERROR", "Godot Player:", "Godot Engine", "OpenGL", "Metal"].contains { line.contains($0) }
            }.suffix(200).map {
                $0.replacingOccurrences(of: library.saves.path, with: "<saves>")
                    .replacingOccurrences(of: library.root.path, with: "<library>")
                    .replacingOccurrences(of: NSHomeDirectory(), with: "<app>")
            }
        }
        let startup = ["startup.log", "startup.previous.log"].compactMap { name -> [String: String]? in
            let url = library.saveURL(game).appendingPathComponent(name)
            guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            // Stage records contain no game files or save contents.
            guard let data = try? file.read(upToCount: 16384) else { return nil }
            let stages = String(decoding: data, as: UTF8.self).replacingOccurrences(of: library.saves.path, with: "<saves>").replacingOccurrences(of: library.root.path, with: "<library>").replacingOccurrences(of: NSHomeDirectory(), with: "<app>")
            return ["file": name, "stages": stages]
        }
        let report: [String: Any] = [
            "schema": 1, "created": ISO8601DateFormatter().string(from: Date()),
            "app": "Godot Hollow Launcher", "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development",
            "spineRuntime": Bundle.main.object(forInfoDictionaryKey: "HollowSpineRuntime") as? String ?? "unknown",
            "system": UIDevice.current.systemVersion, "deviceFamily": UIDevice.current.model,
            "engineMetadata": game.pack.version, "packFormat": game.pack.format,
            "compiledScripts": game.pack.scriptVersions ?? [], "nativeDescriptors": game.pack.nativeFiles ?? [],
            "runtimeOverride": game.runtime, "renderer": game.renderer, "orientation": game.displayOrientation,
            "importNote": game.importNote ?? "Original standalone PCK",
            "compatibility": RuntimeSelection.problem(for: game) ?? "Candidate; runtime execution required",
            "lastLaunchStatus": library.previousLaunch(game)?.status ?? "none", "diagnostics": diagnostics, "startup": startup,
            "extensionOrScriptClues": extensionClues(text),
            "knownNativeCompatibility": game.pack.major == 4 ? NativeCompatibilityNote.find(references: extensionClues(text) + (game.pack.nativeFiles ?? [])).map { ["component": $0.title, "behavior": $0.detail] } : [],
            "privacy": "No PCK, executable, save contents, library notes, or full log included. Review diagnostics before sharing."
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hollow-support-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
        return url
    }
}
