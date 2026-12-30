"""Embed official Godot 3.6.3 in an isolated, bundled iOS framework."""
from pathlib import Path
import argparse
import json
import re
import shutil

ROOT = Path(__file__).resolve().parents[1]
REVISION = "a3378686f7196db78d7b3cc7947f72a13bc4864c"


def replace(path, old, new):
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise RuntimeError(f"Godot 3 patch anchor mismatch in {path.name}: {old[:70]}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def patch_navigation(engine):
    # Upstream appends Recast's objects, adds RVO2 to that same list, then
    # appends the entire list again. A normal archive search can hide this;
    # force-loading the framework exposes duplicate Recast definitions.
    # Accumulate both libraries and append once, retaining all dependencies.
    navigation = engine / "modules/navigation/SCsub"
    replace(navigation, "    env.modules_sources += thirdparty_obj\n\n# RVO2",
            "\n# RVO2")
    replace(navigation, "    env.modules_sources += thirdparty_obj\n\n\n# Godot source files",
            "env.modules_sources += thirdparty_obj\n\n\n# Godot source files")
    print("Godot 3 navigation archive: Recast/RVO2 objects appended once.")


def patch_texture_imports(engine):
    importer = engine / "core/io/resource_importer.cpp"
    replace(importer, "\tbool path_found = false; //first match must have priority",
            """\tbool path_found = false; //first match must have priority
#ifdef IPHONE_ENABLED
	String desktop_texture;
	auto use_desktop_texture = [&]() {
		if (r_path_and_type.path.empty() && r_path_and_type.type == "StreamTexture") {
			r_path_and_type.path = desktop_texture;
		}
	};
#endif""")
    replace(importer, "\t\tif (err == ERR_FILE_EOF) {\n\t\t\tmemdelete(f);\n\t\t\treturn OK;",
            """		if (err == ERR_FILE_EOF) {
#ifdef IPHONE_ENABLED
			use_desktop_texture();
#endif
			memdelete(f);
			return OK;""")
    replace(importer, """				if (OS::get_singleton()->has_feature(feature)) {
					r_path_and_type.path = value;""", """				String candidate = value;
#ifdef IPHONE_ENABLED
				if (candidate.ends_with(".stex")) {
					if (!FileAccess::exists(candidate)) {
						continue; // Desktop exports can list variants absent from the pack.
					}
					if (feature == "s3tc" && candidate.ends_with(".s3tc.stex")) {
						desktop_texture = candidate; // The GLES upload path decompresses unsupported S3TC.
					}
				}
#endif
				if (OS::get_singleton()->has_feature(feature)) {
					r_path_and_type.path = candidate;""")
    replace(importer, "\tmemdelete(f);\n\n\tif (r_path_and_type.path == String()",
            """	memdelete(f);
#ifdef IPHONE_ENABLED
	use_desktop_texture();
#endif

	if (r_path_and_type.path == String()""")


def patch(engine):
    ios = engine / "platform/iphone"
    marker = ios / "player3-patch.json"
    if marker.exists():
        raise RuntimeError("Use a clean Godot 3.6.3 source tree.")
    patch_navigation(engine)
    patch_texture_imports(engine)
    shutil.copytree(ROOT / "runtime_shared/player_tools", engine / "modules/player_tools")
    # Runtime registration of Objective-C classes/protocols is process-wide,
    # regardless of Mach-O symbol visibility. Prefix every engine-owned name.
    names = set()
    sources = []
    for folder in [engine / "platform/iphone", engine / "drivers", engine / "modules"]:
        for path in folder.rglob("*"):
            if path.suffix in (".m", ".mm", ".h"):
                text = path.read_text(encoding="utf-8", errors="strict")
                names.update(re.findall(r"@interface\s+(\w+)\s*:", text))
                names.update(re.findall(r"@protocol\s+(\w+)\s*(?:<|\n)", text))
                sources.append(path)
    # Direct token replacement also updates @class forward declarations and
    # string-based class references, without macro pollution of Apple headers.
    pattern = re.compile(r"\b(" + "|".join(sorted(names, key=len, reverse=True)) + r")\b")
    for path in sources:
        text = path.read_text(encoding="utf-8")
        updated = pattern.sub(lambda match: "GP3" + match.group(), text)
        if updated != text:
            path.write_text(updated, encoding="utf-8", newline="\n")
    scsub = ios / "SCsub"
    for name in ["main.m", "godot_app_delegate.m", "godot_scene_delegate.m"]:
        replace(scsub, f'    "{name}",\n', "")
    replace(scsub, '    "godot_iphone.mm",', '    "godot_iphone.mm",\n    "player3_runtime.mm",\n    "player3_plugins.cpp",')
    for name in ["Godot3API.h", "player3_runtime.mm", "player3_plugins.cpp"]:
        shutil.copy2(ROOT / ("ios" if name.endswith(".h") else "runtime3") / name, ios / name)
    delegate = ios / "app_delegate.mm"
    replace(delegate, '#import "app_delegate.h"', '#import "app_delegate.h"\nextern NSString *gp3_save_path;')
    replace(delegate, 'NSString *documentsDirectory = [paths objectAtIndex:0];', 'NSString *documentsDirectory = gp3_save_path;')
    replace(delegate, '\t\texit(0);\n\t\treturn FALSE;', '\t\treturn FALSE;')
    replace(delegate, '\tself.window.rootViewController = viewController;', '\t// The SwiftUI host owns the only application window.')
    replace(delegate, '\t[self.window makeKeyAndVisible];', '\t// Return this controller to the existing host instead.')
    # Ignore export scaffolding arguments. Only the validated selected PCK may
    # choose the project; no Info.plist path can redirect it to a dummy project.
    bootstrap = ios / "godot_iphone.mm"
    replace(bootstrap, '\targc = add_path(argc, fargv);\n\targc = add_cmdline(argc, fargv);', '\t// Explicit player arguments only.')
    replace(ios / "os_iphone.h", "String get_user_data_dir() const;",
        'String get_user_data_dir() const;\n\tvirtual String get_resource_dir() const { const char *p = getenv("HOLLOW_GAME_FILES"); return p && *p ? String::utf8(p) : OS_Unix::get_resource_dir(); }\n\tvirtual String get_executable_path() const { const char *p = getenv("HOLLOW_GAME_FILES"); return p && *p ? String::utf8(p).plus_file("game") : OS_Unix::get_executable_path(); }')
    os_file = ios / "os_iphone.mm"
    replace(os_file, 'void OSIPhone::joy_button(int p_device, int p_button, bool p_pressed) {', 'extern bool gp3_should_filter_controller();\nvoid OSIPhone::joy_button(int p_device, int p_button, bool p_pressed) {\n\tif (gp3_should_filter_controller()) return;')
    replace(os_file, 'void OSIPhone::joy_axis(int p_device, int p_axis, float p_value) {', 'void OSIPhone::joy_axis(int p_device, int p_axis, float p_value) {\n\tif (gp3_should_filter_controller()) return;')
    replace(os_file, 'void OSIPhone::start() {\n\tMain::start();',
            'extern bool gp3_main_started;\nvoid OSIPhone::start() {\n\tgp3_main_started = Main::start();')
    anchor = 'Error OSIPhone::open_dynamic_library(const String p_path, void *&p_library_handle, bool p_also_set_library_path) {'
    replace(os_file, anchor, anchor + '\n\tERR_FAIL_V_MSG(ERR_UNAVAILABLE, "Godot Player does not load native game libraries.");')
    pack_file = engine / "core/io/file_access_pack.cpp"
    replace(pack_file,
            'if (ver_major > VERSION_MAJOR || (ver_major == VERSION_MAJOR && ver_minor > VERSION_MINOR)) {\n'
            '\t\tf->close();\n'
            '\t\tmemdelete(f);\n'
            '\t\tERR_FAIL_V_MSG(false, "Pack created with a newer version of the engine: " + itos(ver_major) + "." + itos(ver_minor) + ".");\n'
            '\t}',
            'if (ver_major > VERSION_MAJOR || (ver_major == VERSION_MAJOR && ver_minor > VERSION_MINOR && !(ver_major == 3 && ver_minor == 7))) {\n'
            '\t\tf->close();\n'
            '\t\tmemdelete(f);\n'
            '\t\tERR_FAIL_V_MSG(false, "Pack created with a newer version of the engine: " + itos(ver_major) + "." + itos(ver_minor) + ".");\n'
            '\t}\n'
            '\tif (ver_major == 3 && ver_minor == 7) {\n'
            '\t\tWARN_PRINT("Opening Godot 3.7 pack in Godot 3.6.3 compatibility mode.");\n'
            '\t}')
    variant_call = engine / "core/variant_call.cpp"
    replace(variant_call,
            '#ifdef DEBUG_ENABLED\n'
            '\t\tif (!E) {\n'
            '\t\t\tr_error.error = Variant::CallError::CALL_ERROR_INVALID_METHOD;\n'
            '\t\t\treturn;\n'
            '\t\t}\n'
            '#endif\n'
            '\t\t_VariantCall::FuncData &funcdata = E->get();',
            '\t\tif (!E) {\n'
            '\t\t\tr_error.error = Variant::CallError::CALL_ERROR_INVALID_METHOD;\n'
            '\t\t\treturn;\n'
            '\t\t}\n'
            '\t\t_VariantCall::FuncData &funcdata = E->get();')
    gdscript_func = engine / "modules/gdscript/gdscript_function.cpp"
    replace(gdscript_func,
            '\t\t\t\tVariant::CallError err;\n'
            '\t\t\t\tif (call_ret) {\n'
            '\t\t\t\t\tGET_VARIANT_PTR(ret, argc);\n'
            '\t\t\t\t\tbase->call_ptr(*methodname, (const Variant **)argptrs, argc, ret, err);\n'
            '\t\t\t\t} else {\n'
            '\t\t\t\t\tbase->call_ptr(*methodname, (const Variant **)argptrs, argc, nullptr, err);\n'
            '\t\t\t\t}\n'
            '#ifdef DEBUG_ENABLED\n'
            '\t\t\t\tif (GDScriptLanguage::get_singleton()->profiling) {\n'
            '\t\t\t\t\tfunction_call_time += OS::get_singleton()->get_ticks_usec() - call_time;\n'
            '\t\t\t\t}\n'
            '\n'
            '\t\t\t\tif (err.error != Variant::CallError::CALL_OK) {',
            '\t\t\t\tVariant::CallError err;\n'
            '\t\t\t\tVariant *call_ret_ptr = nullptr;\n'
            '\t\t\t\tif (call_ret) {\n'
            '\t\t\t\t\tGET_VARIANT_PTR(ret, argc);\n'
            '\t\t\t\t\tcall_ret_ptr = ret;\n'
            '\t\t\t\t\tbase->call_ptr(*methodname, (const Variant **)argptrs, argc, ret, err);\n'
            '\t\t\t\t} else {\n'
            '\t\t\t\t\tbase->call_ptr(*methodname, (const Variant **)argptrs, argc, nullptr, err);\n'
            '\t\t\t\t}\n'
            '\t\t\t\tif (err.error != Variant::CallError::CALL_OK && call_ret_ptr) {\n'
            '\t\t\t\t\t*call_ret_ptr = Variant();\n'
            '\t\t\t\t}\n'
            '#ifndef DEBUG_ENABLED\n'
            '\t\t\t\tif (err.error == Variant::CallError::CALL_ERROR_INVALID_METHOD || err.error == Variant::CallError::CALL_ERROR_INSTANCE_IS_NULL) {\n'
            '\t\t\t\t\tERR_PRINT(vformat("SCRIPT ERROR: failed call \'%s\' in \'%s\' (base: %s)", String(*methodname), String(name), Variant::get_type_name(base->get_type())));\n'
            '\t\t\t\t\tOPCODE_BREAK;\n'
            '\t\t\t\t}\n'
            '#else\n'
            '\t\t\t\tif (GDScriptLanguage::get_singleton()->profiling) {\n'
            '\t\t\t\t\tfunction_call_time += OS::get_singleton()->get_ticks_usec() - call_time;\n'
            '\t\t\t\t}\n'
            '\n'
            '\t\t\t\tif (err.error != Variant::CallError::CALL_OK) {')
    # Virtual cursor state must be visible to games querying OS/Input APIs.
    replace(ios / "os_iphone.h", 'virtual void set_mouse_show(bool p_show);',
            'MouseMode player_mouse_mode = MOUSE_MODE_VISIBLE;\n\tvirtual void set_mouse_mode(MouseMode p_mode) { player_mouse_mode = p_mode; }\n\tvirtual MouseMode get_mouse_mode() const { return player_mouse_mode; }\n\tvirtual void set_mouse_show(bool p_show);')
    replace(os_file, 'Point2 OSIPhone::get_mouse_position() const {\n\t// Not supported for iOS\n\treturn Point2();',
            'Point2 OSIPhone::get_mouse_position() const {\n\treturn input ? input->get_mouse_position() : Point2();')
    replace(os_file, 'int OSIPhone::get_mouse_button_state() const {\n\t// Not supported for iOS\n\treturn 0;',
            'int OSIPhone::get_mouse_button_state() const {\n\treturn input ? input->get_mouse_button_mask() : 0;')
    controller = ios / "view_controller.mm"
    replace(controller, '- (BOOL)prefersHomeIndicatorAutoHidden {',
        '- (BOOL)prefersHomeIndicatorAutoHidden {\n\treturn ![NSUserDefaults.standardUserDefaults objectForKey:@"hollowHideHomeIndicator"] || [NSUserDefaults.standardUserDefaults boolForKey:@"hollowHideHomeIndicator"];')
    replace(controller, '- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {',
        '- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {\n\tif (![NSUserDefaults.standardUserDefaults objectForKey:@"hollowHideHomeIndicator"] || [NSUserDefaults.standardUserDefaults boolForKey:@"hollowHideHomeIndicator"]) return UIRectEdgeAll;')
    replace(controller, '- (BOOL)shouldAutorotate {', '- (BOOL)shouldAutorotate {\n\treturn YES;')
    replace(controller, '- (UIInterfaceOrientationMask)supportedInterfaceOrientations {',
            '- (UIInterfaceOrientationMask)supportedInterfaceOrientations {\n\treturn UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape;')
    renderer = ios / "godot_view_renderer.mm"
    replace(ios / "godot_view.mm", '[UIApplication sharedApplication].delegate.window.windowScene.interfaceOrientation',
            'self.window.windowScene.interfaceOrientation')
    replace(ios / "godot_view.mm", '- (void)startRendering {',
            '- (void)didMoveToWindow {\n'
            '\t[super didMoveToWindow];\n'
            '\tif (self.window && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) [self startRendering];\n'
            '\telse if (!self.window) [self stopRendering];\n}\n\n- (void)startRendering {')
    replace(ios / "godot_view.mm", '- (void)drawView {',
            '- (void)drawView {\n\tif (!self.window || self.bounds.size.width < 1 || self.bounds.size.height < 1) return;')
    replace(os_file, '#include "drivers/unix/syslog_logger.h"',
            '#include "drivers/unix/syslog_logger.h"\n#include <cstdio>\n#include <cstdlib>\n'
            'class HollowGodot3FileLogger : public Logger {\n'
            '\tFILE *file = nullptr;\n'
            'public:\n'
            '\texplicit HollowGodot3FileLogger(const char *p_path) {\n'
            '\t\tif (p_path && p_path[0]) file = std::fopen(p_path, "a");\n'
            '\t}\n'
            '\tvirtual void logv(const char *p_format, va_list p_list, bool p_err) override {\n'
            '\t\tif (!file || !should_log(p_err)) return;\n'
            '\t\tstd::vfprintf(file, p_format, p_list);\n'
            '\t\tstd::fflush(file);\n'
            '\t}\n'
            '\tvirtual ~HollowGodot3FileLogger() {\n'
            '\t\tif (file) { std::fclose(file); file = nullptr; }\n'
            '\t}\n'
            '};')
    replace(os_file, '\tloggers.push_back(memnew(SyslogLogger));',
            '\tloggers.push_back(memnew(SyslogLogger));\n'
            '\tif (const char *hollow_log = std::getenv("HOLLOW_GODOT3_LOG")) {\n'
            '\t\tif (hollow_log[0]) loggers.push_back(memnew(HollowGodot3FileLogger(hollow_log)));\n'
            '\t}')
    replace(renderer, '#import "godot_view_renderer.h"',
            '#import "godot_view_renderer.h"\n#import "app_delegate.h"\n#import "view_controller.h"\nextern bool gp3_main_started;\nextern void gp3_render_ready();\nextern void gp3_record_stage(const char *stage);')
    replace(renderer, '@property(assign, nonatomic) BOOL hasFinishedSetup;',
            '@property(assign, nonatomic) BOOL hasFinishedSetup;\n@property(assign, nonatomic) BOOL playerFailed;\n- (void)playerFailure;')
    replace(renderer, '\t\texit(0);', '\t\t[self playerFailure];\n\t\treturn YES;')
    replace(renderer, '- (BOOL)setupView:(UIView *)view {', '- (BOOL)setupView:(UIView *)view {\n\tif (self.playerFailed) return YES;')
    replace(renderer, '\tMain::setup2();', '\tgp3_record_stage("calling Main::setup2");\n\tif (Main::setup2() != OK) { gp3_record_stage("Main::setup2 failed"); [self playerFailure]; return; }\n\tgp3_record_stage("Main::setup2 succeeded");\n\tgp3_render_ready();')
    replace(renderer, '\t\tOSIPhone::get_singleton()->start();',
            '\t\tgp3_record_stage("calling Main::start");\n\t\tOSIPhone::get_singleton()->start();\n\t\tgp3_record_stage("Main::start returned");\n\t\tif (!gp3_main_started || !OS::get_singleton()->get_main_loop()) [self playerFailure];')
    # Two @end markers exist (private interface and implementation).
    text = renderer.read_text(encoding="utf-8")
    at = text.rfind("@end")
    text = text[:at] + '''- (void)playerFailure {
    self.playerFailed = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Godot 3 game could not start" message:@"See player.log in this game's save folder. Close and reopen the app before trying another game." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [GP3AppDelegate.viewController presentViewController:alert animated:YES completion:nil];
    });
}

''' + text[at:]
    renderer.write_text(text, encoding="utf-8", newline="\n")
    metadata = {"engine_revision": REVISION, "objc_names": sorted("GP3" + n for n in names), "export": "GP3GetAPI", "native_game_libraries": "blocked"}
    marker.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    print(f"Godot 3 isolated framework patched; {len(names)} Objective-C names prefixed.")
    return metadata


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=Path)
    patch(parser.parse_args().engine.resolve())
