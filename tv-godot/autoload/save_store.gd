extends Node
## Atomic JSON persistence for leaderboards and pure-integer lifetime statistics.

const DEFAULT_SAVE_PATH: String = "user://save.json"
const MAX_LEADERBOARD_ENTRIES: int = 20

var _save_path: String = DEFAULT_SAVE_PATH
var _data: Dictionary = {}


func _ready() -> void:
	var cli_path: String = _parse_save_path_arg()
	if not cli_path.is_empty():
		_save_path = cli_path
	load_data()


func set_save_path(path: String, reload: bool = true) -> void:
	if path.is_empty():
		_save_path = DEFAULT_SAVE_PATH
	else:
		_save_path = path
	if reload:
		load_data()


func get_save_path() -> String:
	return _save_path


func load_data() -> void:
	_data = _default_data()
	var abs_path: String = ProjectSettings.globalize_path(_save_path)
	if not FileAccess.file_exists(abs_path):
		return
	var file: FileAccess = FileAccess.open(abs_path, FileAccess.READ)
	if file == null:
		return
	var raw: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(raw) != OK or typeof(json.data) != TYPE_DICTIONARY:
		_data = _default_data()
		return
	_merge_validated(json.data as Dictionary)


func save_data() -> Error:
	var abs_path: String = ProjectSettings.globalize_path(_save_path)
	var tmp_path: String = abs_path + ".tmp"
	var dir_path: String = abs_path.get_base_dir()
	if not dir_path.is_empty():
		DirAccess.make_dir_recursive_absolute(dir_path)
	var file: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(_data, "\t"))
	file.flush()
	file.close()
	var rename_err: Error = DirAccess.rename_absolute(tmp_path, abs_path)
	if rename_err != OK:
		return rename_err
	return OK


func record_operation_result(
	score: int,
	stage: int,
	accuracy_pct: int,
	players_count: int,
	boss_defeated: bool = false
) -> void:
	var clean_score: int = maxi(0, score)
	var entry: Dictionary = {
		"score": clean_score,
		"stage": maxi(1, stage),
		"accuracy_pct": clampi(accuracy_pct, 0, 100),
		"players": clampi(players_count, 1, 4),
		"ts": int(Time.get_unix_time_from_system()),
	}
	var board: Array = _data["operation_leaderboard"]
	board.append(entry)
	board.sort_custom(_sort_desc_by_score)
	if board.size() > MAX_LEADERBOARD_ENTRIES:
		board.resize(MAX_LEADERBOARD_ENTRIES)

	var stats: Dictionary = _data["lifetime_stats"]
	stats["games_played"] = int(stats["games_played"]) + 1
	stats["total_score"] = int(stats["total_score"]) + clean_score
	stats["best_operation_score"] = maxi(int(stats["best_operation_score"]), clean_score)
	if boss_defeated:
		stats["bosses_defeated"] = int(stats["bosses_defeated"]) + 1
	save_data()


func record_blitz_result(
	score: int,
	winner_id: String,
	accuracy_pct: int,
	players_count: int
) -> void:
	var clean_score: int = maxi(0, score)
	var entry: Dictionary = {
		"score": clean_score,
		"winner": winner_id,
		"accuracy_pct": clampi(accuracy_pct, 0, 100),
		"players": clampi(players_count, 1, 4),
		"ts": int(Time.get_unix_time_from_system()),
	}
	var board: Array = _data["blitz_leaderboard"]
	board.append(entry)
	board.sort_custom(_sort_desc_by_score)
	if board.size() > MAX_LEADERBOARD_ENTRIES:
		board.resize(MAX_LEADERBOARD_ENTRIES)

	var stats: Dictionary = _data["lifetime_stats"]
	stats["games_played"] = int(stats["games_played"]) + 1
	stats["total_score"] = int(stats["total_score"]) + clean_score
	stats["best_blitz_score"] = maxi(int(stats["best_blitz_score"]), clean_score)
	save_data()


func record_player_shots(shots_fired: int, shots_hit: int, crit_hits: int) -> void:
	var stats: Dictionary = _data["lifetime_stats"]
	stats["total_shots_fired"] = int(stats["total_shots_fired"]) + maxi(0, shots_fired)
	stats["total_shots_hit"] = int(stats["total_shots_hit"]) + maxi(0, shots_hit)
	stats["total_crit_hits"] = int(stats["total_crit_hits"]) + maxi(0, crit_hits)
	save_data()


func get_operation_leaderboard() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item: Variant in _data.get("operation_leaderboard", []):
		if typeof(item) == TYPE_DICTIONARY:
			out.append((item as Dictionary).duplicate(true))
	return out


func get_blitz_leaderboard() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item: Variant in _data.get("blitz_leaderboard", []):
		if typeof(item) == TYPE_DICTIONARY:
			out.append((item as Dictionary).duplicate(true))
	return out


func get_lifetime_stats() -> Dictionary:
	return (_data.get("lifetime_stats", {}) as Dictionary).duplicate(true)


func reset_all() -> void:
	_data = _default_data()
	save_data()


func _default_data() -> Dictionary:
	return {
		"version": 3,
		"operation_leaderboard": [],
		"blitz_leaderboard": [],
		"lifetime_stats": {
			"games_played": 0,
			"total_score": 0,
			"total_shots_fired": 0,
			"total_shots_hit": 0,
			"total_crit_hits": 0,
			"best_operation_score": 0,
			"best_blitz_score": 0,
			"bosses_defeated": 0,
		},
	}


func _merge_validated(loaded: Dictionary) -> void:
	var op_raw: Variant = loaded.get("operation_leaderboard", [])
	if typeof(op_raw) == TYPE_ARRAY:
		var clean_op: Array = []
		for item: Variant in op_raw:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var d: Dictionary = item
			clean_op.append({
				"score": int(d.get("score", 0)),
				"stage": int(d.get("stage", 1)),
				"accuracy_pct": clampi(int(d.get("accuracy_pct", 0)), 0, 100),
				"players": clampi(int(d.get("players", 1)), 1, 4),
				"ts": int(d.get("ts", 0)),
			})
		clean_op.sort_custom(_sort_desc_by_score)
		_data["operation_leaderboard"] = clean_op

	var bl_raw: Variant = loaded.get("blitz_leaderboard", [])
	if typeof(bl_raw) == TYPE_ARRAY:
		var clean_bl: Array = []
		for item: Variant in bl_raw:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var d: Dictionary = item
			clean_bl.append({
				"score": int(d.get("score", 0)),
				"winner": str(d.get("winner", "P1")),
				"accuracy_pct": clampi(int(d.get("accuracy_pct", 0)), 0, 100),
				"players": clampi(int(d.get("players", 1)), 1, 4),
				"ts": int(d.get("ts", 0)),
			})
		clean_bl.sort_custom(_sort_desc_by_score)
		_data["blitz_leaderboard"] = clean_bl

	var st_raw: Variant = loaded.get("lifetime_stats", {})
	if typeof(st_raw) == TYPE_DICTIONARY:
		var src: Dictionary = st_raw
		var dst: Dictionary = _data["lifetime_stats"]
		for key: String in dst.keys():
			dst[key] = maxi(0, int(src.get(key, 0)))


func _parse_save_path_arg() -> String:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg.begins_with("--save-path="):
			return arg.substr("--save-path=".length())
	return ""


static func _sort_desc_by_score(a: Dictionary, b: Dictionary) -> bool:
	return int(a.get("score", 0)) > int(b.get("score", 0))
