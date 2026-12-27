"""Build and link FMOD 2.03.16 static iOS libraries via utopia-rise/fmod-gdextension."""
from pathlib import Path
import argparse
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

FMOD_VERSION = "20316"
FMOD_DISPLAY = "2.03.16"
FMOD_EXT_REVISION = "9c58e89bb83ca4ca215d5e86222f4293471313b5"


def installed_version(sdk_dir: Path) -> str:
    header = (sdk_dir / "core/inc/fmod_common.h").read_text(errors="ignore")
    match = re.search(r"#define FMOD_VERSION\s+0x([0-9a-fA-F]{8})", header)
    if not match:
        raise RuntimeError(f"Could not find FMOD_VERSION in {sdk_dir / 'core/inc/fmod_common.h'}")
    return f"{int(match.group(1), 16):x}".zfill(5)


def extract_dmg(dmg: Path, destination: Path) -> None:
    if not dmg.is_file():
        raise RuntimeError(f"FMOD iOS installer missing: {dmg}")
    with tempfile.TemporaryDirectory() as tmp:
        mount = Path(tmp) / "mount"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", str(mount), str(dmg)], check=True)
        try:
            api = mount / "FMOD Programmers API/api"
            if not api.is_dir():
                raise RuntimeError("Expected 'FMOD Programmers API/api' inside the FMOD iOS installer.")
            if destination.exists():
                shutil.rmtree(destination)
            shutil.copytree(api, destination, symlinks=True)
        finally:
            subprocess.run(["hdiutil", "detach", str(mount)], check=True)


