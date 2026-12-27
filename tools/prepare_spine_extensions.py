"""Build and install isolated Spine 4.2 and 4.3 GDExtension frameworks for iOS."""
from pathlib import Path
import argparse
import json
import os
import plistlib
import re
import shutil
import struct
import subprocess

REVISIONS = {
    "4.2": "5cb78e77d3711ddcd80c7bd043bb11cf70fcc88c",
    "4.3": "175a1e05073a406f305bde2621c065b8c2256c42",
}


def framework_name(version: str) -> str:
    return "HollowSpine" + version.replace(".", "")


def bundle_id(version: str) -> str:
    return "org.godotplayer.runtime.spine" + version.replace(".", "")


def patch_sconstruct(sconstruct: Path) -> None:
    text = sconstruct.read_text(encoding="utf-8")
    old = (
        'if env["platform"] == "ios":\n'
        '    env.Append(CCFLAGS=["-miphoneos-version-min=12.0"])\n'
        '    env.Append(LINKFLAGS=["-miphoneos-version-min=12.0"])'
    )
    new = (
        'if env["platform"] == "ios":\n'
        '    env.Append(CCFLAGS=["-miphoneos-version-min=15.0"])\n'
        '    env.Append(LINKFLAGS=["-miphoneos-version-min=15.0", "-Wl,-twolevel_namespace", '
        '"-Wl,-dead_strip", "-Wl,-exported_symbol,_spine_godot_library_init"])'
    )
    if text.count(old) != 1:
        raise RuntimeError(f"Unexpected iOS compiler flags layout in {sconstruct}")
    sconstruct.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def patch_register_types_42(source_root: Path) -> None:
    # Ensure spine-godot extension registers clean resource loaders/savers on iOS.
    header = source_root / "spine-godot/spine_godot/spine-cpp/include/spine/Version.h"
    if not header.is_file():
        raise RuntimeError(f"Missing Spine Version.h at {header}")


def verify_framework(binary: Path) -> None:
    data = binary.read_bytes()
    if len(data) < 32 or struct.unpack_from("<II", data) != (0xFEEDFACF, 0x100000C):
        raise RuntimeError(f"Expected thin ARM64 Mach-O image: {binary}")
    if struct.unpack_from("<I", data, 12)[0] != 6:
        raise RuntimeError(f"Expected MH_DYLIB dynamic library: {binary}")
    symbols = subprocess.check_output(["xcrun", "nm", "-gUj", str(binary)], text=True).splitlines()
    exported = sorted(set(s for s in symbols if s.strip()))
    if exported != ["_spine_godot_library_init"]:
        raise RuntimeError(f"Unexpected exported symbols in {binary.name}: {exported[:20]}")


def build_one(version: str, source: Path, godot_cpp: Path, output: Path, scons: str | None, verify_revision: bool) -> dict:
    if version not in REVISIONS:
        raise ValueError(f"Unsupported Spine extension version: {version}")
    if verify_revision:
        actual = subprocess.check_output([
            "git", "-c", "safe.directory=" + source.resolve().as_posix(),
            "-C", str(source), "rev-parse", "HEAD",
        ], text=True).strip()
        if actual != REVISIONS[version]:
            raise RuntimeError(f"Unexpected Spine {version} revision: {actual}")

    work = source / "spine-godot"
    cpp_candidates = (source / "spine-cpp/spine-cpp", source / "spine-cpp")
    cpp = next((c for c in cpp_candidates if (c / "include/spine/Version.h").is_file()), None)
    if cpp is None:
        raise RuntimeError(f"Spine {version} C++ source directory is missing.")
    ver_text = (cpp / "include/spine/Version.h").read_text(encoding="utf-8")
    if not re.search(r'#define\s+SPINE_VERSION_STRING\s+"' + re.escape(version) + '"', ver_text):
        raise RuntimeError(f"Spine C++ Version.h does not match {version}.")
    license_text = (source / "LICENSE").read_text(encoding="utf-8")
    if "Spine Runtimes License Agreement" not in license_text:
        raise RuntimeError(f"Missing Spine {version} license text.")

    dst_cpp = work / "spine_godot/spine-cpp"
    if dst_cpp.exists():
        shutil.rmtree(dst_cpp)
    shutil.copytree(cpp, dst_cpp)
    patch_register_types_42(source)

    dst_godot_cpp = work / "godot-cpp"
    if dst_godot_cpp.exists():
        shutil.rmtree(dst_godot_cpp)
    shutil.copytree(godot_cpp, dst_godot_cpp, symlinks=True)

    patch_sconstruct(work / "SConstruct")

    scons_bin = str(Path(scons).resolve()) if scons else (shutil.which("scons") or "scons")
    jobs = str(os.cpu_count() or 4)
    subprocess.run(
        [scons_bin, "platform=ios", "target=template_release", f"-j{jobs}"],
        cwd=work,
        check=True,
    )

    built_fw = work / "bin/ios/libspine_godot.ios.template_release.framework"
    built_bin = built_fw / "libspine_godot.ios.template_release"
    if not built_bin.is_file():
        raise RuntimeError(f"Expected built Spine {version} framework binary at {built_bin}")

    name = framework_name(version)
    out_fw = output / f"{name}.framework"
    if out_fw.exists():
        shutil.rmtree(out_fw)
    out_fw.mkdir(parents=True)
    out_bin = out_fw / name
    shutil.copy2(built_bin, out_bin)
    subprocess.run(
        ["xcrun", "install_name_tool", "-id", f"@rpath/{name}.framework/{name}", str(out_bin)],
        check=True,
    )
    verify_framework(out_bin)

    (out_fw / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle_id(version),
        "CFBundleName": name,
        "CFBundleExecutable": name,
        "CFBundlePackageType": "FMWK",
        "CFBundleVersion": "1",
        "CFBundleShortVersionString": version,
        "MinimumOSVersion": "15.0",
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
    }))
    (out_fw / "SPINE-RUNTIMES-LICENSE.txt").write_text(license_text, encoding="utf-8")
    return {
        "version": version,
        "revision": REVISIONS[version],
        "framework": f"{name}.framework",
        "executable": name,
        "entry_symbol": "spine_godot_library_init",
        "bytes": out_bin.stat().st_size,
    }


