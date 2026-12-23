class_name BlitzCoordinator
extends GameModeBase
## Party Blitz Coordinator: runs Intro (3s) -> Mini-Game (25s) -> Intermission (4s) x 3 rounds
## (Color Clash, Quick Draw, Missile Rain), resolves Podium + 6 unique titles,
## saves results to SaveStore, and emits mode_finished(results).

signal phase_changed(round_index: int, round_id: String, phase_name: String)
signal intermission_started(round_index: int, round_id: String, standings: Array[Dictionary])

enum BlitzPhase { IDLE, INTRO, PLAYING, INTERMISSION, FINISHED }

const DEFAULT_INTRO_SEC: float = 3.0
const DEFAULT_ROUND_SEC: float = 25.0
const DEFAULT_INTERMISSION_SEC: float = 4.0

const ROUND_SPECS: Array[Dictionary] = [
	{
		"id": "color_clash",
		"title": "ROUND 1: SLIME SPLATTER",
		"rules": "POP YOUR SLIME COLOR (+100 + COMBO) · GOLD (+250) · AVOID RIVALS (-50)",
		"color": Color("#22D3EE"),
	},
	{
		"id": "quick_draw",
		"title": "ROUND 2: MIMIC AMBUSH",
		"rules": "HOLD FIRE UNTIL 'STRIKE!' · #1 (+400) #2 (+200) · EARLY SHOT = 1.5s LOCK (-100)",
		"color": Color("#FBBF24"),
	},
	{
		"id": "missile_rain",
		"title": "ROUND 3: FIREBALL BARRAGE",
		"rules": "SHOOT FALLING FIREBALLS (+100) · DRAGON METEOR 2-HIT / BALLISTA 1-HIT (+300)",
		"color": Color("#E879F9"),
	},
]

var current_phase: BlitzPhase = BlitzPhase.IDLE
var current_round_index: int = 0

var _intro_duration_s: float = DEFAULT_INTRO_SEC
var _round_duration_s: float = DEFAULT_ROUND_SEC
var _intermission_duration_s: float = DEFAULT_INTERMISSION_SEC
var _phase_timer_s: float = 0.0
var _config: Dictionary = {}
var _active_players: Array[String] = ["P1"]
var _telemetry: Dictionary = {}
var _round_summaries: Array[Dictionary] = []

var _color_clash: MiniColorClash = null
var _quick_draw: MiniQuickDraw = null
var _missile_rain: MiniMissileRain = null
var _active_mini: Node3D = null

var _card_layer: CanvasLayer = null
var _card_panel: PanelContainer = null
var _card_title: Label = null
var _card_body: Label = null


func _ready() -> void:
	mode_id = "party_blitz"
	_ensure_mini_games()
	_ensure_card_ui()


func start_mode(config: Dictionary = {}) -> void:
	super.start_mode(config)
	mode_id = "party_blitz"
	_config = config.duplicate(true)
	_ensure_mini_games()
	_ensure_card_ui()

	_intro_duration_s = maxf(0.05, float(config.get("intro_duration_s", DEFAULT_INTRO_SEC)))
	_round_duration_s = maxf(0.1, float(config.get("round_duration_s", DEFAULT_ROUND_SEC)))
	_intermission_duration_s = maxf(
		0.05,
		float(config.get("intermission_duration_s", DEFAULT_INTERMISSION_SEC))
	)

	_active_players = _resolve_active_players(config)
	_init_telemetry()
	_round_summaries.clear()
	current_round_index = 0
	_begin_intro(0)


func stop_mode() -> void:
	super.stop_mode()
	current_phase = BlitzPhase.IDLE
	_stop_active_mini()
	_hide_card_ui()


