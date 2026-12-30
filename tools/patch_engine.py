"""Apply narrowly anchored player changes to an unmodified 4.7.2 source tree."""
from pathlib import Path
import argparse
import shutil
from patch_ios_graphics import patch as patch_ios_graphics, patch_sampler_arrays

ROOT = Path(__file__).resolve().parents[1]
PATCH_REVISION = "hollow-swift-shared-dependencies-v12"


def replace(path, old, new):
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise RuntimeError(f"Expected exactly one patch anchor in {path}: {old[:80]!r}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def patch(engine):
    apple = engine / "drivers/apple_embedded"
    if "import SwiftUI" not in (apple / "app.swift").read_text(encoding="utf-8"):
        raise RuntimeError("Expected an unmodified official Apple entry point; refusing to patch twice.")
    patch_ios_graphics(engine)
    patch_sampler_arrays(engine)
    replace(apple / "os_apple_embedded.h", "\tstatic OS_AppleEmbedded *get_singleton();", '''	static OS_AppleEmbedded *get_singleton();
	void append_player_arguments(const List<String> &p_arguments) {
		List<String> user_args = get_cmdline_user_args();
		for (const String &argument : p_arguments) {
			user_args.push_back(argument);
		}
		set_cmdline(OS::get_executable_path().utf8().get_data(), get_cmdline_args(), user_args);
	}''')
    # Some games read the older OS.get_cmdline_args API. Expose game arguments
    # there too, without feeding those arguments back into engine option parsing.
    replace(engine / "core/core_bind.cpp", "\treturn cmdlinev;\n}\n\nVector<String> OS::get_cmdline_user_args()", '''#ifdef IOS_ENABLED
	for (const String &argument : ::OS::get_singleton()->get_cmdline_user_args()) {
		cmdlinev.push_back(argument);
	}
#endif
	return cmdlinev;
}

Vector<String> OS::get_cmdline_user_args()''')
    shutil.copytree(ROOT / "runtime_shared/player_tools", engine / "modules/player_tools")
    sdl = engine / "drivers/sdl/joypad_sdl.cpp"
    replace(sdl, '#include "joypad_sdl.h"', '#include "joypad_sdl.h"\n#ifdef IOS_ENABLED\nextern bool player_should_filter_controller();\n#else\nstatic bool player_should_filter_controller() { return false; }\n#endif')
    sdl.write_text(sdl.read_text(encoding="utf-8").replace('Input::get_singleton()->joy_axis(', 'if (!player_should_filter_controller()) Input::get_singleton()->joy_axis(').replace('Input::get_singleton()->joy_button(', 'if (!player_should_filter_controller()) Input::get_singleton()->joy_button(').replace('Input::get_singleton()->joy_hat(', 'if (!player_should_filter_controller()) Input::get_singleton()->joy_hat('), encoding="utf-8")
    # Keep upstream's actual SwiftUI entry point, app delegate and render view.
    # Swap only its immediate game view for the native pack chooser.
    for source in (ROOT / "ios").iterdir():
        if source.suffix in (".swift", ".mm", ".h", ".inc"):
            shutil.copy2(source, apple / source.name)
    # Compile this Foundation-only bridge with textual standard-library headers.
    # Xcode 26's C++ modules left a libc++ allocator template undefined in its
    # optimized vector<Entry> instantiation. Keep the other drivers unchanged.
    replace(apple / "SCsub",
        'env_apple_embedded.add_source_files(env_apple_embedded.drivers_sources, "*.mm")',
        'env_apple_embedded.add_source_files(env_apple_embedded.drivers_sources, [source for source in Glob("*.mm") if source.name != "ArchiveSupport.mm"])\n'
        'env_archive = env_apple_embedded.Clone()\n'
        'env_archive.Append(CCFLAGS=["-fno-modules", "-fno-cxx-modules"])\n'
        'import os\n'
        'if os.getenv("HOLLOW_RAR_INCLUDE"):\n'
        '    env_archive.Append(CPPDEFINES=["HOLLOW_RAR_ENABLED", "LIBARCHIVE_STATIC"], CPPPATH=[os.environ["HOLLOW_RAR_INCLUDE"]])\n'
        'env_archive.add_source_files(env_apple_embedded.drivers_sources, "ArchiveSupport.mm")')
    # Each Swift primary file is compiled with every other file in the module.
    # Upstream's builder only tracks the primary source, so cached consumers
    # otherwise retain old shared-type layouts/initializers after a model edit.
    replace(apple / "SCsub",
        'env_apple_embedded.add_source_files(env_apple_embedded.drivers_sources, "*.swift")',
        'swift_objects = []\n'
        'env_apple_embedded.add_source_files(swift_objects, "*.swift")\n'
        'env_apple_embedded.Depends(swift_objects, swift_files + Glob("*.h") + Glob("*.inc"))\n'
        'env_apple_embedded.drivers_sources += swift_objects')
    app = apple / "app.swift"
    original = app.read_text(encoding="utf-8")
    app.write_text(original[:original.index("import SwiftUI")] + "// Entry point provided by PlayerApp.swift.\n", encoding="utf-8")
    with (apple / "bridging_header_apple_embedded.h").open("a", encoding="utf-8") as header:
        header.write('\n#import "PlayerRuntime.h"\n#import "ArchiveSupport.h"\n')
    # Match the exported Xcode target's Swift language mode. These launcher
    # sources use explicit dispatch queues and do not require Swift 6 isolation.
    replace(engine / "platform_methods.py", '"-swift-version",\n        "6",', '"-swift-version",\n        "5",')
    # The exported player requires iOS 15. Match the Swift module target so
    # supported iOS 15 controls are available in both preflight and SCons.
    replace(engine / "platform_methods.py", 'target_suffix = "ios14.0"', 'target_suffix = "ios15.0"')
    replace(engine / "platform_methods.py", 'target_suffix = "ios14.0-simulator"', 'target_suffix = "ios15.0-simulator"')

    service = apple / "app_delegate_service.mm"
    replace(service, "int gargc;", "extern BOOL player_engine_ready;\nint gargc;")
    replace(service,
        "- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {",
        "- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {\n"
        "\t// Native library first; engine globals do not exist until Play.\n\treturn YES;\n}\n\n"
        "- (BOOL)startPlayerWithArguments:(NSArray<NSString *> *)arguments {")
    replace(service, "\tNSArray *arguments = [[NSProcessInfo processInfo] arguments];", "\t// Explicit, validated --main-pack supplied by the runtime adapter.")
    replace(service, "\t\texit(0);\n\t\treturn NO;", "\t\treturn NO; // Return a launch error to the native launcher.")
    replace(service, "malloc(sizeof(char *) * gargc)", "calloc(gargc + 1, sizeof(char *))")
    # Upstream callbacks assume its engine initialized during didFinishLaunching.
    # While the picker/library is showing there is intentionally no OS singleton.
    text = service.read_text(encoding="utf-8")
    for signature in [
        "- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application",
        "- (void)applicationWillTerminate:(UIApplication *)application",
        "- (void)onAudioInterruption:(NSNotification *)notification",
        "- (void)applicationWillResignActive:(UIApplication *)application",
        "- (void)applicationDidBecomeActive:(UIApplication *)application",
        "- (void)applicationDidEnterBackground:(UIApplication *)application",
        "- (void)applicationWillEnterForeground:(UIApplication *)application",
    ]:
        anchor = signature + " {"
        assert text.count(anchor) == 1, signature
        text = text.replace(anchor, anchor + "\n\tif (!player_engine_ready || !OS_AppleEmbedded::get_singleton()) return;")
    for name in ["sceneDidDisconnect", "sceneWillResignActive", "sceneDidBecomeActive", "sceneDidEnterBackground", "sceneWillEnterForeground"]:
        start = text.index("- (void)" + name + ":")
        brace = text.index("{", start)
        text = text[:brace+1] + "\n\tif (!player_engine_ready || !OS_AppleEmbedded::get_singleton()) return;" + text[brace+1:]
    service.write_text(text, encoding="utf-8", newline="\n")

    view = apple / "godot_view_apple_embedded.mm"
    for event in ["touchesBegan", "touchesMoved", "touchesEnded", "touchesCancelled"]:
        signature = f"- (void){event}:(NSSet *)touches withEvent:(UIEvent *)event {{"
        replace(view, signature, signature + "\n\tif (!DisplayServerAppleEmbedded::get_singleton()) return;")

    renderer = apple / "godot_view_renderer.mm"
    replace(renderer, '#import "godot_view_renderer.h"',
        '#import "godot_view_renderer.h"\n#import "app_delegate_service.h"\n#import "godot_view_controller.h"\n#import "PlayerRuntime.h"\nextern BOOL player_main_started;')
    replace(renderer, "@property(assign, nonatomic) BOOL hasFinishedSetup;",
        "@property(assign, nonatomic) BOOL hasFinishedSetup;\n@property(assign, nonatomic) BOOL playerSetupFailed;\n@property(assign, nonatomic) BOOL playerFirstFrame;")
    replace(renderer, "\tif (self.hasFinishedSetup) {", "\tif (self.playerSetupFailed) return YES;\n\tif (self.hasFinishedSetup) {")
    replace(renderer, "\tMain::setup2();",
        '\t[PlayerRuntime recordStartupStage:@"Initializing graphics, resources and scripting (setup2)"];\n'
        '\tif (Main::setup2() != OK) {\n\t\t[self playerFailed:@"Godot rendering or project setup failed. See player.log, then close and reopen the app."];\n\t\treturn;\n\t}\n'
        '\t[PlayerRuntime recordStartupStage:@"Graphics and scripting initialized"];\n'
        "\t// Play occurs after the scene became active; replay initial focus only\n"
        "\t// after audio and rendering subsystems have initialized.\n"
        "\tOS_AppleEmbedded::get_singleton()->on_focus_in();\n"
        "\t[PlayerRuntime logRuntimeConfiguration];")
    replace(renderer, "\t\tOS_AppleEmbedded::get_singleton()->start();",
        '\t\t[PlayerRuntime recordStartupStage:@"Loading main scene and initializing game nodes"];\n'
        '\t\tOS_AppleEmbedded::get_singleton()->start();\n'
        '\t\t[PlayerRuntime recordStartupStage:@"Main scene initialization returned"];\n'
        '\t\tif (!player_main_started || !OS::get_singleton()->get_main_loop()) [self playerFailed:[PlayerRuntime launchFailureMessage]];')
    replace(renderer, "- (void)renderOnView:(UIView *)view {",
        "- (void)renderOnView:(UIView *)view {\n\tif (self.playerSetupFailed) return;")
    replace(renderer, "\tOS_AppleEmbedded::get_singleton()->iterate();\n}\n\n@end",
        '\tOS_AppleEmbedded::get_singleton()->iterate();\n'
        '\tif (!self.playerFirstFrame) {\n'
        '\t\tself.playerFirstFrame = YES;\n'
        '\t\t[PlayerRuntime recordStartupStage:@"First game frame completed"];\n'
        '\t\tprint_line("Godot Player: first game frame completed.");\n'
        '\t\tLogger::set_flush_stdout_on_print(GLOBAL_GET("application/run/flush_stdout_on_print"));\n'
        '\t}\n}\n\n' +
        '- (void)playerFailed:(NSString *)message {\n'
        '\t[PlayerRuntime recordStartupStage:message];\n'
        '\tself.playerSetupFailed = YES;\n'
        '\tdispatch_async(dispatch_get_main_queue(), ^{\n'
        '\t\tUIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Game launch failed" message:message preferredStyle:UIAlertControllerStyleAlert];\n'
        '\t\t[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];\n'
        '\t\t[GDTAppDelegateService.viewController presentViewController:alert animated:YES completion:nil];\n'
        '\t});\n}\n\n@end')

    from patch_game_paths import patch as patch_game_paths
    patch_game_paths(engine)
    controller = apple / "godot_view_controller.mm"
    replace(controller, '- (BOOL)prefersHomeIndicatorAutoHidden {',
        '- (BOOL)prefersHomeIndicatorAutoHidden {\n\treturn ![NSUserDefaults.standardUserDefaults objectForKey:@"hollowHideHomeIndicator"] || [NSUserDefaults.standardUserDefaults boolForKey:@"hollowHideHomeIndicator"];')
    replace(controller, '- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {',
        '- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {\n\tif (![NSUserDefaults.standardUserDefaults objectForKey:@"hollowHideHomeIndicator"] || [NSUserDefaults.standardUserDefaults boolForKey:@"hollowHideHomeIndicator"]) return UIRectEdgeAll;')
    os_file = apple / "os_apple_embedded.mm"
    # Main::start returns a status, but upstream's void start() discards it.
    # Scene loading may fail after creating a main loop, so that pointer alone
    # cannot establish successful startup (the Goodbye Eternity logs show this).
    replace(os_file,
        "void OS_AppleEmbedded::start() {\n\tif (Main::start() == EXIT_SUCCESS) {",
        "extern BOOL player_main_started;\n\nvoid OS_AppleEmbedded::start() {\n"
        "\tplayer_main_started = Main::start() == EXIT_SUCCESS;\n\tif (player_main_started) {")
    replace(os_file,
        "String OS_AppleEmbedded::get_user_data_dir(const String &p_user_dir) const {",
        "extern NSString *player_save_path;\n\n"
        "String OS_AppleEmbedded::get_user_data_dir(const String &p_user_dir) const {\n"
        "\tif (player_save_path) return String::utf8([player_save_path UTF8String]);")
    replace(os_file,
        "Error OS_AppleEmbedded::open_dynamic_library(const String &p_path, void *&p_library_handle, GDExtensionData *p_data) {",
        "Error OS_AppleEmbedded::open_dynamic_library(const String &p_path, void *&p_library_handle, GDExtensionData *p_data) {\n"
        '\tERR_FAIL_V_MSG(ERR_UNAVAILABLE, "Godot Player does not load native libraries from games.");')
    # Game descriptors must never select a native library or an RTLD_SELF entry point.
    # The extension manager supplies native function pointers for Hollow's own extensions.
    open_library = "Error GDExtensionLibraryLoader::open_library(const String &p_path) {"
    replace(engine / "core/extension/gdextension_library_loader.cpp", open_library,
        open_library + '\n\tERR_FAIL_V_MSG(ERR_UNAVAILABLE, "Native game extensions are disabled in Godot Player.");')
    replace(engine / "core/extension/gdextension_manager.cpp",
        '\tClassDB::bind_method(D_METHOD("load_extension_from_function", "path", "init_func"), &GDExtensionManager::load_extension_from_function);',
        '\t// Hollow registers native entry points internally.')

    # iOS has touch input but upstream does not implement desktop mouse APIs.
    # Keep the ordinary engine Input event path and expose virtual mouse state.
    display_header = apple / "display_server_apple_embedded.h"
    replace(display_header, '#include "core/os/thread_safe.h"', '#include "core/os/thread_safe.h"\n#include "core/input/input.h"\n#include "player_cursor_image.h"')

    # The native host controls rotation and fits the render surface in portrait.
    # Games may request orientation changes, but cannot override that preference.
    display_file = apple / "display_server_apple_embedded.mm"
    replace(display_file,
        "void DisplayServerAppleEmbedded::screen_set_orientation(DisplayServerEnums::ScreenOrientation p_orientation, int p_screen) {",
        "extern NSString *player_orientation;\n"
        "void DisplayServerAppleEmbedded::screen_set_orientation(DisplayServerEnums::ScreenOrientation p_orientation, int p_screen) {\n"
        '\tif ([player_orientation isEqualToString:@"portrait"]) p_orientation = DisplayServerEnums::SCREEN_PORTRAIT;\n'
        '\telse if ([player_orientation isEqualToString:@"landscape"]) p_orientation = DisplayServerEnums::SCREEN_SENSOR_LANDSCAPE;\n'
        '\telse if (player_orientation) p_orientation = DisplayServerEnums::SCREEN_SENSOR;')
    controller = apple / "godot_view_controller.mm"
    replace(controller, "- (BOOL)shouldAutorotate {", "- (BOOL)shouldAutorotate {\n\treturn YES;")
    replace(controller, "- (UIInterfaceOrientationMask)supportedInterfaceOrientations {",
        "- (UIInterfaceOrientationMask)supportedInterfaceOrientations {\n"
        "\treturn UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape;")
    replace(display_header, "\t// MARK: Motion", '#include "player_mouse_display.inc"\n\n\t// MARK: Motion')
    replace(apple / "display_server_apple_embedded.mm",
        "\t\tcase DisplayServerEnums::FEATURE_CLIPBOARD:",
        "\t\tcase DisplayServerEnums::FEATURE_MOUSE:\n"
        "\t\tcase DisplayServerEnums::FEATURE_MOUSE_WARP:\n"
        "\t\tcase DisplayServerEnums::FEATURE_CURSOR_SHAPE:\n"
        "\t\tcase DisplayServerEnums::FEATURE_CUSTOM_CURSOR_SHAPE:\n"
        "\t\tcase DisplayServerEnums::FEATURE_CLIPBOARD:")

    # Check the generated translation unit, not just this patcher's contents.
    # A root-level patch_engine.py uploaded through the web is a different file
    # from tools/patch_engine.py, which is the file invoked by the workflow.
    if '#import "godot_view_controller.h"' not in renderer.read_text(encoding="utf-8"):
        raise RuntimeError("The renderer is missing the complete GDTViewController declaration.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", type=Path)
    print(f"Player patcher: {Path(__file__).resolve()} ({PATCH_REVISION})", flush=True)
    patch(parser.parse_args().engine.resolve())
    print("Verified generated renderer imports the complete GDTViewController interface.", flush=True)
