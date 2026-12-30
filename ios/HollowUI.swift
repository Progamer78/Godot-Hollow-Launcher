import SwiftUI
import UIKit
import ImageIO
import PhotosUI

enum HollowStyle {
    static let brand = Color(red: 0.08, green: 0.43, blue: 0.38)
    static let accent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.55, green: 0.91, blue: 0.77, alpha: 1)
            : UIColor(red: 0.08, green: 0.43, blue: 0.38, alpha: 1)
    })
    static let ink = Color(red: 0.06, green: 0.12, blue: 0.18)
    static let mint = Color(red: 0.55, green: 0.91, blue: 0.77)
    static let name = "Godot Hollow Launcher"
}

struct HollowWelcome: View {
    let count: Int
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "circle.dashed.inset.filled")
                .font(.system(size: 40, weight: .light)).foregroundColor(HollowStyle.mint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(HollowStyle.name).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                Text(count == 0 ? "A home for your Godot games." : "\(count) \(count == 1 ? "game" : "games"). Ready when you are.")
                    .font(.subheadline).foregroundColor(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .foregroundColor(.white).padding(22).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [HollowStyle.ink, HollowStyle.brand], startPoint: .topLeading, endPoint: .bottomTrailing))
        .cornerRadius(22)
    }
}

struct HollowGameRow: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @State private var cover: UIImage?
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let cover { Image(uiImage: cover).resizable().scaledToFill() }
                else { Image(systemName: game.pack.major == 3 ? "sparkles" : "gamecontroller.fill").font(.title2).foregroundColor(HollowStyle.accent) }
            }
                .frame(width: 50, height: 58).background(HollowStyle.accent.opacity(0.10)).cornerRadius(14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(game.displayName).font(.headline).lineLimit(2)
                    if game.favorite == true { Image(systemName: "star.fill").font(.caption).foregroundColor(.orange).accessibilityLabel("Favorite") }
                }
                if let collection = game.collection, !collection.isEmpty { Text(collection).font(.caption).foregroundColor(.secondary) }
                Text(game.isOffloaded ? "Offloaded · saves kept · Godot \(game.pack.major)" : "Godot \(game.pack.major) · \(ByteCountFormatter.string(fromByteCount: Int64(clamping: game.pack.byteCount), countStyle: .file))")
                    .font(.caption).foregroundColor(.secondary)
            }.padding(.vertical, 6)
        }.accessibilityElement(children: .combine)
         .task(id: (game.coverRevision ?? game.installRevision)) {
             let directory = library.directory(game.id), save = library.saveURL(game)
             let pack = library.packURL(game), packCover = game.pack.cover, revision = game.installRevision
             let image = await Task.detached(priority: .utility) { GameCover.preview(directory: directory, saves: save, pack: pack, cover: packCover, revision: revision) }.value
             if !Task.isCancelled { cover = image }
         }
    }
}

enum GameCover {
    static let cache = NSCache<NSString, UIImage>()
    static func custom(_ directory: URL) -> URL { directory.appendingPathComponent("cover.jpg") }
    static func preview(directory: URL, saves: URL, pack: URL, cover: PackCover?, revision: UUID?) -> UIImage? {
        cache.countLimit = 48
        for url in [custom(directory), saves.appendingPathComponent(".hollow-cover.png")] {
            let key = url.path as NSString
            if let image = cache.object(forKey: key) { return image }
            guard let metadata = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
                  metadata.isSymbolicLink != true, metadata.isRegularFile == true, (metadata.fileSize ?? .max) <= 24 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = thumbnail(source, maxSize: 180) else { continue }
            cache.setObject(image, forKey: key)
            return image
        }
        if let cover, cover.bytes > 0, cover.bytes <= 6 << 20 {
            let key = (pack.path + (revision?.uuidString ?? "")) as NSString
            if let image = cache.object(forKey: key) { return image }
            guard let metadata = try? pack.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  metadata.isRegularFile == true, metadata.isSymbolicLink != true, let size = metadata.fileSize, size >= 0,
                  cover.offset <= UInt64(size), cover.bytes <= UInt64(size) - cover.offset,
                  let input = try? FileHandle(forReadingFrom: pack) else { return nil }
            defer { try? input.close() }
            do {
                try input.seek(toOffset: cover.offset)
                guard let data = try input.read(upToCount: Int(cover.bytes)),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = thumbnail(source, maxSize: 180) else { return nil }
                cache.setObject(image, forKey: key)
                return image
            } catch { return nil }
        }
        return nil
    }
    static func write(_ data: Data, directory: URL) throws {
        guard data.count <= 24 * 1024 * 1024, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = thumbnail(source, maxSize: 768), let jpeg = image.jpegData(compressionQuality: 0.88) else {
            throw PackError.invalid("Choose an image up to 24 MB.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = custom(directory)
        try jpeg.write(to: file, options: .atomic)
        cache.removeObject(forKey: file.path as NSString)
    }
    private static func thumbnail(_ source: CGImageSource, maxSize: Int) -> UIImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: maxSize] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
}

struct CoverPhotoPicker: UIViewControllerRepresentable {
    let completion: (Data?) -> Void
    func makeCoordinator() -> Delegate { Delegate(completion: completion) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}
    final class Delegate: NSObject, PHPickerViewControllerDelegate {
        let completion: (Data?) -> Void
        init(completion: @escaping (Data?) -> Void) { self.completion = completion }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let item = results.first?.itemProvider else { completion(nil); return }
            item.loadFileRepresentation(forTypeIdentifier: "public.image") { [completion] url, _ in
                let data = url.flatMap { file -> Data? in
                    guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                          size <= 24 * 1024 * 1024 else { return nil }
                    return try? Data(contentsOf: file)
                }
                DispatchQueue.main.async { completion(data) }
            }
        }
    }
}