func tick_mode(real_dt: float, _world_dt: float) -> void:
	if not is_running:
		return
	var dt: float = maxf(0.0, real_dt)
	elapsed_real_s += dt

	match current_phase:
		BlitzPhase.INTRO:
			_phase_timer_s -= dt
			time_remaining_s = maxf(0.0, _phase_timer_s)
			if _phase_timer_s <= 0.0:
				_begin_playing(current_round_index)
		BlitzPhase.PLAYING:
			if _active_mini != null and _active_mini.has_method("tick"):
				_active_mini.call("tick", dt)
				if _active_mini != null:
					time_remaining_s = float(_active_mini.get("time_remaining_s"))
		BlitzPhase.INTERMISSION:
			_phase_timer_s -= dt
			time_remaining_s = maxf(0.0, _phase_timer_s)
			if _phase_timer_s <= 0.0:
				var next_idx: int = current_round_index + 1
				if next_idx < ROUND_SPECS.size():
					_begin_intro(next_idx)
				else:
					_finish_blitz()


func handle_player_shot(
	player_id: String,
	weapon_id: String,
	norm_pos: Vector2,
	ray_origin: Vector3,
	ray_dir: Vector3,
	camera: Camera3D = null
) -> Dictionary:
	if not is_running or current_phase != BlitzPhase.PLAYING or _active_mini == null:
		return {"hit": false}
	if _active_mini.has_method("handle_player_shot"):
		return _active_mini.call(
			"handle_player_shot",
			player_id,
			weapon_id,
			norm_pos,
			ray_origin,
			ray_dir,
			camera
		)
	return {"hit": false}


func get_hud_snapshot() -> Dictionary:
	var spec: Dictionary = ROUND_SPECS[clampi(current_round_index, 0, ROUND_SPECS.size() - 1)]
	var sub: String = str(spec["id"]).to_upper().replace("_", " ")
	if current_phase == BlitzPhase.INTRO:
		sub = "INTRO · " + sub
	elif current_phase == BlitzPhase.INTERMISSION:
		sub = "INTERMISSION"
	return {
		"mode_id": "party_blitz",
		"banner": "GOBLIN CARNIVAL · R%d/3" % (current_round_index + 1),
		"sub_banner": sub,
		"time_left_s": int(ceil(maxf(0.0, time_remaining_s))),
		"phase": get_phase_name(),
	}


func get_phase_name() -> String:
	match current_phase:
		BlitzPhase.INTRO:
			return "INTRO"
		BlitzPhase.PLAYING:
			return "PLAYING"
		BlitzPhase.INTERMISSION:
			return "INTERMISSION"
		BlitzPhase.FINISHED:
			return "FINISHED"
	return "IDLE"


func get_active_mini_game() -> Node3D:
	return _active_mini


func get_telemetry_snapshot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pid: String in _active_players:
		if _telemetry.has(pid):
			out.append((_telemetry[pid] as Dictionary).duplicate(true))
	return out


func _resolve_active_players(config: Dictionary) -> Array[String]:
	if config.has("active_players"):
		var raw: Variant = config["active_players"]
		if raw is Array:
			var list: Array[String] = []
			for item: Variant in raw:
				list.append(str(item))
			if not list.is_empty():
				return list

	var connected: Array[PlayerSlot] = GameManager.get_connected_slots()
	if not connected.is_empty():
		var list: Array[String] = []
		for slot: PlayerSlot in connected:
			list.append(slot.player_id)
		return list
	return ["P1"]


func _init_telemetry() -> void:
	_telemetry.clear()
	for pid: String in _active_players:
		var slot: PlayerSlot = GameManager.get_slot(pid)
		var p_name: String = pid
		var p_hex: String = str(PlayerSlot.PALETTE.get(pid, "#22D3EE"))
		if slot != null:
			if not slot.name.is_empty():
				p_name = slot.name
			p_hex = slot.color_hex
		_telemetry[pid] = {
			"player_id": pid,
			"name": p_name,
			"color_hex": p_hex,
			"score": 0,
			"shots_fired": 0,
			"shots_hit": 0,
			"best_reaction_ms": 0,
			"missiles_destroyed": 0,
		}