def stage(engine: Path, ext_source: Path, output: Path, dmg: Path | None, scons: str | None) -> dict:
    output.mkdir(parents=True, exist_ok=True)
    ios_sdk = ext_source / "libs/ios"
    if dmg is not None:
        (ext_source / "libs").mkdir(parents=True, exist_ok=True)
        extract_dmg(dmg, ios_sdk)
    if not ios_sdk.is_dir():
        raise RuntimeError("FMOD iOS SDK is not installed at libs/ios.")
    found = installed_version(ios_sdk)
    if not found.startswith("203"):
        raise RuntimeError(f"Expected FMOD 2.03.x, found version code {found}.")
    core_lib = ios_sdk / "core/lib/libfmod_iphoneos.a"
    studio_lib = ios_sdk / "studio/lib/libfmodstudio_iphoneos.a"
    if not core_lib.is_file() or not studio_lib.is_file():
        raise RuntimeError("Missing libfmod_iphoneos.a or libfmodstudio_iphoneos.a in the FMOD iOS SDK.")

    scons_bin = str(Path(scons).resolve()) if scons else (shutil.which("scons") or "scons")
    jobs = str(os.cpu_count() or 4)
    subprocess.run(
        [scons_bin, "platform=ios", "target=template_release", "arch=arm64", "fmod_lib_dir=libs/", f"-j{jobs}"],
        cwd=ext_source,
        check=True,
    )
    ext_lib = ext_source / "demo/addons/fmod/libs/ios/libGodotFmod.ios.template_release.a"
    if not ext_lib.is_file():
        raise RuntimeError(f"Expected built static library at {ext_lib}")

    staged_libs = output / "libs"
    if staged_libs.exists():
        shutil.rmtree(staged_libs)
    staged_libs.mkdir(parents=True)
    for src in (ext_lib, core_lib, studio_lib):
        shutil.copy2(src, staged_libs / src.name)

    config_header = engine / "core/extension/hollow_fmod_config.gen.h"
    config_header.parent.mkdir(parents=True, exist_ok=True)
    config_header.write_text("#pragma once\n#define HOLLOW_FMOD_ENABLED 1\n", encoding="utf-8", newline="\n")

    display = f"{found[0]}.{found[1:3]}.{found[3:5]}"
    result = {
        "version_code": found,
        "display_version": display,
        "extension_revision": FMOD_EXT_REVISION,
        "libraries": [
            str(staged_libs / ext_lib.name),
            str(staged_libs / core_lib.name),
            str(staged_libs / studio_lib.name),
        ],
    }
    (output / "stage.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(f"Staged FMOD {display} static iOS libraries.")
    return result


def prepare(export: Path, stage_path: Path | None) -> None:
    dotnet_cfg = export / "dotnet-link.xcconfig"
    if not dotnet_cfg.is_file():
        raise RuntimeError(f"Expected {dotnet_cfg} before configuring linker flags.")
    combined = export / "hollow-link.xcconfig"
    if stage_path is None or not stage_path.is_file():
        combined.write_text(dotnet_cfg.read_text(encoding="utf-8"), encoding="utf-8")
        print("FMOD not staged; using standard dotnet-link.xcconfig flags.")
        return

    stage_data = json.loads(stage_path.read_text(encoding="utf-8"))
    dest = export / "HollowFmod"
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    names = []
    for lib in stage_data["libraries"]:
        src = Path(lib)
        if not src.is_file():
            raise RuntimeError(f"Missing staged FMOD library: {src}")
        shutil.copy2(src, dest / src.name)
        names.append(src.name)

    stub_src = dest / "hollow_fmod_plugins.c"
    stub_obj = dest / "hollow_fmod_plugins.o"
    stub_src.write_text(
        "#include <stddef.h>\n"
        "#include <stdint.h>\n"
        "uint32_t *load_all_fmod_plugins(const void *ios_interface, uint32_t *r_count) {\n"
        "    (void)ios_interface;\n"
        "    if (r_count) { *r_count = 0; }\n"
        "    return NULL;\n"
        "}\n",
        encoding="utf-8",
        newline="\n",
    )
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    subprocess.run(
        ["xcrun", "--sdk", "iphoneos", "clang", "-c", "-arch", "arm64", "-isysroot", sdk,
         "-miphoneos-version-min=15.0", "-O2", str(stub_src), "-o", str(stub_obj)],
        check=True,
    )

    base = dotnet_cfg.read_text(encoding="utf-8").splitlines()
    out_lines = []
    patched = False
    fmod_flags = (
        ' -Wl,-u,_fmod_library_init'
        ' "$(SRCROOT)/HollowFmod/libGodotFmod.ios.template_release.a"'
        ' "$(SRCROOT)/HollowFmod/hollow_fmod_plugins.o"'
        ' "$(SRCROOT)/HollowFmod/libfmodstudio_iphoneos.a"'
        ' "$(SRCROOT)/HollowFmod/libfmod_iphoneos.a"'
        ' -framework AudioToolbox -framework AVFoundation -framework CoreAudio'
    )
    for line in base:
        if line.startswith("OTHER_LDFLAGS ="):
            out_lines.append(line + fmod_flags)
            patched = True
        else:
            out_lines.append(line)
    if not patched:
        raise RuntimeError("Could not find OTHER_LDFLAGS in dotnet-link.xcconfig.")
    combined.write_text("\n".join(out_lines) + "\n", encoding="utf-8")

    info = export / "player/player-Info.plist"
    metadata = plistlib.loads(info.read_bytes())
    metadata["HollowFmodRuntime"] = stage_data["display_version"]
    info.write_bytes(plistlib.dumps(metadata))
    print(f"Configured Xcode linker with FMOD {stage_data['display_version']} static libraries.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    s = sub.add_parser("stage")
    s.add_argument("engine", type=Path)
    s.add_argument("ext_source", type=Path)
    s.add_argument("output", type=Path)
    s.add_argument("--dmg", type=Path)
    s.add_argument("--scons")
    p = sub.add_parser("prepare")
    p.add_argument("export", type=Path)
    p.add_argument("stage", type=Path, nargs="?")
    args = parser.parse_args()
    if args.command == "stage":
        stage(args.engine.resolve(), args.ext_source.resolve(), args.output.resolve(), args.dmg.resolve() if args.dmg else None, args.scons)
    else:
        prepare(args.export.resolve(), args.stage.resolve() if args.stage else None)


if __name__ == "__main__":
    main()
