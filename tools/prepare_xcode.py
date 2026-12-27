"""Install the custom ARM64 adapter into an ordinary Godot iOS export."""
import argparse
from pathlib import Path
import plistlib
import shutil

ROOT = Path(__file__).resolve().parents[1]


def prepare(export, library, spine_license=None, compatibility_license=None, spine_version=None, spine_licenses=None):
    notices = [
        ("GodotEngineNotices", (ROOT / "licenses/GODOT-LICENSE.txt").read_text(encoding="utf-8") + "\n" +
         (ROOT / "licenses/GODOT-COPYRIGHT.txt").read_text(encoding="utf-8")),
    ]
    if spine_license is not None:
        license_text = spine_license.read_text(encoding="utf-8")
        if "Spine Runtimes License Agreement" not in license_text:
            raise RuntimeError("Missing or invalid Spine runtime license notice.")
        notices.append(("SpineRuntimeNotices", license_text))
    if spine_licenses:
        for key, path in spine_licenses:
            license_text = path.read_text(encoding="utf-8")
            if "Spine Runtimes License Agreement" not in license_text:
                raise RuntimeError(f"Missing or invalid Spine runtime license notice: {path}")
            notices.append((key, license_text))
    if compatibility_license is not None:
        notices.append(("LimboAIRuntimeNotices", compatibility_license.read_text(encoding="utf-8")))
    # The known-working exporter creates this name from player.xcodeproj.
    target = export / "player.xcframework/ios-arm64/libgodot.a"
    if not target.is_file():
        raise RuntimeError(f"Expected official exported runtime at {target}")
    if not library.is_file():
        raise RuntimeError(f"Custom ARM64 runtime missing: {library}")
    shutil.copy2(library, target)
    info = export / "player/player-Info.plist"
    data = plistlib.loads(info.read_bytes())
    data["CFBundleDisplayName"] = "Godot Hollow Launcher"
    data["CFBundleName"] = "Godot Hollow Launcher"
    data["HollowSpineRuntime"] = "4.2, 4.3" if spine_version == "dual" else (spine_version or ("Bundled" if spine_license else "none"))
    data["MinimumOSVersion"] = "15.0"
    for permission in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSPhotoLibraryUsageDescription"]:
        data.pop(permission, None)
    data["UISupportedInterfaceOrientations"] = ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"]
    data["UISupportedInterfaceOrientations~ipad"] = data["UISupportedInterfaceOrientations"]
    # No arbitrary exporter arguments may override the private selected pack.
    data.pop("godot_cmdline", None)
    data["CFBundleDocumentTypes"] = [{
        "CFBundleTypeName": "Godot Pack", "LSHandlerRank": "Alternate",
        "LSItemContentTypes": ["org.godotengine.pck", "public.zip-archive", "org.godotplayer.apk", "org.godotplayer.embedded-pack"],
    }]
    data["UTImportedTypeDeclarations"] = [{
        "UTTypeIdentifier": "org.godotengine.pck", "UTTypeDescription": "Godot Resource Pack",
        "UTTypeConformsTo": ["public.data"], "UTTypeTagSpecification": {"public.filename-extension": ["pck"]},
    }, {
        "UTTypeIdentifier": "org.godotplayer.apk", "UTTypeDescription": "Godot Android Package Data",
        "UTTypeConformsTo": ["public.data"], "UTTypeTagSpecification": {"public.filename-extension": ["apk"]},
    }, {
        "UTTypeIdentifier": "org.godotplayer.embedded-pack", "UTTypeDescription": "Embedded Godot Pack Data",
        "UTTypeConformsTo": ["public.data"], "UTTypeTagSpecification": {"public.filename-extension": ["exe"]},
    }]
    info.write_bytes(plistlib.dumps(data))
    # The scaffold exists only to obtain the upstream Xcode project. No launcher
    # project may accidentally become the game's main project at runtime.
    pack = export / "player.pck"
    if pack.is_file():
        pack.write_bytes(b"")
    # Already in the Resources build phase: add attribution without inventing
    # extra Xcode groups or changing engine/framework linker settings.
    strings = export / "player/en.lproj/InfoPlist.strings"
    with strings.open("a", encoding="utf-8") as out:
        out.write('\n"CFBundleDisplayName" = "Godot Hollow Launcher";\n')
        for key, text in notices:
            escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
            out.write('\n"' + key + '" = "' + escaped + '";\n')
    print(f"Prepared {export / 'player.xcodeproj'} with {library.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("export", type=Path)
    parser.add_argument("library", type=Path)
    parser.add_argument("--spine-license", type=Path)
    parser.add_argument("--spine-license-42", type=Path)
    parser.add_argument("--spine-license-43", type=Path)
    parser.add_argument("--compatibility-license", type=Path)
    parser.add_argument("--spine-version", choices=["dual", "4.1", "4.2", "4.3", "none"])
    args = parser.parse_args()
    extras = []
    if args.spine_license_42: extras.append(("SpineRuntime42Notices", args.spine_license_42))
    if args.spine_license_43: extras.append(("SpineRuntime43Notices", args.spine_license_43))
    prepare(args.export.resolve(), args.library.resolve(), args.spine_license, args.compatibility_license, args.spine_version, extras or None)