func _begin_intro(round_idx: int) -> void:
	current_round_index = round_idx
	current_phase = BlitzPhase.INTRO
	_phase_timer_s = _intro_duration_s
	time_remaining_s = _intro_duration_s
	_stop_active_mini()

	GameManager.selected_mode = "party_blitz"
	GameManager.set_state(GameManager.GameState.PLAYING)

	var spec: Dictionary = ROUND_SPECS[round_idx]
	var title: String = str(spec["title"])
	var rules: String = str(spec["rules"])
	var col: Color = spec["color"] as Color
	_show_card_ui(title, rules, col)
	announcement_requested.emit(title, rules, _intro_duration_s, col)
	_play_sfx("sfx_countdown", "res://assets/audio/sfx_countdown.ogg")
	phase_changed.emit(round_idx, str(spec["id"]), "INTRO")


func _begin_playing(round_idx: int) -> void:
	current_phase = BlitzPhase.PLAYING
	_hide_card_ui()
	GameManager.set_state(GameManager.GameState.PLAYING)

	var spec: Dictionary = ROUND_SPECS[round_idx]
	var rid: String = str(spec["id"])
	var sub_cfg: Dictionary = {}
	var key: String = rid + "_config"
	if _config.has(key) and typeof(_config[key]) == TYPE_DICTIONARY:
		sub_cfg = (_config[key] as Dictionary).duplicate(true)
	if not sub_cfg.has("duration_sec"):
		sub_cfg["duration_sec"] = _round_duration_s

	match rid:
		"color_clash":
			_active_mini = _color_clash
			_color_clash.visible = true
			_color_clash.start_round(_active_players, sub_cfg)
		"quick_draw":
			_active_mini = _quick_draw
			_quick_draw.visible = true
			_quick_draw.start_round(_active_players, sub_cfg)
		"missile_rain":
			_active_mini = _missile_rain
			_missile_rain.visible = true
			_missile_rain.start_round(_active_players, sub_cfg)

	time_remaining_s = float(sub_cfg["duration_sec"])
	_play_sfx("sfx_go", "res://assets/audio/sfx_go.ogg")
	phase_changed.emit(round_idx, rid, "PLAYING")


func _on_mini_round_finished(summary: Dictionary) -> void:
	if not is_running or current_phase != BlitzPhase.PLAYING:
		return
	_round_summaries.append(summary)
	_merge_round_telemetry(summary)
	_stop_active_mini()
	_begin_intermission(current_round_index)


func _begin_intermission(round_idx: int) -> void:
	current_phase = BlitzPhase.INTERMISSION
	_phase_timer_s = _intermission_duration_s
	time_remaining_s = _intermission_duration_s
	GameManager.set_state(GameManager.GameState.BLITZ_INTERMISSION)

	var resolved: Dictionary = PodiumAwardResolver.resolve(get_telemetry_snapshot())
	var standings: Array[Dictionary] = []
	for item: Variant in resolved.get("standings", []):
		if item is Dictionary:
			standings.append(item as Dictionary)

	var spec: Dictionary = ROUND_SPECS[round_idx]
	var lines: PackedStringArray = PackedStringArray()
	for entry: Dictionary in standings:
		lines.append("#%d  %s  —  %d pts (%d%%)" % [
			int(entry["rank"]),
			str(entry["player_id"]),
			int(entry["score"]),
			int(entry["accuracy_pct"]),
		])
	var body_txt: String = "\n".join(lines)
	_show_card_ui(
		"STANDINGS AFTER %s" % str(spec["title"]),
		body_txt,
		Color("#22D3EE")
	)
	intermission_started.emit(round_idx, str(spec["id"]), standings)
	phase_changed.emit(round_idx, str(spec["id"]), "INTERMISSION")


