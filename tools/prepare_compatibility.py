"""Stage pinned built-in LimboAI and read legacy Godot 4 tokenizer buffers."""
from pathlib import Path
import argparse
import json
import shutil
import subprocess

LIMBO_REVISION = "e45e60e976dafab7f2c15cc341ae366e4cf3352b"  # v1.8.1 / Godot 4.7.2


def replace(path, old, new):
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise RuntimeError(f"Compatibility patch anchor mismatch in {path.name}: {old[:60]}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def tokenizer(engine):
    folder = engine / "modules/gdscript"
    header = folder / "gdscript_tokenizer_buffer.h"
    source = folder / "gdscript_tokenizer_buffer.cpp"
    replace(header, "bool multiline_mode = false;", "bool legacy_v100 = false;\n\tbool multiline_mode = false;")
    replace(source, "token.type = (Token::Type)(token_type & TOKEN_MASK);",
            "token.type = (Token::Type)(token_type & TOKEN_MASK);\n"
            "\t// v101 inserted the ellipsis token before COLON. Translate token IDs,\n"
            "\t// preserving their identifier/constant index bits. Never rewrite the PCK.\n"
            "\tif (legacy_v100 && token.type >= Token::PERIOD_PERIOD_PERIOD) token.type = (Token::Type)(token.type + 1);")
    replace(source, 'ERR_FAIL_COND_V_MSG(version != TOKENIZER_VERSION, ERR_INVALID_DATA, "Binary GDScript is not compatible with this engine version.");',
            'ERR_FAIL_COND_V_MSG(version != 100 && version != TOKENIZER_VERSION, ERR_INVALID_DATA, "Unsupported binary GDScript tokenizer version (supported: 100, 101).");\n\tlegacy_v100 = version == 100;')
    replace(source, "int decompressed_size = decode_uint32(&buf[8]);", "int decompressed_size = decode_uint32(&buf[8]);\n\tERR_FAIL_COND_V(decompressed_size < 0 || decompressed_size > 256 * 1024 * 1024, ERR_INVALID_DATA);")
    replace(source, "int total_len = contents.size();", "int total_len = contents.size();\n\tconst int header_size = legacy_v100 ? 20 : 16;\n\tERR_FAIL_COND_V(total_len < header_size, ERR_INVALID_DATA);")
    replace(source, "uint32_t token_count = decode_uint32(&buf[12]);\n\n\tconst uint8_t *b = &buf[16];\n\ttotal_len -= 16;",
            "uint32_t token_count = decode_uint32(&buf[legacy_v100 ? 16 : 12]);\n\n"
            "\tconst uint8_t *b = &buf[header_size];\n\ttotal_len -= header_size;\n"
            "\tERR_FAIL_COND_V(identifier_count > uint32_t(total_len / 4) || constant_count > uint32_t(total_len / 4) || token_line_count > uint32_t(total_len / 16) || token_count > uint32_t(total_len / 5), ERR_INVALID_DATA);")
    replace(source, "uint32_t len = decode_uint32(b);\n\t\ttotal_len -= 4;", "ERR_FAIL_COND_V(total_len < 4, ERR_INVALID_DATA);\n\t\tuint32_t len = decode_uint32(b);\n\t\ttotal_len -= 4;")
    replace(source, "ERR_FAIL_COND_V((len * 4u) > (uint32_t)total_len, ERR_INVALID_DATA);", "ERR_FAIL_COND_V(len > uint32_t(total_len / 4), ERR_INVALID_DATA);")
    replace(source, "int token_len = 5;\n\t\tif ((*b)", "ERR_FAIL_COND_V(total_len < 5, ERR_INVALID_DATA);\n\t\tint token_len = 5;\n\t\tif ((*b)")
    print("Godot 4 legacy script reader: v100/v101 headers and token-ID translation enabled.")


def builtin_extension(engine):
    manager = engine / "core/extension/gdextension_manager.cpp"
    config = engine / "core/extension/hollow_fmod_config.gen.h"
    if not config.exists():
        config.write_text("#pragma once\n// Generated default; overwritten when FMOD is staged.\n", encoding="utf-8", newline="\n")
    spine_config = engine / "core/extension/hollow_spine_config.gen.h"
    if not spine_config.exists():
        spine_config.write_text("#pragma once\n// Generated default; overwritten when dual Spine extensions are enabled.\n", encoding="utf-8", newline="\n")
    replace(manager, '#include "core/config/engine.h"',
            '#include "core/config/engine.h"\n'
            '#include "core/config/project_settings.h"\n'
            '#include "core/extension/hollow_fmod_config.gen.h"\n'
            '#include "core/extension/hollow_spine_config.gen.h"\n'
            '#include "core/io/dir_access.h"\n'
            '#include "core/io/file_access.h"\n'
            '#include "core/os/os.h"\n'
            '#include "modules/modules_enabled.gen.h"\n'
            '#include <cstdlib>\n'
            '#include <cstring>\n'
            '#if defined(__APPLE__)\n'
            '#include <dlfcn.h>\n'
            '#ifdef HOLLOW_DUAL_SPINE_ENABLED\n'
            '#include <CoreFoundation/CoreFoundation.h>\n'
            '#include <limits.h>\n'
            '#endif\n'
            '#endif\n'
            '#ifdef HOLLOW_FMOD_ENABLED\n'
            'extern "C" GDExtensionBool fmod_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization);\n'
            '#endif\n'
            '#ifdef HOLLOW_DUAL_SPINE_ENABLED\n'
            'static String hollow_spine_version_from_bytes(const uint8_t *p_data, int p_len, bool p_json) {\n'
            '\tif (!p_data || p_len < 6) {\n'
            '\t\treturn String();\n'
            '\t}\n'
            '\tif (!p_json) {\n'
            '\t\tif (p_len >= 15 && p_data[8] >= 5 && p_data[8] <= 16) {\n'
            '\t\t\tif (std::memcmp(p_data + 9, "4.2.", 4) == 0 && p_data[13] >= \'0\' && p_data[13] <= \'9\') return "4.2";\n'
            '\t\t\tif (std::memcmp(p_data + 9, "4.3.", 4) == 0 && p_data[13] >= \'0\' && p_data[13] <= \'9\') return "4.3";\n'
            '\t\t}\n'
            '\t\tconst int limit = p_len > 64 ? 64 : p_len;\n'
            '\t\tfor (int i = 0; i <= limit - 5; i++) {\n'
            '\t\t\tif (std::memcmp(p_data + i, "4.2.", 4) == 0 && p_data[i + 4] >= \'0\' && p_data[i + 4] <= \'9\') return "4.2";\n'
            '\t\t\tif (std::memcmp(p_data + i, "4.3.", 4) == 0 && p_data[i + 4] >= \'0\' && p_data[i + 4] <= \'9\') return "4.3";\n'
            '\t\t}\n'
            '\t\treturn String();\n'
            '\t}\n'
            '\tfor (int i = 0; i <= p_len - 12; i++) {\n'
            '\t\tif (std::memcmp(p_data + i, "\\"spine\\"", 7) == 0) {\n'
            '\t\t\tint k = i + 7;\n'
            '\t\t\twhile (k < p_len && (p_data[k] == \' \' || p_data[k] == \'\\t\' || p_data[k] == \'\\r\' || p_data[k] == \'\\n\')) k++;\n'
            '\t\t\tif (k < p_len && p_data[k] == \':\') {\n'
            '\t\t\t\tk++;\n'
            '\t\t\t\twhile (k < p_len && (p_data[k] == \' \' || p_data[k] == \'\\t\' || p_data[k] == \'\\r\' || p_data[k] == \'\\n\')) k++;\n'
            '\t\t\t\tif (k + 5 < p_len && p_data[k] == \'"\') {\n'
            '\t\t\t\t\tk++;\n'
            '\t\t\t\t\tif (std::memcmp(p_data + k, "4.2.", 4) == 0 && p_data[k + 4] >= \'0\' && p_data[k + 4] <= \'9\') return "4.2";\n'
            '\t\t\t\t\tif (std::memcmp(p_data + k, "4.3.", 4) == 0 && p_data[k + 4] >= \'0\' && p_data[k + 4] <= \'9\') return "4.3";\n'
            '\t\t\t\t}\n'
            '\t\t\t}\n'
            '\t\t}\n'
            '\t}\n'
            '\treturn String();\n'
            '}\n'
            'static String hollow_detect_spine_version() {\n'
            '\tconst char *override_ver = std::getenv("HOLLOW_SPINE_VERSION");\n'
            '\tif (override_ver && override_ver[0] != \'\\0\') {\n'
            '\t\tString v = String::utf8(override_ver).strip_edges().to_lower();\n'
            '\t\tif (v == "none" || v == "off") return String();\n'
            '\t\tif (v == "4.2" || v == "4.3") return v;\n'
            '\t}\n'
            '\tVector<String> stack;\n'
            '\tstack.push_back("res://");\n'
            '\tint dirs_seen = 0;\n'
            '\tint files_seen = 0;\n'
            '\twhile (!stack.is_empty() && dirs_seen < 20000 && files_seen < 100000) {\n'
            '\t\tString dir = stack[stack.size() - 1];\n'
            '\t\tstack.remove_at(stack.size() - 1);\n'
            '\t\tdirs_seen++;\n'
            '\t\tRef<DirAccess> da = DirAccess::open(dir);\n'
            '\t\tif (da.is_null()) continue;\n'
            '\t\tda->set_include_hidden(true);\n'
            '\t\tda->list_dir_begin();\n'
            '\t\twhile (true) {\n'
            '\t\t\tString item = da->get_next();\n'
            '\t\t\tif (item.is_empty()) break;\n'
            '\t\t\tif (item == "." || item == "..") continue;\n'
            '\t\t\tString full = dir == "res://" ? ("res://" + item) : dir.path_join(item);\n'
            '\t\t\tif (da->current_is_dir()) {\n'
            '\t\t\t\tstack.push_back(full);\n'
            '\t\t\t} else {\n'
            '\t\t\t\tfiles_seen++;\n'
            '\t\t\t\tString lower = item.to_lower();\n'
            '\t\t\t\tbool is_skel = lower.ends_with(".spskel");\n'
            '\t\t\t\tbool is_json = lower.ends_with(".spjson");\n'
            '\t\t\t\tif (!is_skel && !is_json) continue;\n'
            '\t\t\t\tRef<FileAccess> f = FileAccess::open(full, FileAccess::READ);\n'
            '\t\t\t\tif (f.is_null()) continue;\n'
            '\t\t\t\tPackedByteArray buf = f->get_buffer(is_json ? 1024 : 96);\n'
            '\t\t\t\tString detected = hollow_spine_version_from_bytes(buf.ptr(), buf.size(), is_json);\n'
            '\t\t\t\tif (!detected.is_empty()) {\n'
            '\t\t\t\t\tda->list_dir_end();\n'
            '\t\t\t\t\treturn detected;\n'
            '\t\t\t\t}\n'
            '\t\t\t}\n'
            '\t\t}\n'
            '\t\tda->list_dir_end();\n'
            '\t}\n'
            '\treturn String();\n'
            '}\n'
            '#endif')
    replace(manager, '\t\tif (!s.is_empty()) {\n\t\t\tLoadStatus err = load_extension(s);',
            '\t\tif (!s.is_empty()) {\n'
            '#ifdef MODULE_LIMBOAI_ENABLED\n'
            '\t\t\tif (s.ends_with("/limboai.gdextension")) {\n'
            '\t\t\t\tprint_line("Godot Player: LimboAI supplied by the built-in module; imported library is not loaded.");\n'
            '\t\t\t\tcontinue;\n\t\t\t}\n'
            '#endif\n'
            '#ifdef HOLLOW_DUAL_SPINE_ENABLED\n'
            '\t\t\tif (s == "res://spine_godot_extension.gdextension" || s.ends_with("/spine_godot_extension.gdextension")) {\n'
            '\t\t\t\tprint_line("Godot Player: Spine supplied by bundled dynamic frameworks; imported library is not loaded.");\n'
            '\t\t\t\tcontinue;\n\t\t\t}\n'
            '#endif\n'
            '\t\t\tif (s == "res://gozen.gdextension" || s.ends_with("/gozen.gdextension")) {\n'
            '\t\t\t\tprint_line("Godot Player: GoZen native video extension is unavailable; imported library is not loaded.");\n'
            '\t\t\t\tcontinue;\n\t\t\t}\n'
            '\t\t\tif (s == "res://addons/sentry/sentry.gdextension" || s.ends_with("/sentry.gdextension")) {\n'
            '\t\t\t\tProjectSettings::get_singleton()->set_setting("sentry/config/dsn", String());\n'
            '\t\t\t\tprint_line("Godot Player: Sentry crash reporting extension is unavailable; imported library is not loaded.");\n'
            '\t\t\t\tcontinue;\n\t\t\t}\n'
            '\t\t\tif (s == "res://addons/fmod/fmod.gdextension" || s.ends_with("/fmod.gdextension")) {\n'
            '#ifdef HOLLOW_FMOD_ENABLED\n'
            '\t\t\t\tprint_line("Godot Player: FMOD supplied by built-in static extension; imported library is not loaded.");\n'
            '\t\t\t\tRef<GDExtensionFunctionLoader> fmod_loader;\n'
            '\t\t\t\tfmod_loader.instantiate();\n'
            '\t\t\t\tfmod_loader->set_initialization_function(&fmod_library_init);\n'
            '\t\t\t\tLoadStatus fmod_err = load_extension_with_loader("libgodot://hollow_fmod", fmod_loader);\n'
            '\t\t\t\tERR_CONTINUE_MSG(fmod_err == LOAD_STATUS_FAILED, vformat("Error loading built-in FMOD extension: \'%s\'.", s));\n'
            '#else\n'
            '\t\t\t\tprint_line("Godot Player: FMOD native audio is not bundled in this build; imported library is not loaded.");\n'
            '#endif\n'
            '\t\t\t\tcontinue;\n\t\t\t}\n'
            '\t\t\tLoadStatus err = load_extension(s);')
    replace(manager, '\tOS::get_singleton()->load_platform_gdextensions();',
            '\tOS::get_singleton()->load_platform_gdextensions();\n'
            '#if defined(HOLLOW_DUAL_SPINE_ENABLED) && defined(__APPLE__)\n'
            '\tString spine_ver = hollow_detect_spine_version();\n'
            '\tif (!spine_ver.is_empty()) {\n'
            '\t\tString fw = spine_ver == "4.2" ? "HollowSpine42.framework/HollowSpine42" : "HollowSpine43.framework/HollowSpine43";\n'
            '\t\tCFBundleRef bundle = CFBundleGetMainBundle();\n'
            '\t\tCFURLRef frameworks = bundle ? CFBundleCopyPrivateFrameworksURL(bundle) : nullptr;\n'
            '\t\tchar framework_dir[PATH_MAX];\n'
            '\t\tbool has_dir = frameworks && CFURLGetFileSystemRepresentation(frameworks, true, reinterpret_cast<UInt8 *>(framework_dir), sizeof(framework_dir));\n'
            '\t\tif (frameworks) CFRelease(frameworks);\n'
            '\t\tString fw_path = has_dir ? String::utf8(framework_dir).path_join(fw) : String();\n'
            '\t\tvoid *spine_handle = has_dir ? dlopen(fw_path.utf8().get_data(), RTLD_NOW | RTLD_LOCAL) : nullptr;\n'
            '\t\tif (!spine_handle) {\n'
            '\t\t\tconst char *load_error = dlerror();\n'
            '\t\t\tERR_PRINT(vformat("Godot Player: failed to open Spine %s framework (%s): %s", spine_ver, fw_path, String::utf8(load_error ? load_error : "application bundle unavailable")));\n'
            '\t\t} else {\n'
            '\t\t\tGDExtensionInitializationFunction init_fn = (GDExtensionInitializationFunction)dlsym(spine_handle, "spine_godot_library_init");\n'
            '\t\t\tif (!init_fn) {\n'
            '\t\t\t\tERR_PRINT(vformat("Godot Player: Spine %s framework is missing spine_godot_library_init.", spine_ver));\n'
            '\t\t\t} else {\n'
            '\t\t\t\tRef<GDExtensionFunctionLoader> spine_loader;\n'
            '\t\t\t\tspine_loader.instantiate();\n'
            '\t\t\t\tspine_loader->set_initialization_function(init_fn);\n'
            '\t\t\t\tLoadStatus spine_err = load_extension_with_loader(vformat("libgodot://hollow_spine_%s", spine_ver), spine_loader);\n'
            '\t\t\t\tif (spine_err == LOAD_STATUS_FAILED) {\n'
            '\t\t\t\t\tERR_PRINT(vformat("Godot Player: failed to initialize Spine %s extension.", spine_ver));\n'
            '\t\t\t\t} else {\n'
            '\t\t\t\t\tprint_line(vformat("Godot Player: loaded Spine %s dynamic framework.", spine_ver));\n'
            '\t\t\t\t}\n'
            '\t\t\t}\n'
            '\t\t}\n'
            '\t} else {\n'
            '\t\tprint_line("Godot Player: no Spine 4.2/4.3 assets detected; Spine extension skipped.");\n'
            '\t}\n'
            '#endif')


def legacy_script_classes(engine):
    # Godot 4.0/4.1 exports have a global class cache, but predate these two
    # metadata flags. Default to the ordinary non-tool, non-abstract class.
    required = ' || !c.has("is_abstract") || !c.has("is_tool")'
    for relative, expected in (("core/object/script_language.cpp", 2), ("core/config/project_settings.cpp", 1)):
        path = engine / relative
        source = path.read_text(encoding="utf-8")
        if source.count(required) != expected:
            raise RuntimeError(f"Legacy script class patch anchor mismatch in {relative}")
        source = source.replace(required, "").replace('c["is_abstract"], c["is_tool"]', 'c.get("is_abstract", false), c.get("is_tool", false)')
        path.write_text(source, encoding="utf-8", newline="\n")

    # Keep the current parser restriction for newer projects and editor use.
    # Older exports could already contain class_name on scene subresources.
    parser = engine / "modules/gdscript/gdscript_parser.cpp"
    replace(parser, '#include "gdscript_parser.h"', '#include "gdscript_parser.h"\n#include <cstdlib>\n#include <cstring>')
    replace(parser, 'if (script_path.begins_with("res://") && script_path.contains("::")) {',
            'const char *legacy_classes = std::getenv("HOLLOW_LEGACY_GDSCRIPT");\n'
            '\tif (script_path.begins_with("res://") && script_path.contains("::") &&\n'
            '\t\t\t(!legacy_classes || std::strcmp(legacy_classes, "1") != 0)) {')


def legacy_script_node_exports(engine):
    parser = engine / "modules/gdscript/gdscript_parser.cpp"
    text = parser.read_text(encoding="utf-8")
    guard = 'variable->export_info.hint == PROPERTY_HINT_NODE_TYPE && !ClassDB::is_parent_class(p_class->base_type.native_type, SNAME("Node"))'
    if text.count(guard) != 2:
        raise RuntimeError("Legacy node export patch anchor mismatch")
    # A few legacy Resource scripts exported optional Node references. Keep
    # the rule for newer exports; those declarations could already ship in 4.1.
    text = text.replace(guard, guard +
            ' &&\n\t\t\t!(ClassDB::is_parent_class(p_class->base_type.native_type, SNAME("Resource")) &&\n'
            '\t\t\t\tstd::getenv("HOLLOW_LEGACY_GDSCRIPT") && std::strcmp(std::getenv("HOLLOW_LEGACY_GDSCRIPT"), "1") == 0)')
    parser.write_text(text, encoding="utf-8", newline="\n")


def validated_call_null_guard(engine):
    # Template release builds normally omit null/freed-instance checks on typed
    # validated MethodBind calls, turning a missing Spine/extension resource
    # into a null `this` dereference. Keep release execution safe cleanly.
    vm = engine / "modules/gdscript/gdscript_vm.cpp"
    text = vm.read_text(encoding="utf-8")
    old = "#else\n\t\t\t\tObject *base_obj = *VariantInternal::get_object(base);\n#endif"
    new = ("#else\n"
           "\t\t\t\tbool freed = false;\n"
           "\t\t\t\tObject *base_obj = base->get_validated_object_with_check(freed);\n"
           "\t\t\t\tif (unlikely(freed)) {\n"
           "\t\t\t\t\tERR_PRINT(METHOD_CALL_ON_FREED_INSTANCE_ERROR(method));\n"
           "\t\t\t\t\tretvalue = _get_default_variant_for_data_type(return_type);\n"
           "\t\t\t\t\tOPCODE_BREAK;\n"
           "\t\t\t\t} else if (unlikely(!base_obj)) {\n"
           "\t\t\t\t\tERR_PRINT(METHOD_CALL_ON_NULL_VALUE_ERROR(method));\n"
           "\t\t\t\t\tretvalue = _get_default_variant_for_data_type(return_type);\n"
           "\t\t\t\t\tOPCODE_BREAK;\n"
           "\t\t\t\t}\n"
           "#endif")
    if text.count(old) != 2:
        raise RuntimeError(f"Release VM null-guard anchor count mismatch in {vm.name}: {text.count(old)}")
    vm.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def prepare(engine, limbo, report, notice, verify_revision=True):
    target = engine / "modules/limboai"
    if target.exists():
        raise RuntimeError("Use a clean engine tree; LimboAI is already present.")
    if verify_revision:
        actual = subprocess.check_output(["git", "-c", "safe.directory=" + limbo.resolve().as_posix(), "-C", str(limbo), "rev-parse", "HEAD"], text=True).strip()
        if actual != LIMBO_REVISION:
            raise RuntimeError("Unexpected LimboAI revision")
    if not (limbo / "SCsub").is_file() or "LIMBOAI_MODULE" not in (limbo / "SCsub").read_text():
        raise RuntimeError("Expected official LimboAI built-in module sources")
    shutil.copytree(limbo, target, ignore=shutil.ignore_patterns(".git", "godot-cpp", "demo", "tests", ".github"))
    tokenizer(engine)
    builtin_extension(engine)
    legacy_script_classes(engine)
    legacy_script_node_exports(engine)
    validated_call_null_guard(engine)
    notice.parent.mkdir(parents=True, exist_ok=True)
    notice.write_text((limbo / "LICENSE.md").read_text(encoding="utf-8"), encoding="utf-8")
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text(json.dumps({"legacy_tokenizers": [100, 101], "legacy_script_class_cache": True, "validated_release_null_guard": True, "limboai": "1.8.1", "revision": LIMBO_REVISION, "linkage": "static built-in module; imported libraries remain blocked"}, indent=2) + "\n")
    print("Bundled LimboAI 1.8.1:", LIMBO_REVISION)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=Path)
    parser.add_argument("limbo", type=Path)
    parser.add_argument("--report", type=Path, default=Path("build/compatibility-build.json"))
    parser.add_argument("--notice", type=Path, default=Path("build/COMPATIBILITY-LICENSES.txt"))
    args = parser.parse_args()
    prepare(args.engine.resolve(), args.limbo.resolve(), args.report, args.notice)
