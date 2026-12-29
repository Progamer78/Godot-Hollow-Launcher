"""Install the trusted Mono host, with an optional isolated test entry point."""
from pathlib import Path
import argparse
import shutil
from patch_engine import replace

ROOT = Path(__file__).resolve().parents[1]

def _patch_scene_properties(engine):
    scene = engine / 'scene/resources/packed_scene.cpp'
    replace(scene, '#include "scene/gui/control.h"', '#include "scene/gui/control.h"\n#include "scene/gui/rich_text_label.h"')
    set_property = '\t\t\t\t\t\t\tnode->set(snames[nprops[j].name], value, &valid);'
    replace(scene, set_property, set_property + '''
							// Keep serialized instance overrides when C# dispatch consumes
							// a built-in flag without applying it to the native node.
							if (n.instance >= 0 && n.owner >= 0 && value.get_type() == Variant::BOOL) {
								const StringName &property = snames[nprops[j].name];
								const bool expected = bool(value);
								const bool restore_unique = property == SNAME("unique_name_in_owner") &&
										node->is_unique_name_in_owner() != expected;
								CanvasItem *canvas = property == SNAME("visible") ? Object::cast_to<CanvasItem>(node) : nullptr;
								const bool restore_visibility = canvas && canvas->is_visible() != expected;
								if (restore_unique || restore_visibility) {
									ScriptInstance *script_instance = node->get_script_instance();
									ScriptLanguage *language = script_instance ? script_instance->get_language() : nullptr;
									if (language && language->get_name() == "C#") {
										if (restore_unique) {
											node->set_unique_name_in_owner(expected);
										} else {
											canvas->set_visible(expected);
										}
										print_verbose(vformat("Hollow: restored '%s' on scene instance '%s'.", property, snames[n.name]));
									}
								}
							}
							if (snames[nprops[j].name] == SNAME("bbcode_enabled") && value.get_type() == Variant::BOOL) {
								RichTextLabel *label = Object::cast_to<RichTextLabel>(node);
								ScriptInstance *script_instance = label ? label->get_script_instance() : nullptr;
								ScriptLanguage *language = script_instance ? script_instance->get_language() : nullptr;
								if (language && language->get_name() == "C#" && label->is_using_bbcode() != bool(value)) {
									label->set_use_bbcode(bool(value));
								}
							}''')
    replace(scene, '''			Array array = base->get(dnp.property, &valid);
			ERR_CONTINUE_EDMSG(!valid, vformat("Failed to get property '%s' from node '%s'.", dnp.property, base->get_name()));''', '''			Array array = base->get(dnp.property, &valid);
			if (!valid) {
				// An exported C# array may not exist until the scene assigns the resolved nodes.
				ScriptInstance *script_instance = base->get_script_instance();
				ScriptLanguage *language = script_instance ? script_instance->get_language() : nullptr;
				bool declared_array = language && language->get_name() == "C#" &&
						script_instance->get_property_type(dnp.property) == Variant::ARRAY;
				ERR_CONTINUE_EDMSG(!declared_array, vformat("Failed to get property '%s' from node '%s'.", dnp.property, base->get_name()));
			}''')


def _patch_instance_property_bridge(mono):
    callbacks = mono / 'mono_gd/gd_mono_cache.h'
    for method in ('Set', 'Get'):
        signature = f'using FuncCSharpInstanceBridge_{method} = '
        replace(callbacks, signature + 'bool(', signature + 'uint8_t(')
    instance = mono / 'csharp_script.cpp'
    replace(instance, 'gchandle.get_intptr(), &p_name, &p_value);\n}\n\nbool CSharpInstance::get',
            'gchandle.get_intptr(), &p_name, &p_value) == 1;\n}\n\nbool CSharpInstance::get')
    replace(instance, '''	bool ret = GDMonoCache::managed_callbacks.CSharpInstanceBridge_Get(
			gchandle.get_intptr(), &p_name, &ret_value);

	if (ret) {''', '''	// The managed callback returns the byte-valued godot_bool enum.
	const uint8_t result = GDMonoCache::managed_callbacks.CSharpInstanceBridge_Get(
			gchandle.get_intptr(), &p_name, &ret_value);

	// Failed managed lookups leave the output Nil. Preserve a value already
	// written by the interpreter even if the callback status was lost.
	if (result == 1 || ret_value.get_type() != Variant::NIL) {
		if (ret_value.get_type() == Variant::NIL) {
			const Variant::Type native_type = ClassDB::get_property_type(owner->get_class_name(), p_name);
			if (native_type != Variant::NIL && native_type != Variant::OBJECT) {
				// Let Object::get read the typed native property.
				return false;
			}
		}''')