func _finish_blitz() -> void:
	current_phase = BlitzPhase.FINISHED
	is_running = false
	_stop_active_mini()
	_hide_card_ui()

	var resolved: Dictionary = PodiumAwardResolver.resolve(get_telemetry_snapshot())
	var standings: Array = resolved.get("standings", [])
	var winner_id: String = str(resolved.get("winner_id", "P1"))
	var winner_score: int = int(resolved.get("winner_score", 0))
	var winner_acc: int = int(resolved.get("winner_accuracy_pct", 0))

	var total_fired: int = 0
	var total_hit: int = 0
	var total_crits: int = 0
	for pid: String in _active_players:
		if _telemetry.has(pid):
			var t: Dictionary = _telemetry[pid]
			total_fired += int(t["shots_fired"])
			total_hit += int(t["shots_hit"])
		var slot: PlayerSlot = GameManager.get_slot(pid)
		if slot != null:
			total_crits += slot.crit_hits

	SaveStore.record_blitz_result(
		winner_score,
		winner_id,
		winner_acc,
		_active_players.size()
	)
	SaveStore.record_player_shots(total_fired, total_hit, total_crits)

	GameManager.set_state(GameManager.GameState.RESULTS)

	var results: Dictionary = {
		"mode": "party_blitz",
		"standings": standings,
		"title_winners": resolved.get("title_winners", {}),
		"winner_id": winner_id,
		"winner_score": winner_score,
		"winner_accuracy_pct": winner_acc,
		"players_count": _active_players.size(),
		"round_summaries": _round_summaries.duplicate(true),
	}
	phase_changed.emit(current_round_index, "podium", "FINISHED")
	mode_finished.emit(results)


func _merge_round_telemetry(summary: Dictionary) -> void:
	var scores: Dictionary = summary.get("scores", {})
	var fired: Dictionary = summary.get("shots_fired", {})
	var hits: Dictionary = summary.get("shots_hit", {})
	var reactions: Dictionary = summary.get("best_reaction_ms", {})
	var missiles: Dictionary = summary.get("missiles_destroyed", {})

	for pid: String in _active_players:
		if not _telemetry.has(pid):
			continue
		var t: Dictionary = _telemetry[pid]
		t["score"] = int(t["score"]) + int(scores.get(pid, 0))
		t["shots_fired"] = int(t["shots_fired"]) + int(fired.get(pid, 0))
		t["shots_hit"] = int(t["shots_hit"]) + int(hits.get(pid, 0))
		t["missiles_destroyed"] = int(t["missiles_destroyed"]) + int(missiles.get(pid, 0))

		var r_ms: int = int(reactions.get(pid, 0))
		var cur_best: int = int(t["best_reaction_ms"])
		if r_ms > 0 and (cur_best <= 0 or r_ms < cur_best):
			t["best_reaction_ms"] = r_ms


func _ensure_mini_games() -> void:
	if _color_clash == null:
		_color_clash = MiniColorClash.new()
		_color_clash.name = "MiniColorClash"
		_color_clash.visible = false
		add_child(_color_clash)
		_wire_mini_signals(_color_clash)

	if _quick_draw == null:
		_quick_draw = MiniQuickDraw.new()
		_quick_draw.name = "MiniQuickDraw"
		_quick_draw.visible = false
		add_child(_quick_draw)
		_wire_mini_signals(_quick_draw)

	if _missile_rain == null:
		_missile_rain = MiniMissileRain.new()
		_missile_rain.name = "MiniMissileRain"
		_missile_rain.visible = false
		add_child(_missile_rain)
		_wire_mini_signals(_missile_rain)


