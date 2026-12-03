extends Node

var money = 12
var health = 85.5
var player_flag = false
var player_name = "Test"
var stats = {"wallet": {"money": 40}, "levels": [1, 2, 3], 9223372036854775807: 9}
var stats_resource
var tools
var checks = 0
var typed_codes = []
var search_fixture = []
var search_dictionary = {}
var bool_fixture = []

func _input(event):
    if event is InputEventKey and event.pressed:
        typed_codes.append(event.unicode)

func _ready():
    call_deferred("run_checks")

func check(condition, message):
    if not condition:
        push_error("PLAYER_TOOLS_PROOF FAIL: " + message)
        get_tree().quit(1)
        assert(condition, message)
    checks += 1

func target(suffix):
    var result = tools.request({"action": "scan", "search": suffix})
    check(result.ok, "scan succeeds")
    for row in result.rows:
        if row.label.ends_with(suffix): return row
    check(false, "stat found: " + suffix)
    return {}

func edit(suffix, value):
    var row = target(suffix)
    var result = tools.request({"action": "edit", "target": row, "value": value})
    check(result.ok, "edit succeeds: " + suffix)
    return row

func run_checks():
    tools = ClassDB.call("instantiate", "PlayerTools")
    check(tools != null, "native tools class exists in release template")
    var performance = tools.request({"action": "status"})
    check(performance.ok and performance.fps >= 0 and performance.frameMs >= 0, "performance HUD has numeric FPS and frame interval")
    check(performance.processMs >= 0 and performance.physicsMs >= 0 and performance.engineMemoryBytes >= 0, "performance monitors return nonnegative runtime measurements")
    var was_muted = performance.muted
    var playback = tools.request({"action":"options","speed":1.5,"muted":true})
    check(playback.ok and playback.speed == 1.5 and playback.muted, "playback options apply game speed and master bus mute")
    playback = tools.request({"action":"options","speed":performance.speed,"muted":was_muted})
    check(playback.ok and playback.speed == performance.speed and playback.muted == was_muted, "playback options restore previous speed and mute state")
    check((performance.fps == 0 and performance.frameMs == 0) or abs(performance.fps * performance.frameMs - 1000.0) < 0.01, "frame interval is consistent with observed FPS")
    stats_resource = load("res://Stats.gd").new()
    edit(".money", "999")
    check(money == 999, "script integer changed")
    check(tools.request({"action": "undo"}).ok, "undo succeeds")
    check(money == 12, "undo restored integer")
    edit(".health", "123.75")
    check(health == 123.75, "floating stat changed")
    edit(".player_flag", "true")
    check(player_flag == true, "boolean changed")
    edit(".player_name", "Changed")
    check(player_name == "Changed", "short text changed")
    edit(".stats.wallet.money", "888")
    check(stats.wallet.money == 888, "nested dictionary updated")
    edit(".stats.levels[1]", "42")
    check(stats.levels[1] == 42, "array value updated")
    edit(".stats.9223372036854775807", "77")
    check(stats[9223372036854775807] == 77, "64-bit dictionary key preserved")
    var resource_target = edit(".stats_resource.money", "321")
    check(stats_resource.money == 321, "resource instance ID preserved")
    var row = target(".money")
    check(not tools.request({"action": "edit", "target": row, "value": "9999999999999999999999999999999"}).ok, "overflow rejected")
    check(not tools.request({"action": "edit", "target": row, "value": "abc"}).ok, "invalid integer rejected")
    var health_target = target(".health")
    check(not tools.request({"action": "edit", "target": health_target, "value": "nan"}).ok, "non-finite stat rejected")
    var expression = tools.request({"action": "evaluate", "code": "get_node('ToolsProof').money + 1"})
    check(expression.ok and expression.message == "13", "expression reads real scene state")
    check(not tools.request({"action": "evaluate", "code": "(("}).ok, "invalid expression reported")
    check(not get_tree().paused, "scene starts unpaused")
    check(tools.request({"action": "pause", "enabled": true}).ok and get_tree().paused, "tools pause scene")
    tools.request({"action": "pause", "enabled": false})
    check(not get_tree().paused, "pause restored")
    get_tree().paused = true
    tools.request({"action": "pause", "enabled": true})
    tools.request({"action": "pause", "enabled": false})
    check(get_tree().paused, "original game pause preserved")
    get_tree().paused = false
    check(tools.request({"action": "playback_pause", "enabled": true}).playbackPaused and get_tree().paused, "quick pause stops the active tree")
    tools.request({"action": "pause", "enabled": true})
    tools.request({"action": "pause", "enabled": false})
    check(tools.request({"action": "status"}).playbackPaused and get_tree().paused, "closing game tools preserves quick pause")
    tools.request({"action": "pause", "enabled": true})
    check(not tools.request({"action": "playback_pause", "enabled": false}).playbackPaused and get_tree().paused, "resuming quick pause preserves tools pause")
    tools.request({"action": "pause", "enabled": false})
    check(not get_tree().paused, "last pause owner restores gameplay")
    var gone = load("res://Gone.gd").new()
    gone.name = "Gone"
    add_child(gone)
    var stale = target("Gone.money")
    gone.free()
    check(not tools.request({"action": "edit", "target": stale, "value": "100"}).ok, "freed object rejected")
    edit(".money", "777")
    money = 778
    check(not tools.request({"action": "undo"}).ok, "undo does not overwrite later game changes")
    var changed_type = target(".money")
    money = "different type"
    check(not tools.request({"action": "edit", "target": changed_type, "value": "100"}).ok, "changed property type rejected")
    money = 778
    var wire = JSON.parse_string(tools.transport(JSON.stringify({"action": "scan", "search": "stats_resource.money"})))
    check(wire.ok and wire.rows.size() == 1, "JSON transport reads live resources")
    var wire_edit = JSON.parse_string(tools.transport(JSON.stringify({"action": "edit", "target": wire.rows[0], "value": "9223372036854775807"})))
    check(wire_edit.ok and stats_resource.money == 9223372036854775807, "JSON transport preserves 64-bit object IDs and values")
    var wire_undo = JSON.parse_string(tools.transport(JSON.stringify({"action": "undo"})))
    check(wire_undo.ok and stats_resource.money == 321, "JSON session undo persists between requests")
    money = 50
    var candidates = tools.request({"action": "find_numbers", "comparison": "exact", "value": "50"})
    check(candidates.ok and candidates.rows.size() == 1, "numeric search finds live exact value")
    money = 51
    candidates = tools.request({"action": "refine_numbers", "comparison": "increased"})
    check(candidates.rows.size() == 1 and candidates.rows[0].value == "51", "numeric search narrows by increase")
    check(tools.request({"action": "freeze", "target": candidates.rows[0], "value": "60"}).ok, "freeze initial edit succeeds")
    check(tools.request({"action":"read","target":candidates.rows[0]}).rows[0].frozen, "live reads report an active freeze")
    check(tools.request({"action":"scan","search":candidates.rows[0].label}).rows[0].frozen, "stat scans identify frozen variables")
    var active_freezes = tools.request({"action":"freezes"})
    check(active_freezes.ok and active_freezes.rows.size() == 1 and active_freezes.rows[0].value == "60", "active freeze list reports the held value")
    money = 1
    tools.request({"action": "tick"})
    check(money == 60, "freeze tick restores desired value")
    check(tools.request({"action":"freeze","target":candidates.rows[0],"value":"70"}).ok, "existing freeze accepts an edited pin value")
    money = 3
    tools.request({"action":"tick"})
    check(money == 70, "updated freeze replaces the old pinned value")
    var reused_freeze_slot = true
    for _i in range(25):
        if not tools.request({"action":"freeze","target":candidates.rows[0],"value":"70"}).ok:
            reused_freeze_slot = false
    check(reused_freeze_slot, "editing a pinned freeze reuses its slot instead of hitting the 20-freeze limit")
    var rescanned_target = tools.request({"action":"scan","search":candidates.rows[0].label}).rows[0]
    check(tools.request({"action":"freeze","target":rescanned_target,"value":"70"}).ok and tools.request({"action":"freezes"}).rows.size() == 1, "fresh scan freeze reuses the existing slot on both engines")
    check(tools.request({"action":"unfreeze","target":rescanned_target}).ok and tools.request({"action":"freezes"}).rows.size() == 0, "individual unfreeze resolves a fresh scan's path")
    money = 4
    tools.request({"action":"tick"})
    check(money == 4 and not tools.request({"action":"read","target":candidates.rows[0]}).rows[0].frozen, "released variable no longer reports frozen or receives writes")
    tools.request({"action":"freeze","target":candidates.rows[0],"value":"70"})
    money = "type changed"
    check(tools.request({"action":"freezes"}).rows.size() == 0, "stale freezes disappear when the variable changes type")
    tools.request({"action": "clear_freezes"})
    money = 2
    tools.request({"action": "tick"})
    check(money == 2, "cleared freeze stops writing")
    player_flag = false
    var boolean_search = tools.request({"action":"find_numbers","kind":"bool","comparison":"exact","value":"false","search":"player_flag"})
    check(boolean_search.ok and boolean_search.rows.size() == 1 and boolean_search.rows[0].type == "bool", "boolean search matches false and a variable-name filter")
    player_flag = true
    boolean_search = tools.request({"action":"refine_numbers","kind":"bool","comparison":"changed","search":"PLAYER_FLAG"})
    check(boolean_search.ok and boolean_search.rows.size() == 1 and boolean_search.rows[0].value == "true", "boolean search narrows changed values with case-insensitive names")
    check(tools.request({"action":"edit","target":boolean_search.rows[0],"value":"false"}).ok and player_flag == false, "boolean search results can be edited")
    boolean_search = tools.request({"action":"refine_numbers","kind":"bool","comparison":"unchanged"})
    check(boolean_search.rows.size() == 0, "boolean unchanged comparison drops edited values")
    check(not tools.request({"action":"find_numbers","kind":"bool","comparison":"increased"}).ok, "boolean search rejects numeric-only comparisons")
    money = 55
    var named_numbers = tools.request({"action":"find_numbers","comparison":"any","search":"money"})
    var names_match = named_numbers.rows.size() > 0
    for match_row in named_numbers.rows:
        names_match = names_match and match_row.label.to_lower().find("money") >= 0
    check(names_match, "numeric search applies variable names before the candidate limit")
    named_numbers = tools.request({"action":"refine_numbers","comparison":"any","search":"stats_resource.money"})
    check(named_numbers.rows.size() == 1 and named_numbers.rows[0].label.find("stats_resource.money") >= 0, "existing numeric candidates can be narrowed by variable path")
    check(not tools.request({"action":"find_numbers","comparison":"exact","value":"not a number"}).ok, "invalid numeric exact searches are refused")
    var monitor_target = target(".player_flag")
    var monitored = tools.request({"action":"read","target":monitor_target})
    check(monitored.ok and monitored.rows[0].value == "false", "pinned monitor reads booleans without editing them")
    player_flag = true
    monitored = tools.request({"action":"read","target":monitor_target})
    check(monitored.ok and monitored.rows[0].value == "true", "cached pinned target returns the current live value")
    var fps_property = "max_fps" if Engine.get_version_info().major >= 4 else "target_fps"
    var previous_fps = Engine.get(fps_property)
    check(tools.request({"action": "options", "fps": 30}).ok and Engine.get(fps_property) == 30, "frame cap changes actual engine setting")
    tools.request({"action": "options", "fps": 0})
    check(Engine.get(fps_property) == previous_fps, "default restores original game cap")
    check(tools.request({"action": "options", "speed": 0.5}).ok and Engine.time_scale == 0.5, "speed changes actual engine time scale")
    tools.request({"action": "options", "speed": 1.0})
    check(not tools.request({"action": "options", "speed": 0.0}).ok, "unsafe speed rejected")
    check(tools.request({"action": "input", "kind": "axis", "axis": 0, "value": 0.4}).ok, "analog event accepted")
    Input.flush_buffered_events()
    var devices = Input.get_connected_joypads()
    var device = devices[devices.size() - 1]
    check(abs(Input.get_joy_axis(device, 0) - 0.4) < 0.01, "game receives intermediate analog strength")
    check(tools.request({"action": "input", "kind": "button", "button": 0, "pressed": true}).ok, "virtual controller button accepted")
    Input.flush_buffered_events()
    check(Input.is_joy_button_pressed(device, 0), "game receives virtual controller button")
    tools.request({"action": "release_input"})
    Input.flush_buffered_events()
    check(Input.get_joy_axis(device, 0) == 0 and not Input.is_joy_button_pressed(device, 0), "focus release clears analog and gamepad holds")
    check(not tools.request({"action": "input", "kind": "axis", "axis": 99, "value": 0}).ok, "invalid axis refused")
    check(tools.request({"action":"input","kind":"button","button":0,"pressed":true,"device":0}).ok,"remapped controller targets player one")
    Input.flush_buffered_events()
    check(Input.is_joy_button_pressed(0,0),"player-one games receive remapped gamepad button")
    tools.request({"action":"input","kind":"button","button":0,"pressed":false,"device":0})
    Input.flush_buffered_events()
    check(not Input.is_joy_button_pressed(0,0),"player-one remapping releases the button")
    check(not tools.request({"action":"input","kind":"button","button":0,"pressed":true,"device":99}).ok,"invalid output player refused")
    check(tools.request({"action": "input", "kind": "text", "text": "Aé🙂"}).ok, "Unicode text events accepted")
    Input.flush_buffered_events()
    check(typed_codes.size() >= 3 and typed_codes[typed_codes.size() - 3] == 65 and typed_codes[typed_codes.size() - 2] == 233 and typed_codes[typed_codes.size() - 1] == 128578, "scene receives full Unicode text key events")
    var objects = tools.request({"action": "objects"})
    check(objects.ok and objects.rows.size() >= 2, "browser lists real scene objects")
    # Read-only refresh and separate panels must not move the comparison baseline.
    money = 80
    var persistent = complete_search({"action":"find_numbers","kind":"number","comparison":"exact","value":"80","search":"ToolsProof.money"})
    check(persistent.candidateCount == 1, "combined name/type/value search")
    money = 81
    var refreshed = tools.request({"action":"search_results"})
    check(refreshed.rows[0].value == "81" and refreshed.rows[0].previous == "80" and refreshed.searchSteps == 0, "refresh retains comparison baseline")
    tools.request({"action":"scene_tree"})
    complete_activity({"action":"capture_activity"})
    persistent = complete_search({"action":"refine_numbers","kind":"any","comparison":"changed","search":"MONEY"})
    check(persistent.candidateCount == 1 and persistent.rows[0].value == "81", "other panels never consume changed search")
    var restored = tools.request({"action":"undo_search"})
    check(restored.candidateCount == 1 and restored.rows[0].previous == "80" and restored.searchSteps == 0, "undo restores previous candidate baseline")
    check(not tools.request({"action":"find_numbers","kind":"number","comparison":"exact","value":"bad"}).ok and tools.request({"action":"search_results"}).candidateCount == 1, "invalid search preserves existing candidates")
    player_flag = false
    var any_search = complete_search({"action":"find_numbers","kind":"any","comparison":"any","search":"player_"})
    check(any_search.candidateCount == 2, "one search includes booleans and text together")
    player_flag = true
    any_search = complete_search({"action":"refine_numbers","kind":"bool","comparison":"changed","search":"flag"})
    check(any_search.candidateCount == 1 and any_search.rows[0].value == "true", "name type and changed filters combine")
    var text_search = complete_search({"action":"find_numbers","kind":"string","comparison":"exact","value":player_name,"search":"player_name"})
    check(text_search.candidateCount == 1, "text exact search")
    var text_before = player_name
    player_name = "New screen"
    text_search = complete_search({"action":"refine_numbers","kind":"string","comparison":"changed"})
    check(text_search.candidateCount == 1 and text_search.rows[0].value == player_name, "text changed search")
    var activity = complete_activity({"action":"compare_activity"})
    check(activity.ok and activity.changedCount >= 2, "scene change snapshot catches boolean and text changes independently")
    var scene = tools.request({"action":"scene_tree","search":"ToolsProof"})
    check(scene.ok and scene.nodes.size() >= 1 and scene.currentScene.scriptPath.ends_with("Main.gd"), "scene inspector reports actual script and scene paths")
    var button = Button.new()
    button.name = "InspectButton"
    add_child(button)
    button.connect("pressed", Callable(self, "test_signal"))
    var detail = tools.request({"action":"scene_node","object":str(button.get_instance_id())})
    var has_connection = false
    for connection in detail.actions:
        has_connection = has_connection or (connection.signal == "pressed" and connection.method == "test_signal" and connection.targetObject == str(get_instance_id()))
    check(detail.ok and has_connection, "scene inspector resolves real connected signal targets")
    var scoped = complete_search({"action":"find_numbers","kind":"any","comparison":"any","scope":str(button.get_instance_id())})
    check(scoped.candidateCount == 0, "node scoped search excludes other nodes and globals")
    check(not tools.request({"action":"refine_numbers","scope":""}).ok, "scope change requires explicit new search")
    button.free()
    # More than twenty pages, and beyond both previous array/candidate limits.
    for i in range(2505): search_fixture.append(i)
    var full_activity = complete_activity({"action":"capture_activity", "search":"search_fixture"})
    check(full_activity.snapshotCount == 2505 and not full_activity.truncated, "scene snapshot captures beyond 2000 values")
    for i in range(2505): search_fixture[i] += 1
    full_activity = complete_activity({"action":"compare_activity"})
    check(full_activity.changedCount == 2505 and full_activity.pageCount == 26, "all scene changes are paginated")
    var activity_last = tools.request({"action":"activity_results", "page":25})
    check(activity_last.rows.size() == 5 and activity_last.rows[4].previous == "2504" and activity_last.rows[4].value == "2505", "last scene change page retains original baseline and live value")
    search_fixture[2504] = 2504
    full_activity = complete_activity({"action":"compare_activity"})
    check(full_activity.changedCount == 2504, "repeated comparisons retain capture baseline rather than previous comparison")
    tools.request({"action":"clear_activity"})
    check(not tools.request({"action":"compare_activity"}).ok, "clearing scene snapshot releases it")
    for i in range(2505): search_fixture[i] = i
    var large_root = Node.new()
    large_root.name = "LargeSceneFixture"
    add_child(large_root)
    for i in range(1205):
        var child = Node.new(); child.name = "PageNode" + str(i); large_root.add_child(child)
    var scene_pages = tools.request({"action":"scene_tree", "search":"PageNode", "visibleOnly":false})
    while scene_pages.searching: scene_pages = tools.request({"action":"continue_scene"})
    check(scene_pages.candidateCount == 1205 and scene_pages.pageCount == 13 and not scene_pages.truncated, "scene tree visits nodes beyond old 600-node ceiling")
    var scene_last = tools.request({"action":"scene_tree", "refresh":false, "page":12})
    check(scene_last.nodes.size() == 5 and scene_last.nodes[4].name == "PageNode1204", "scene object last page is accessible")
    large_root.free()
    var pending = tools.request({"action":"find_numbers","kind":"number","comparison":"any","search":"search_fixture"})
    check(pending.ok and pending.searching, "large search yields instead of blocking for whole traversal")
    check(not tools.request({"action":"find_numbers","comparison":"any"}).ok, "concurrent discovery is refused without corrupting current work")
    tools.request({"action":"cancel_search"})
    check(tools.request({"action":"search_results"}).candidateCount == 0, "cancel keeps previous completed scoped search")
    var paged = complete_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_fixture"})
    check(paged.candidateCount == 2505 and paged.pageCount == 26 and not paged.truncated, "search retains every candidate beyond old 150 and 2000 limits")
    var first_label = paged.rows[0].label
    var second_page = tools.request({"action":"search_results","page":1})
    check(second_page.rows.size() == 100 and second_page.rows[0].label != first_label, "pages expose distinct candidates without truncating pool")
    var last_page = tools.request({"action":"search_results","page":999})
    check(last_page.page == 25 and last_page.rows.size() == 5, "page bounds clamp safely")
    search_fixture[2000] = -10
    paged = complete_search({"action":"refine_numbers","kind":"number","comparison":"decreased","search":"search_fixture"})
    check(paged.candidateCount == 1 and paged.rows[0].label.ends_with("[2000]"), "narrowing checks offscreen candidates across all pages")
    var undone = tools.request({"action":"undo_search"})
    check(undone.candidateCount == 2505 and undone.searchSteps == 0, "undo restores complete paged candidate pool")
    search_fixture.clear()
    var wire_start = wire_request({"action":"find_numbers","kind":"bool","comparison":"any","search":"player_flag"})
    while wire_start.searching: wire_start = wire_request({"action":"continue_search"})
    player_flag = false
    var wire_refresh = wire_request({"action":"search_results"})
    check(wire_refresh.candidateCount == 1 and wire_refresh.rows[0].previous == "true" and wire_refresh.rows[0].value == "false", "JSON session survives separate requests with baseline intact")
    var wire_narrow = wire_request({"action":"refine_numbers","kind":"bool","comparison":"changed"})
    while wire_narrow.searching: wire_narrow = wire_request({"action":"continue_search"})
    check(wire_narrow.candidateCount == 1, "JSON session supports changed narrowing after read-only refresh")
    for i in range(200000): search_fixture.append(i)
    var old_wire = wire_request({"action":"search_results"})
    var preview = wire_request({"action":"find_numbers","kind":"number","comparison":"any","search":"ToolsProof.money"})
    check(preview.searching and preview.searchDiscovery and preview.rows.size() == 1 and preview.rows[0].label.ends_with(".money"), "named variable appears in the first batch before unrelated large arrays finish")
    var progress = wire_request({"action":"continue_search","progressOnly":true})
    check(progress.searching and not progress.has("rows"), "progress-only batches skip row resolution and JSON payloads")
    var money_before_preview = money
    check(wire_request({"action":"edit","target":preview.rows[0],"value":"1231"}).ok and money == 1231, "preview matches can be edited while discovery continues")
    var still_preview = wire_request({"action":"search_results"})
    check(still_preview.rows[0].previous == str(money_before_preview) and still_preview.rows[0].value == "1231", "preview reads retain their original comparison baseline")
    var cancelled_preview = wire_request({"action":"cancel_search"})
    check(cancelled_preview.candidateCount == old_wire.candidateCount and cancelled_preview.rows[0].label == old_wire.rows[0].label, "cancelling preview restores the previous completed pool")
    money = money_before_preview
    var named_timing = benchmark_search({"action":"find_numbers","kind":"number","comparison":"any","search":"ToolsProof.money"}, "named variable with unrelated 200000-entry array")
    check(named_timing.candidateCount == 1, "fast preview still finishes an exhaustive named search")
    var full_timing = benchmark_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_fixture"}, "200000 candidates through JSON transport")
    check(full_timing.candidateCount == 200000 and full_timing.pageCount == 2000 and not full_timing.truncated, "progress-only transport retains every candidate and all pages")
    check(full_timing.indexedLocations < 100 and full_timing.indexRecordsBytes < 20000000, "200000 entries share compact path records rather than full per-row dictionaries")
    var fresh_batch = wire_request({"action":"refine_numbers","kind":"number","comparison":"any"})
    search_fixture = search_fixture.duplicate()
    search_fixture[199000] = -3
    while fresh_batch.searching: fresh_batch = wire_request({"action":"continue_search","progressOnly":true})
    var late_page = wire_request({"action":"search_results","page":1990})
    check(late_page.rows[0].label.ends_with("[199000]") and late_page.rows[0].previous == "-3", "container cache expires between batches when the game replaces an array")
    search_fixture[199000] = -4
    var narrow_timing = benchmark_search({"action":"refine_numbers","kind":"number","comparison":"decreased"}, "narrow 200000 candidates through JSON transport")
    check(narrow_timing.candidateCount == 1 and narrow_timing.rows[0].label.ends_with("[199000]"), "optimized narrowing still checks offscreen candidates")
    search_fixture.clear()
    var undo_large = wire_request({"action":"undo_search"})
    check(undo_large.candidateCount == 200000, "large-pool undo restores all indexed candidates")
    for i in range(300): search_dictionary["entry_" + str(i)] = i
    search_dictionary[9223372036854775807] = 77
    search_dictionary[Vector2(1, 2)] = 4
    var dictionary_search = complete_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_dictionary"})
    check(dictionary_search.candidateCount == 301 and not dictionary_search.truncated, "dictionary continuation visits all keys beyond the chunk size and skips unsupported keys")
    var dictionary_last = tools.request({"action":"search_results","page":3})
    check(dictionary_last.rows[0].label.ends_with(".9223372036854775807"), "compact index preserves full-width integer dictionary keys")
    check(tools.request({"action":"edit","target":dictionary_last.rows[0],"value":"88"}).ok and search_dictionary[9223372036854775807] == 88, "indexed dictionary targets remain editable")
    search_dictionary.clear()
    for i in range(200000): search_dictionary["entry_" + str(i)] = i
    var dict_timing = benchmark_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_dictionary"}, "200000 dictionary entries through JSON transport")
    check(dict_timing.candidateCount == 200000 and not dict_timing.truncated, "large dictionary search covers all 200000 entries")
    check(dict_timing.indexedLocations < 100 and dict_timing.indexRecordsBytes < 20000000, "large dictionary entries also share compact paths and labels")
    search_dictionary["entry_199000"] = -1
    var dict_narrow = benchmark_search({"action":"refine_numbers","kind":"number","comparison":"decreased"}, "narrow 200000 dictionary entries through JSON transport")
    check(dict_narrow.candidateCount == 1 and dict_narrow.rows[0].label.ends_with(".entry_199000"), "large dictionary narrowing finds a late changed key")
    search_dictionary.clear()
    check(dict_narrow.searchTypes == ["number"], "pool type metadata describes actual matches")
    # Whole-game false searches must include large containers without a name filter.
    player_flag = false
    bool_fixture = [false, true, 0, 1, "false", "true", {"nested":false}]
    for i in range(200000): search_fixture.append(false)
    var all_false = benchmark_search({"action":"find_numbers","kind":"bool","comparison":"exact","value":"false"}, "whole game 200000 false booleans without a name filter")
    check(all_false.candidateCount == 200003 and not all_false.truncated and all_false.searchTypes == ["bool"], "whole-game false search finds scalar, nested and all 200000 array flags")
    var actual_false_rows = true
    for false_row in all_false.rows:
        actual_false_rows = actual_false_rows and false_row.type == "bool" and false_row.value.to_lower() == "false"
    check(actual_false_rows, "whole-game false results contain actual booleans")
    search_fixture[199000] = true
    var bool_changed = benchmark_search({"action":"refine_numbers","kind":"bool","comparison":"changed"}, "narrow 200003 booleans to a changed offscreen flag")
    check(bool_changed.candidateCount == 1 and bool_changed.rows[0].label.ends_with("[199000]") and bool_changed.rows[0].value.to_lower() == "true", "boolean narrowing checks every page and finds a late false-to-true change")
    var bool_undo = wire_request({"action":"undo_search"})
    check(bool_undo.candidateCount == 200003 and bool_undo.searchTypes == ["bool"], "undo restores the full boolean pool and type metadata")
    var bool_partial = wire_request({"action":"find_numbers","kind":"number","comparison":"any"})
    check(bool_partial.searching, "whole-game replacement search yields with a large boolean container")
    var bool_cancelled = wire_request({"action":"cancel_search"})
    check(bool_cancelled.candidateCount == 200003 and bool_cancelled.searchTypes == ["bool"], "cancelling replacement preserves boolean pool type metadata")
    search_fixture.clear()
    var nested_false = complete_search({"action":"find_numbers","kind":"bool","comparison":"exact","value":"FALSE","search":"bool_fixture"})
    check(nested_false.candidateCount == 2 and nested_false.searchTypes == ["bool"], "boolean false search includes nested flags and excludes zero and text false")
    var any_false = complete_search({"action":"find_numbers","kind":"any","comparison":"exact","value":"false","search":"bool_fixture"})
    check(any_false.candidateCount == 3 and any_false.searchTypes.has("bool") and any_false.searchTypes.has("string") and not any_false.searchTypes.has("number"), "Any exact false includes boolean and literal text but not numeric zero")
    var numeric_flags = complete_search({"action":"find_numbers","kind":"any","comparison":"exact","value":"0","search":"bool_fixture"})
    check(numeric_flags.candidateCount == 1 and numeric_flags.searchTypes == ["number"], "numeric zero flags remain discoverable with actual type metadata even for Any searches")
    var mixed_flags = complete_search({"action":"find_numbers","kind":"any","comparison":"any","search":"bool_fixture"})
    check(mixed_flags.candidateCount == 7 and mixed_flags.searchTypes.size() == 3, "mixed container advertises all candidate types")
    var narrowed_false = complete_search({"action":"refine_numbers","kind":"bool","comparison":"exact","value":"false"})
    check(narrowed_false.candidateCount == 2 and narrowed_false.searchTypes == ["bool"], "Boolean false narrowing works from a mixed candidate pool")
    var mixed_undo = tools.request({"action":"undo_search"})
    check(mixed_undo.candidateCount == 7 and mixed_undo.searchTypes.size() == 3, "undo restores mixed type availability")
    verify_extended_search()
    print("PLAYER_TOOLS_PROOF PASS checks=", checks)
    get_tree().quit()

