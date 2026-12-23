#pragma once
#include "core/version.h"
#if VERSION_MAJOR >= 4
#include "core/object/ref_counted.h"
#include "core/object/class_db.h"
#define PlayerToolsBase RefCounted
#else
#include "core/reference.h"
#include "core/class_db.h"
#define PlayerToolsBase Reference
#endif
#include "scene/main/node.h"
#include "scene/main/scene_tree.h"
#include <set>

// Built into both engines. Only JSON crosses the native adapter boundary.
// All requests run synchronously on the engine/UI main thread.
class PlayerTools : public PlayerToolsBase {
    GDCLASS(PlayerTools, PlayerToolsBase);
    struct Change { Dictionary target; Variant before; Variant after; };
    Vector<Change> history;
    Array frozen;
    struct IndexedLocation {
        uint64_t owner = 0;
        Array path;
        String label, lower_label;
    };
    enum IndexedStep { COMPLETE_PATH, ARRAY_ELEMENT, DICTIONARY_ELEMENT, INTEGER_KEY };
    struct IndexedValue {
        int location = 0;
        IndexedStep step = COMPLETE_PATH;
        Variant key, before;
    };
    struct SearchSnapshot {
        Vector<IndexedValue> candidates;
        String filter, kind;
        int steps = 0;
        int types = 0;
        int unavailable = 0;
    };
    enum ScanLimit {
        MATCH_LIMIT = 1 << 0,
        VISIT_LIMIT = 1 << 1,
        PATH_LIMIT = 1 << 2,
        QUEUE_LIMIT = 1 << 3,
        CONTAINER_CHANGED = 1 << 4,
    };
    static constexpr int STANDARD_MATCHES = 250000;
    static constexpr int EXTENDED_MATCHES = 1000000;
    static constexpr int STANDARD_PATH = 8;
    static constexpr int EXTENDED_PATH = 24;
    static constexpr int MAX_PENDING_TASKS = 50000;
    Vector<IndexedValue> number_candidates, working_candidates;
    Vector<IndexedLocation> candidate_locations, working_locations;
    bool numeric_only = false;
    bool boolean_only = false;
    bool string_only = false;
    String candidate_kind = "number";
    String candidate_filter;
    String candidate_scope;
    bool search_started = false;
    bool candidate_extended = false, working_extended = false;
    int candidate_limits = 0, working_limits = 0;
    int candidate_unavailable = 0, working_unavailable = 0;
    int search_steps = 0;
    Vector<SearchSnapshot> search_history;
    Ref<PlayerTools> activity_index;
    Vector<int> activity_changes, activity_working_changes;
    int activity_cursor = 0, activity_stale = 0, activity_page = 0;
    bool activity_comparing = false;
    String scene_query;
    bool scene_visible_only = true;
    Array scene_pending, scene_matches;
    int scene_cursor = 0, scene_page = 0;
    bool scene_scanning = false, scene_limited = false;
    bool activity_ready = false;
    int max_rows = 150;
    bool search_busy = false;
    bool search_discovery = false;
    int working_index = 0;
    int working_examined = 0;
    int result_page = 0;
    String working_kind, working_filter, working_scope, working_expected, working_comparison;
    int working_type_mask = 0;
    int working_present_types = 0, candidate_present_types = 0;
    bool working_name_spans = false, expected_int_valid = false, expected_float_valid = false;
    int64_t expected_int = 0;
    double expected_float = 0;
    Array discovery_tasks;
    std::set<uint64_t> discovery_seen;
    int virtual_pad = -1;
    int original_fps = -1;
    double initial_master_db = 0.0;
    bool launcher_volume_set = false;
    bool owns_tools_pause = false;
    bool owns_playback_pause = false;
    bool previous_pause = false;
    uint64_t paused_tree = 0;
    Array rows;
    String filter;
    int visited = 0;
    int examined = 0;
    bool truncated = false;
    std::set<uint64_t> seen;

    void scan_object(Object *object, const String &label, int depth);
    void scan_value(Object *owner, const Variant &value, const Array &path, const String &label, int depth);
    bool resolve(const Dictionary &target, Object *&owner, Array &path, Variant &value, String &error);
    bool resolve_path(uint64_t id, const Array &path, Object *&owner, Variant &value, String &error);
    bool indexed_value(const IndexedValue &candidate, const Vector<IndexedLocation> &locations, Variant &value, int *cached_location = nullptr, Variant *cached_value = nullptr);
    String indexed_label(const IndexedValue &candidate, const Vector<IndexedLocation> &locations) const;
    bool indexed_match(const IndexedValue &candidate, const Variant &value) const;
    void collect_indexed(const IndexedValue &candidate, const Variant &value);
    static String scan_limit_message(int limits, bool extended);
    bool write(Object *owner, const Array &path, int index, Variant &value, const Variant &replacement);
    Dictionary scan(const String &search, const String &scope = "");
    Dictionary edit(const Dictionary &request, bool record = true);
    Dictionary undo();
    Dictionary pause(bool enabled, bool playback);
    Dictionary evaluate(const String &code);
    Dictionary input(const Dictionary &command);
    Dictionary options(const Dictionary &command);
    Dictionary find_numbers(const Dictionary &command);
    Dictionary search_results(bool include_rows = true);
    Dictionary continue_search(bool progress_only = false);
    Dictionary inspect_scene(const Dictionary &command);
    Dictionary scene_changes(const Dictionary &command);
    bool is_frozen(const Dictionary &target) const;
    static Dictionary failure(const String &message);
    static SceneTree *tree();

protected:
    static void _bind_methods();

public:
    Dictionary request(const Dictionary &command);
    String transport(const String &json) { return dispatch_json(json); }
    static String dispatch_json(const String &json);
};
