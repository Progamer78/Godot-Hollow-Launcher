"""Keep loose game paths separate from the signed application's resources."""
from patch_engine import replace

def patch(engine):
    apple = engine / "drivers/apple_embedded"
    # Expose the selected game's loose assets through ordinary Godot paths.
    replace(apple / "os_apple_embedded.h", "virtual String get_resource_dir() const override;",
        'virtual String get_executable_path() const override { const char *p = getenv("HOLLOW_GAME_FILES"); return p && *p ? String::utf8(p).path_join("game") : OS_Unix::get_executable_path(); }\n\tvirtual String get_resource_dir() const override;')
    os_file = apple / "os_apple_embedded.mm"
    replace(os_file, "String OS_AppleEmbedded::get_resource_dir() const {",
        'String OS_AppleEmbedded::get_resource_dir() const {\n\tconst char *p = getenv("HOLLOW_GAME_FILES");\n\tif (p && *p) return String::utf8(p);')

    pack_header = engine / "core/io/file_access_pack.h"
    pack_source = engine / "core/io/file_access_pack.cpp"
    replace(pack_header, "HashMap<PathMD5, PackedFile, PathMD5> files;",
        """HashMap<PathMD5, PackedFile, PathMD5> files;
	HashMap<String, String> hollow_folded_paths;
	bool hollow_fold_paths = false;
	HashMap<PathMD5, PackedFile, PathMD5>::Iterator hollow_find_path(const String &p_path, String *r_matched = nullptr) {
		auto exact = files.find(_get_simplified_path(p_path));
		if (exact || !hollow_fold_paths || !p_path.begins_with("res://")) {
			return exact;
		}
		const String *match = hollow_folded_paths.getptr(p_path.simplify_path().trim_prefix("res://").to_lower());
		if (!match || match->is_empty()) {
			return exact;
		}
		auto entry = files.find(_get_simplified_path(*match));
		if (entry && r_matched) {
			*r_matched = "res://" + *match;
		}
		return entry;
	}""")
    replace(pack_header, """int64_t PackedData::get_size(const String &p_path) {
	HashMap<PathMD5, PackedFile, PathMD5>::Iterator E = files.find(_get_simplified_path(p_path));""",
        """int64_t PackedData::get_size(const String &p_path) {
	auto E = hollow_find_path(p_path);""")
    replace(pack_header, """Ref<FileAccess> PackedData::try_open_path(const String &p_path, const Vector<uint8_t> &p_decryption_key) {
	HashMap<PathMD5, PackedFile, PathMD5>::Iterator E = files.find(_get_simplified_path(p_path));""",
        """Ref<FileAccess> PackedData::try_open_path(const String &p_path, const Vector<uint8_t> &p_decryption_key) {
	String matched = p_path;
	auto E = hollow_find_path(p_path, &matched);""")
    replace(pack_header, "return E->value.src->get_file(p_path, &E->value, p_decryption_key);",
        "return E->value.src->get_file(matched, &E->value, p_decryption_key);")
    replace(pack_header, "return files.has(_get_simplified_path(p_path));", "return bool(hollow_find_path(p_path));")
    replace(pack_source, '#include "file_access_pack.h"', '#include "file_access_pack.h"\n#include <cstdlib>')
    replace(pack_source, "PackedData::PackedData() {", """PackedData::PackedData() {
	const char *case_option = getenv("HOLLOW_IGNORE_PACK_PATH_CASE");
	hollow_fold_paths = case_option && case_option[0] == '1';""")
    replace(pack_source, """		files[pmd5] = pf;
		delta_patches[pmd5].clear();""", """		files[pmd5] = pf;
		delta_patches[pmd5].clear();
		if (hollow_fold_paths && !p_bundle) {
			const String folded = simplified_path.to_lower();
			String *prior = hollow_folded_paths.getptr(folded);
			if (!prior && hollow_folded_paths.size() < 250000) {
				hollow_folded_paths.insert(folded, simplified_path);
			} else if (prior && *prior != simplified_path) {
				// Windows-style matching cannot choose between two assets.
				*prior = String();
			}
		}""")