def patch(engine, proof=False):
    mono = engine / 'modules/mono'
    _patch_scene_properties(engine)
    _patch_instance_property_bridge(mono)
    shutil.copyfile(ROOT / 'runtime_dotnet/host/hollow_dotnet_host.cpp', mono / 'mono_gd/hollow_dotnet_host.cpp')
    cpp = mono / 'mono_gd/gd_mono.cpp'
    replace(cpp, 'GDMono *GDMono::singleton = nullptr;', '''extern int hollow_dotnet_initialize(const char *, const char *, int, const char **, const char **, void **, unsigned int *);
extern "C" int coreclr_create_delegate(void *, unsigned int, const char *, const char *, const char *, void **);
#ifndef TOOLS_ENABLED
static bool hollow_has_managed_game_assemblies() {
    const String assembly = Path::get_csharp_project_name();
    if (assembly.is_empty() || assembly.get_file() != assembly || assembly.contains(":")) {
        return false;
    }
    Ref<DirAccess> publish = DirAccess::open("res://.godot/mono/publish");
    if (publish.is_valid()) {
        publish->list_dir_begin();
        for (String name = publish->get_next(); !name.is_empty(); name = publish->get_next()) {
            if (publish->current_is_dir() && FileAccess::exists("res://.godot/mono/publish/" + name + "/" + assembly + ".dll")) {
                publish->list_dir_end();
                return true;
            }
        }
        publish->list_dir_end();
    }
    const String content = OS::get_singleton()->get_resource_dir();
    if (!content.is_empty()) {
        Ref<DirAccess> external = DirAccess::open(content);
        if (external.is_valid()) {
            external->list_dir_begin();
            for (String name = external->get_next(); !name.is_empty(); name = external->get_next()) {
                const String candidate = content.path_join(name);
                if (external->current_is_dir() && name.begins_with("data_" + assembly + "_") && FileAccess::exists(candidate.path_join(assembly + ".dll"))) {
                    external->list_dir_end();
                    return true;
                }
            }
            external->list_dir_end();
        }
    }
    return false;
}
#endif
GDMono *GDMono::singleton = nullptr;''')
    text = cpp.read_text(encoding='utf-8')
    import re
    match = re.search(r'bool load_coreclr\([^)]*\) \{', text)
    if not match: raise RuntimeError('No CoreCLR host anchor')
    text = text[:match.end()] + '''
    coreclr_initialize = &hollow_dotnet_initialize;
    coreclr_create_delegate = &::coreclr_create_delegate;
    return true;
''' + text[match.end():]
    cpp.write_text(text, encoding='utf-8')
    replace(cpp, 'return OS::get_singleton()->has_feature("dotnet");', 'return hollow_has_managed_game_assemblies();')
    scsub = mono / 'SCsub'
    with scsub.open('a', encoding='utf-8') as target:
        target.write('\nimport os\nenv_mono.Append(CPPPATH=[os.environ["HOLLOW_MONO_NATIVE"] + "/include/mono-2.0"])\n')
        if proof: target.write('env_mono.Append(CPPDEFINES=["HOLLOW_DOTNET_PROOF"])\n')
    # The cloned module environment must receive its include flags before files
    # are registered with the builders.
    text = scsub.read_text(encoding='utf-8')
    tail = text[text.index('\nimport os\n'):]
    text = text[:text.index('\nimport os\n')]
    text = text.replace('env_mono = env_modules.Clone()', 'env_mono = env_modules.Clone()' + tail)
    scsub.write_text(text, encoding='utf-8')
    # The proof has a small UIKit entry point and runs the actual engine in
    # headless mode. Keep this change confined to the experimental source tree.
    if proof:
        shutil.copyfile(ROOT / 'ios/player_cursor_image.h', mono / 'mono_gd/player_cursor_image.h')
        replace(engine / 'drivers/apple_embedded/SCsub',
                'env_apple_embedded.add_source_files(env_apple_embedded.drivers_sources, "*.swift")',
                '# UIKit proof supplies main; ordinary Hollow builds retain SwiftUI.')
        replace(engine / 'drivers/apple_embedded/os_apple_embedded.mm',
                'Vector<Logger *> loggers;',
                'Vector<Logger *> loggers;\n\tloggers.push_back(memnew(StdLogger));')

if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('engine',type=Path);parser.add_argument('--proof',action='store_true')
    args=parser.parse_args();patch(args.engine.resolve(),proof=args.proof)