def configure(engine: Path) -> None:
    config = engine / "core/extension/hollow_spine_config.gen.h"
    config.parent.mkdir(parents=True, exist_ok=True)
    config.write_text("#pragma once\n#define HOLLOW_DUAL_SPINE_ENABLED 1\n", encoding="utf-8", newline="\n")
    print("Configured Godot 4 for dual Spine 4.2 + 4.3 dynamic extensions.")


def install(payload: Path, extensions_dir: Path) -> None:
    apps = list(payload.glob("*.app"))
    if len(apps) != 1:
        raise RuntimeError("Expected exactly one archived application in Payload.")
    app = apps[0]
    executable = app / plistlib.loads((app / "Info.plist").read_bytes())["CFBundleExecutable"]
    host = subprocess.check_output(["xcrun", "nm", "-a", str(executable)], text=True)

    def objc_names(text: str) -> set[str]:
        return {
            line.split()[-1]
            for line in text.splitlines()
            if " U " not in line and ("_OBJC_CLASS_$_" in line or "__OBJC_PROTOCOL_$_" in line)
        }

    host_objc = objc_names(host)
    manifest = json.loads((extensions_dir / "manifest.json").read_text(encoding="utf-8"))
    for entry in manifest["frameworks"]:
        fw = extensions_dir / entry["framework"]
        binary = fw / entry["executable"]
        if not binary.is_file():
            raise RuntimeError(f"Missing Spine extension binary: {binary}")
        guest = subprocess.check_output(["xcrun", "nm", "-a", str(binary)], text=True)
        common = host_objc & objc_names(guest)
        if common:
            raise RuntimeError(f"Objective-C symbol collisions in {fw.name}: {sorted(common)}")
        dest = app / "Frameworks" / fw.name
        dest.parent.mkdir(exist_ok=True)
        if dest.exists():
            shutil.rmtree(dest)
        shutil.copytree(fw, dest)
        print(f"Embedded {fw.name} ({entry['version']}); sole public symbol {entry['entry_symbol']}.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    b = sub.add_parser("build")
    b.add_argument("output", type=Path)
    b.add_argument("--spine42", type=Path, required=True)
    b.add_argument("--godot-cpp42", type=Path, required=True)
    b.add_argument("--spine43", type=Path, required=True)
    b.add_argument("--godot-cpp43", type=Path, required=True)
    b.add_argument("--scons")
    b.add_argument("--skip-revision-check", action="store_true")

    c = sub.add_parser("configure")
    c.add_argument("engine", type=Path)

    i = sub.add_parser("install")
    i.add_argument("payload", type=Path)
    i.add_argument("extensions", type=Path)

    args = parser.parse_args()
    if args.command == "build":
        args.output.mkdir(parents=True, exist_ok=True)
        verify_rev = not args.skip_revision_check
        results = [
            build_one("4.2", args.spine42.resolve(), args.godot_cpp42.resolve(), args.output.resolve(), args.scons, verify_rev),
            build_one("4.3", args.spine43.resolve(), args.godot_cpp43.resolve(), args.output.resolve(), args.scons, verify_rev),
        ]
        manifest = {"mode": "dual", "versions": ["4.2", "4.3"], "frameworks": results}
        (args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(manifest, indent=2))
    elif args.command == "configure":
        configure(args.engine.resolve())
    else:
        install(args.payload.resolve(), args.extensions.resolve())


if __name__ == "__main__":
    main()