struct HollowEmptyState: View {
    let filtered: Bool
    let action: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: filtered ? "magnifyingglass" : "square.and.arrow.down")
                .font(.system(size: 36, weight: .light)).foregroundColor(HollowStyle.accent).accessibilityHidden(true)
            Text(filtered ? "No matching games" : "Your next adventure starts here").font(.headline)
            Text(filtered ? "Try another search or clear your filters." : "Bring a Godot game from Files. Your games and progress stay on your device.")
                .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button(action: action) { Label(filtered ? "Clear Filters" : "Import Game", systemImage: filtered ? "line.3.horizontal.decrease.circle" : "plus") }
                .buttonStyle(.borderedProminent).tint(HollowStyle.brand)
        }.frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 12)
    }
}

struct HollowHelp: View {
    @Environment(\.presentationMode) private var presentation
    @AppStorage("hollowKeepAwake") private var keepAwake = true
    @AppStorage("hollowPerformanceHUD") private var performanceHUD = false
    @AppStorage("hollowHUDCorner") private var hudCorner = "topLeft"
    @AppStorage("hollowPinnedMonitor") private var pinnedMonitor = false
    @AppStorage("hollowHideHomeIndicator") private var hideHomeIndicator = true
    @AppStorage("hollowLowStorageImport") private var lowStorageImport = false
    @State private var gettingStarted = false
    var body: some View {
        NavigationView {
            List {
                Section { HollowWelcome(count: 0).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                Section(header: Text("Preferences")) {
                    Toggle("Auto-hide Home indicator in games", isOn: $hideHomeIndicator)
                    Text("Also reduces accidental system edge swipes. iOS can reveal the indicator again; the Home gesture remains available. Changes apply when opening a game.").font(.caption).foregroundColor(.secondary)
                    Toggle("Keep screen awake while playing", isOn: $keepAwake)
                    Toggle("Performance HUD", isOn: $performanceHUD)
                    Toggle("Pinned value monitor", isOn: $pinnedMonitor)
                    if pinnedMonitor { Text("Choose up to five variables in Game Tools → Pins → Show in monitor. Pins appear opposite the performance HUD.").font(.caption).foregroundColor(.secondary) }
                    if performanceHUD {
                        Picker("HUD position", selection: $hudCorner) {
                            Text("Top left").tag("topLeft"); Text("Top right").tag("topRight")
                            Text("Bottom left").tag("bottomLeft"); Text("Bottom right").tag("bottomRight")
                        }
                        Text("FPS, average frame interval, game process time and engine allocation memory. Values update once per second; memory may be unavailable in release builds. CPU time excludes GPU work.").font(.caption).foregroundColor(.secondary)
                    }
                    Text("Large imports also keep the screen awake while Hollow is open.").font(.caption).foregroundColor(.secondary)
                }
                Section(header: Text("Getting started")) {
                    Button("Open Welcome Guide") { gettingStarted = true }
                    tip("1. Bring a game", "Use Import Game to choose a complete PCK, ZIP, RAR, Godot APK or an EXE containing game data. Downloads must finish in Files before importing.", icon: "square.and.arrow.down")
                    tip("2. Make it yours", "Open a game to choose controls, orientation and controller bindings. These settings save separately for every game.", icon: "slider.horizontal.3")
                    tip("3. Play", "Tap Play. During a game, the small ⋯ button opens controls, keyboard, mouse and game tools. Drag it out of the way.", icon: "play.fill")
                }
                Section(header: Text("Import help")) {
                    Toggle("Prefer lower disk usage for large ZIPs", isOn: $lowStorageImport)
                    Text("Hollow can stream supported embedded packs without saving the full Windows EXE first. This saves space and can take longer on compressed archives.").font(.caption).foregroundColor(.secondary)
                    tip("Encrypted games", "Choose the original Windows x64 EXE and PCK together, or the complete game ZIP. Hollow checks recognized Godot 3 and 4 runtimes in that ZIP automatically.", icon: "lock.open")
                    tip("Android packages", "Godot APK assets can be imported, but Android plugins cannot run on iOS. Change the APK engine hint only if automatic detection asks you to.", icon: "shippingbox")
                    tip("What can run?", "The bundled engines are Godot 3.6.3 and 4.7.2, with a managed interpreter for compatible Godot 4 C# games. Desktop-only native plugins, unsupported encryption and missing assets can prevent play. Importing successfully does not guarantee gameplay compatibility.", icon: "checkmark.circle")
                }
                Section(header: Text("Progress & troubleshooting")) {
                    tip("Back up your progress", "Open a game → Saves & Backups to configure automatic backups or export a ZIP. Restore and file editing require a protective backup. Offloading keeps progress; deleting the game or removing the app removes its local data. Backups contain saved files, not an exact-frame save state.", icon: "externaldrive.badge.checkmark")
                    tip("Switching games", "One game runs per app session. Close Hollow from the app switcher and reopen it to return to your library.", icon: "arrow.triangle.2.circlepath")
                    tip("A game won't start?", "Try Safe Launch from the game page. If it still fails, export a support report from that page. It includes selected diagnostics; review it before sharing.", icon: "lifepreserver")
                }
                Section(header: Text("About Hollow")) {
                    Text(HollowStyle.name).font(.headline)
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")").foregroundColor(.secondary)
                    Text("Godot 3.6.3 / 4.7.2 · Spine \(Bundle.main.object(forInfoDictionaryKey: "HollowSpineRuntime") as? String ?? "build selection")").font(.caption).foregroundColor(.secondary)
                    Text("An independent launcher for games you supply. Games run locally with bundled Godot engines. No account is needed. Hollow does not upload your library or saves.").font(.subheadline)
                    Text("Imported games run scripts within the app's sandbox. Only import games you trust. Hollow is not affiliated with the Godot Foundation.").font(.caption).foregroundColor(.secondary)
                    NavigationLink("Open-source acknowledgements", destination: HollowNotices())
                }
            }.listStyle(InsetGroupedListStyle()).navigationTitle("Settings & Help")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { presentation.wrappedValue.dismiss() } } }
        }.navigationViewStyle(StackNavigationViewStyle()).accentColor(HollowStyle.accent)
        .sheet(isPresented: $gettingStarted) { HollowGettingStarted() }
    }
    private func tip(_ title: String, _ text: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 5) { Text(title).font(.headline); Text(text).font(.subheadline).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                .padding(.vertical, 5)
        } icon: { Image(systemName: icon).foregroundColor(HollowStyle.accent).accessibilityHidden(true) }
    }
}