func verify_extended_search():
    search_fixture.resize(300001)
    for i in range(search_fixture.size()):
        search_fixture[i] = 0
    var standard = benchmark_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_fixture"}, "standard coverage reports a capped broad baseline")
    check(standard.candidateCount == 250000 and standard.truncated and standard.scanLimitReason.find("250,000") >= 0, "standard scan reports the actual match cutoff")
    var extended = benchmark_search({"action":"find_numbers","kind":"number","comparison":"any","search":"search_fixture","extended":true}, "extended coverage keeps 300001 values")
    check(extended.candidateCount == 300001 and extended.searchExtended and not extended.truncated, "extended coverage retains candidates beyond 250000")
    var snapshot = complete_activity({"action":"capture_activity","search":"search_fixture","extended":true})
    check(snapshot.snapshotCount == 300001 and not snapshot.truncated, "scene snapshot uses the extended coverage too")
    search_fixture[300000] = 17
    search_fixture[299999] = null
    var narrowed = benchmark_search({"action":"refine_numbers","kind":"number","comparison":"changed"}, "changed value past 250000")
    check(narrowed.candidateCount == 1 and narrowed.rows[0].label.ends_with("[300000]"), "narrowing finds a change past the former cutoff")
    check(narrowed.searchExtended and narrowed.unavailableCount == 1 and not narrowed.truncated, "refinements retain coverage and report unavailable values across all pages")
    var comparison = complete_activity({"action":"compare_activity"})
    check(comparison.changedCount == 1 and comparison.staleCount == 1 and comparison.rows[0].value == "17", "scene comparison sees the same late change and stale candidate")
    tools.request({"action":"clear_activity"})
    tools.request({"action":"reset_search"})
    search_fixture.clear()
    var leaf = {"deep_counter":12}
    var branch = leaf
    for i in range(12):
        branch = {"branch":branch}
    search_dictionary = branch
    var shallow = complete_search({"action":"find_numbers","kind":"number","comparison":"any","search":"deep_counter"})
    check(shallow.candidateCount == 0 and shallow.truncated and shallow.scanLimitReason.find("nested") >= 0, "standard scan reports a depth omission")
    var deep = complete_search({"action":"find_numbers","kind":"number","comparison":"any","search":"deep_counter","extended":true})
    check(deep.candidateCount == 1 and deep.rows[0].path.size() > 8 and not deep.truncated, "extended scan resolves a deeply nested field")
    leaf["deep_counter"] = 13
    deep = complete_search({"action":"refine_numbers","kind":"number","comparison":"increased"})
    check(deep.candidateCount == 1 and deep.rows[0].value == "13", "deep fields remain readable and comparable")
    var edited = tools.request({"action":"edit","target":deep.rows[0],"value":"14"})
    var refreshed = tools.request({"action":"read","target":deep.rows[0]})
    check(edited.ok and refreshed.ok and refreshed.rows[0].value == "14", "deep targets can be edited and read")