func _wire_mini_signals(mini: Node) -> void:
	if mini.has_signal("round_finished"):
		mini.connect("round_finished", _on_mini_round_finished)
	if mini.has_signal("announcement_requested"):
		mini.connect("announcement_requested", func(t: String, s: String, d: float, c: Color) -> void:
			announcement_requested.emit(t, s, d, c)
		)
	if mini.has_signal("vfx_tracer_requested"):
		mini.connect("vfx_tracer_requested", func(p: String, a: Vector3, b: Vector3, c: Color) -> void:
			vfx_tracer_requested.emit(p, a, b, c)
		)
	if mini.has_signal("vfx_shatter_requested"):
		mini.connect("vfx_shatter_requested", func(pos: Vector3, c: Color) -> void:
			vfx_shatter_requested.emit(pos, c)
		)
	if mini.has_signal("vfx_shockwave_requested"):
		mini.connect("vfx_shockwave_requested", func(pos: Vector3, c: Color, r: float) -> void:
			vfx_shockwave_requested.emit(pos, c, r)
		)
	if mini.has_signal("floating_text_requested"):
		mini.connect("floating_text_requested", func(pos: Vector3, txt: String, c: Color) -> void:
			floating_text_requested.emit(pos, txt, c)
		)
	if mini.has_signal("camera_trauma_requested"):
		mini.connect("camera_trauma_requested", func(amt: float) -> void:
			camera_trauma_requested.emit(amt)
		)
	if mini.has_signal("hit_flash_requested"):
		mini.connect("hit_flash_requested", func(pos: Vector3, c: Color) -> void:
			hit_flash_requested.emit(pos, c)
		)
	if mini.has_signal("hitmarker_requested"):
		mini.connect("hitmarker_requested", func(p: String, crit: bool) -> void:
			hitmarker_requested.emit(p, crit)
		)


func _stop_active_mini() -> void:
	for mini: Node3D in [_color_clash, _quick_draw, _missile_rain]:
		if mini != null:
			if mini.has_method("stop_round"):
				mini.call("stop_round")
			mini.visible = false
	_active_mini = null


func _ensure_card_ui() -> void:
	if _card_layer != null:
		return
	_card_layer = CanvasLayer.new()
	_card_layer.name = "BlitzCardLayer"
	_card_layer.layer = 45
	_card_layer.visible = false
	add_child(_card_layer)

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_layer.add_child(root)

	_card_panel = PanelContainer.new()
	_card_panel.anchor_left = 0.5
	_card_panel.anchor_right = 0.5
	_card_panel.anchor_top = 0.5
	_card_panel.anchor_bottom = 0.5
	_card_panel.offset_left = -360.0
	_card_panel.offset_right = 360.0
	_card_panel.offset_top = -130.0
	_card_panel.offset_bottom = 130.0
	_card_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.027, 0.043, 0.086, 0.92)
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.border_color = Color("#22D3EE")
	style.corner_radius_top_left = 12
	style.corner_radius_top_right = 12
	style.corner_radius_bottom_left = 12
	style.corner_radius_bottom_right = 12
	style.content_margin_left = 28.0
	style.content_margin_top = 22.0
	style.content_margin_right = 28.0
	style.content_margin_bottom = 22.0
	_card_panel.add_theme_stylebox_override("panel", style)
	root.add_child(_card_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	_card_panel.add_child(vbox)

	_card_title = Label.new()
	_card_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_card_title.add_theme_font_size_override("font_size", 32)
	_card_title.add_theme_color_override("font_color", Color("#22D3EE"))
	vbox.add_child(_card_title)

	_card_body = Label.new()
	_card_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_card_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_body.add_theme_font_size_override("font_size", 20)
	_card_body.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0, 1.0))
	vbox.add_child(_card_body)


func _show_card_ui(title: String, body: String, color: Color) -> void:
	if _card_layer == null:
		return
	if _card_title != null:
		_card_title.text = title
		_card_title.add_theme_color_override("font_color", color)
	if _card_body != null:
		_card_body.text = body
	if _card_panel != null:
		var sb: StyleBoxFlat = _card_panel.get_theme_stylebox("panel") as StyleBoxFlat
		if sb != null:
			sb.border_color = color
	_card_layer.visible = true


func _hide_card_ui() -> void:
	if _card_layer != null:
		_card_layer.visible = false


func _play_sfx(sfx_id: String, path: String) -> void:
	AudioDirector.play_sfx(sfx_id, path)