struct HollowPerformanceHUD: View {
    let reply: ToolReply?
    private func number(_ value: Double?, decimals: Int = 1) -> String {
        guard let value = value, value.isFinite, value >= 0 else { return "—" }
        return String(format: decimals == 0 ? "%.0f" : "%.1f", value)
    }
    private var thermal: String? {
        switch ProcessInfo.processInfo.thermalState {
        case .serious: return "Device warm"
        case .critical: return "Device hot"
        default: return nil
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(number(reply?.fps, decimals: 0)) FPS · \(number(reply?.frameMs)) ms").font(.system(.caption, design: .monospaced).bold())
            Text("CPU \(number(reply?.processMs)) ms · Physics \(number(reply?.physicsMs)) ms").font(.system(.caption2, design: .monospaced))
            if let memory = reply?.engineMemoryBytes, memory > 0 {
                Text("Engine memory \(number(memory / 1_048_576)) MB").font(.system(.caption2, design: .monospaced))
            }
            if let thermal = thermal { Text(thermal).font(.caption2).foregroundColor(.yellow) }
        }.padding(10).foregroundColor(.white).background(Color.black.opacity(0.75)).cornerRadius(12)
            .accessibilityElement(children: .combine)
    }
}

private struct HollowNotices: View {
    private let notices = [("Godot Engine", "GodotEngineNotices"), ("Spine Runtimes", "SpineRuntimeNotices"), ("LimboAI", "LimboAIRuntimeNotices")]
    var body: some View {
        List {
            ForEach(notices.indices, id: \.self) { index in
                let item = notices[index]
                if let text = Bundle.main.object(forInfoDictionaryKey: item.1) as? String {
                    Section(header: Text(item.0)) { Text(text).font(.caption).textSelection(.enabled) }
                }
            }
        }.navigationTitle("Acknowledgements")
    }
}