func complete_search(command):
    var reply = tools.request(command)
    var batches = 0
    while reply.ok and reply.get("searching", false) and batches < 2000:
        reply = tools.request({"action":"continue_search"})
        batches += 1
    check(reply.ok and not reply.get("searching", false), "batched search completes")
    return reply

func complete_activity(command):
    var reply = tools.request(command)
    var batches = 0
    while reply.ok and reply.get("searching", false) and batches < 3000:
        reply = tools.request({"action":"continue_activity"})
        batches += 1
    check(reply.ok and not reply.get("searching", false), "scene activity job completes in bounded batches")
    return reply

func wire_request(command):
    return JSON.parse_string(tools.transport(JSON.stringify(command)))

func test_signal():
    pass

func benchmark_search(command, label):
    var began = Time.get_ticks_usec()
    var reply = wire_request(command)
    var first_us = Time.get_ticks_usec() - began
    var batches = 1
    while reply.ok and reply.get("searching", false) and batches < 2000:
        reply = wire_request({"action":"continue_search","progressOnly":true})
        batches += 1
    check(reply.ok and not reply.get("searching", false), "benchmark search completes")
    print("PLAYER_SEARCH_TIMING " + JSON.stringify({"case":label,"native_ms":float(Time.get_ticks_usec() - began) / 1000.0,"first_batch_ms":float(first_us) / 1000.0,"batches":batches,"examined":reply.examined,"indexed_locations":reply.indexedLocations,"index_records_bytes":reply.indexRecordsBytes,"old_timer_wait_floor_ms":(batches - 1) * 200}))
    return reply
