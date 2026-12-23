class_name MiniQuickDraw
extends Node3D
## Party Blitz Mini-Game 2: Quick Draw (25s, ~5-6 showdowns).
## Random 1.0-2.6s "HOLD FIRE..." wait. Shooting early triggers FALSE START
## (1.5s weapon lock, -100, haptic "hazard"). On "DRAW!", holographic target
## spawns: #1 fastest gets +400, #2 gets +200, recording best reaction ms per player.

signal round_finished(summary: Dictionary)
signal announcement_requested(text: String, subtext: String, duration: float, color: Color)
signal vfx_tracer_requested(player_id: String, start_pos: Vector3, end_pos: Vector3, color: Color)
signal vfx_shatter_requested(world_pos: Vector3, color: Color)
signal floating_text_requested(world_pos: Vector3, text: String, color: Color)
signal camera_trauma_requested(amount: float)
signal hit_flash_requested(world_pos: Vector3, color: Color)
signal hitmarker_requested(player_id: String, is_crit: bool)

enum Phase { HOLD_FIRE, DRAW, COOLDOWN }

const DEFAULT_DURATION_SEC: float = 25.0
const HOLD_MIN_SEC: float = 1.0
const HOLD_MAX_SEC: float = 2.6
const DRAW_MAX_WINDOW_SEC: float = 2.6
const POST_FIRST_HIT_WINDOW_SEC: float = 0.85
const COOLDOWN_SEC: float = 0.75
const FALSE_START_LOCK_SEC: float = 1.5
const FALSE_START_PENALTY: int = -100
const FIRST_PLACE_POINTS: int = 400
const SECOND_PLACE_POINTS: int = 200

const COLOR_DRAW: Color = Color("#22D3EE")
const COLOR_WARN: Color = Color("#EF4444")
const COLOR_GOLD: Color = Color("#FBBF24")
const CHEST_GLB_PATH: String = "res://assets/models/dungeon/chest.glb"
const CHEST_GOLD_GLB_PATH: String = "res://assets/models/dungeon/chest_gold.glb"

var is_running: bool = false
var time_remaining_s: float = DEFAULT_DURATION_SEC
var duration_s: float = DEFAULT_DURATION_SEC
var phase: Phase = Phase.HOLD_FIRE

var _active_players: Array[String] = ["P1"]
var _hold_min_s: float = HOLD_MIN_SEC
var _hold_max_s: float = HOLD_MAX_SEC
var _phase_timer: float = 0.0
var _draw_elapsed_s: float = 0.0
var _has_first_hit: bool = false
var _post_hit_timer: float = 0.0
var _showdown_index: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _lock_remaining: Dictionary = {}
var _round_scores: Dictionary = {}
var _best_reaction_ms: Dictionary = {}
var _shots_fired: Dictionary = {}
var _shots_hit: Dictionary = {}
var _showdown_hits: Array[String] = []
var _holo_target: Dictionary = {}
var _target_root: Node3D = null
var _preview_chest_node: Node3D = null
var _preview_pos: Vector3 = Vector3(0.0, 2.2, -13.5)
var _wobble_elapsed: float = 0.0


func _ready() -> void:
	_ensure_root()


func start_round(active_players: Array[String], config: Dictionary = {}) -> void:
	_ensure_root()
	_clear_target()
	_active_players = active_players.duplicate()
	if _active_players.is_empty():
		_active_players = ["P1"]

	duration_s = maxf(0.1, float(config.get("duration_sec", DEFAULT_DURATION_SEC)))
	time_remaining_s = duration_s
	_hold_min_s = clampf(float(config.get("hold_min_sec", HOLD_MIN_SEC)), 0.05, 5.0)
	_hold_max_s = maxf(_hold_min_s, float(config.get("hold_max_sec", HOLD_MAX_SEC)))
	_showdown_index = 0
	is_running = true

	if config.has("seed"):
		_rng.seed = int(config["seed"])
	else:
		_rng.randomize()

	_lock_remaining.clear()
	_round_scores.clear()
	_best_reaction_ms.clear()
	_shots_fired.clear()
	_shots_hit.clear()
	for pid: String in _active_players:
		_lock_remaining[pid] = 0.0
		_round_scores[pid] = 0
		_best_reaction_ms[pid] = 0
		_shots_fired[pid] = 0
		_shots_hit[pid] = 0

	_begin_hold_fire()


func stop_round() -> void:
	is_running = false
	_clear_target()


func tick(real_dt: float) -> void:
	if not is_running:
		return
	var dt: float = maxf(0.0, real_dt)
	time_remaining_s = maxf(0.0, time_remaining_s - dt)

	for pid: String in _active_players:
		var rem: float = float(_lock_remaining.get(pid, 0.0))
		if rem > 0.0:
			_lock_remaining[pid] = maxf(0.0, rem - dt)

	match phase:
		Phase.HOLD_FIRE:
			_phase_timer -= dt
			_wobble_elapsed += dt
			if _preview_chest_node != null and is_instance_valid(_preview_chest_node):
				_preview_chest_node.rotation_degrees.z = sin(_wobble_elapsed * 22.0) * 6.0
				_preview_chest_node.position.y = _preview_pos.y + absf(sin(_wobble_elapsed * 11.0)) * 0.14
			if _phase_timer <= 0.0:
				_begin_draw()
		Phase.DRAW:
			_draw_elapsed_s += dt
			_phase_timer -= dt
			_animate_holo_target(dt)
			if _has_first_hit:
				_post_hit_timer -= dt
			var max_winners_reached: bool = (
				_showdown_hits.size() >= mini(2, _count_unlocked_players())
				and _active_players.size() <= 2
			)
			var all_hit: bool = _showdown_hits.size() >= _active_players.size()
			var post_hit_done: bool = _has_first_hit and _post_hit_timer <= 0.0
			if all_hit or max_winners_reached or post_hit_done or _phase_timer <= 0.0:
				_begin_cooldown()
		Phase.COOLDOWN:
			_phase_timer -= dt
			if _phase_timer <= 0.0 and time_remaining_s > 0.4:
				_begin_hold_fire()

	if time_remaining_s <= 0.0:
		is_running = false
		_clear_target()
		round_finished.emit(get_round_summary())


func handle_player_shot(
	player_id: String,
	weapon_id: String,
	norm_pos: Vector2,
	ray_origin: Vector3,
	ray_dir: Vector3,
	camera: Camera3D = null
) -> Dictionary:
	if not is_running:
		return {"hit": false, "points": 0}

	var lock_rem: float = float(_lock_remaining.get(player_id, 0.0))
	if lock_rem > 0.0:
		return {
			"hit": false,
			"locked": true,
			"lock_remaining": lock_rem,
			"points": 0,
		}

	_shots_fired[player_id] = int(_shots_fired.get(player_id, 0)) + 1
	if phase == Phase.HOLD_FIRE:
		return _handle_false_start(player_id, ray_origin, ray_dir)

	if phase != Phase.DRAW or _holo_target.is_empty():
		return {"hit": false, "points": 0}

	if _showdown_hits.has(player_id):
		return {"hit": false, "already_scored": true, "points": 0}

	return _resolve_draw_shot(player_id, weapon_id, norm_pos, ray_origin, ray_dir, camera)


func _handle_false_start(
	player_id: String,
	ray_origin: Vector3,
	ray_dir: Vector3
) -> Dictionary:
	_lock_remaining[player_id] = FALSE_START_LOCK_SEC
	_round_scores[player_id] = maxi(
		0,
		int(_round_scores.get(player_id, 0)) + FALSE_START_PENALTY
	)
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot != null:
		slot.combo = 0
		slot.score = maxi(0, slot.score + FALSE_START_PENALTY)
		GameManager.hud_dirty.emit(player_id)

	vfx_tracer_requested.emit(
		player_id,
		ray_origin + Vector3(0.0, -0.45, -0.8),
		ray_origin + ray_dir.normalized() * 14.0,
		COLOR_WARN
	)
	floating_text_requested.emit(
		Vector3(0.0, 3.0, -12.0),
		"%s FALSE START! -100" % player_id,
		COLOR_WARN
	)
	camera_trauma_requested.emit(0.25)
	announcement_requested.emit(
		"FALSE START!",
		"%s LOCKED 1.5s (-100)" % player_id,
		1.1,
		COLOR_WARN
	)
	_send_haptic(player_id, "hazard")
	_play_sfx("sfx_decoy_penalty", "res://assets/audio/sfx_decoy_penalty.ogg")
	_queue_announcer("ann_false_start", "res://assets/audio/ann_false_start.ogg")
	return {
		"hit": false,
		"false_start": true,
		"locked": true,
		"lock_remaining": FALSE_START_LOCK_SEC,
		"points": FALSE_START_PENALTY,
	}


func _resolve_draw_shot(
	player_id: String,
	weapon_id: String,
	norm_pos: Vector2,
	ray_origin: Vector3,
	ray_dir: Vector3,
	camera: Camera3D
) -> Dictionary:
	var p_col: Color = Color(str(PlayerSlot.PALETTE.get(player_id, "#22D3EE")))
	var shot_info: Dictionary = BlitzHitHelper.build_shot_rays(
		weapon_id, norm_pos, ray_origin, ray_dir, camera, _rng
	)
	var hits: Array[Dictionary] = BlitzHitHelper.find_hit_targets(
		shot_info, [_holo_target], camera, true
	)
	var target_pos: Vector3 = _holo_target["pos"]
	var end_pos: Vector3 = (
		target_pos if not hits.is_empty() else ray_origin + ray_dir.normalized() * 24.0
	)
	vfx_tracer_requested.emit(
		player_id,
		ray_origin + Vector3(0.0, -0.45, -0.8),
		end_pos,
		p_col
	)
	if hits.is_empty():
		return {"hit": false, "points": 0}

	_showdown_hits.append(player_id)
	_shots_hit[player_id] = int(_shots_hit.get(player_id, 0)) + 1

	var reaction_ms: int = maxi(1, int(round(_draw_elapsed_s * 1000.0)))
	var prev_best: int = int(_best_reaction_ms.get(player_id, 0))
	if prev_best <= 0 or reaction_ms < prev_best:
		_best_reaction_ms[player_id] = reaction_ms

	var place: int = _showdown_hits.size()
	var pts: int = 0
	if place == 1:
		pts = FIRST_PLACE_POINTS
	elif place == 2:
		pts = SECOND_PLACE_POINTS

	if pts > 0:
		_round_scores[player_id] = int(_round_scores.get(player_id, 0)) + pts
		GameManager.record_hit(player_id, pts, place == 1)
	else:
		GameManager.record_hit(player_id, 0, false)

	if not _has_first_hit:
		_has_first_hit = true
		_post_hit_timer = 0.35 if _active_players.size() == 1 else POST_FIRST_HIT_WINDOW_SEC

	var is_first: bool = (place == 1)
	var pop_col: Color = COLOR_GOLD if is_first else p_col
	var label_txt: String = "#%d +%d (%dms)" % [place, pts, reaction_ms]
	vfx_shatter_requested.emit(target_pos, pop_col)
	hit_flash_requested.emit(target_pos, pop_col)
	var pop_pos: Vector3 = target_pos + Vector3(0.0, 0.4 * float(place - 1), 0.0)
	floating_text_requested.emit(pop_pos, label_txt, pop_col)
	hitmarker_requested.emit(player_id, is_first)
	_send_haptic(player_id, "crit" if is_first else "hit")
	_play_sfx(
		"sfx_crit" if is_first else "sfx_hit",
		"res://assets/audio/sfx_crit.ogg" if is_first else "res://assets/audio/sfx_hit.ogg"
	)

	return {
		"hit": true,
		"place": place,
		"points": pts,
		"reaction_ms": reaction_ms,
		"best_reaction_ms": int(_best_reaction_ms[player_id]),
	}


func get_phase_name() -> String:
	match phase:
		Phase.HOLD_FIRE:
			return "HOLD_FIRE"
		Phase.DRAW:
			return "DRAW"
		Phase.COOLDOWN:
			return "COOLDOWN"
	return "HOLD_FIRE"


func get_lock_remaining(player_id: String) -> float:
	return float(_lock_remaining.get(player_id, 0.0))


func get_best_reaction_ms(player_id: String) -> int:
	return int(_best_reaction_ms.get(player_id, 0))


func get_active_target() -> Dictionary:
	return _holo_target.duplicate()


func get_showdown_index() -> int:
	return _showdown_index


func get_player_round_score(player_id: String) -> int:
	return int(_round_scores.get(player_id, 0))


func get_round_summary() -> Dictionary:
	return {
		"mini_game": "quick_draw",
		"scores": _round_scores.duplicate(true),
		"best_reaction_ms": _best_reaction_ms.duplicate(true),
		"shots_fired": _shots_fired.duplicate(true),
		"shots_hit": _shots_hit.duplicate(true),
		"showdowns": _showdown_index,
	}


func _ensure_root() -> void:
	if _target_root == null:
		_target_root = Node3D.new()
		_target_root.name = "QuickDrawTarget"
		add_child(_target_root)


func _begin_hold_fire() -> void:
	_clear_target()
	phase = Phase.HOLD_FIRE
	_showdown_index += 1
	_showdown_hits.clear()
	_draw_elapsed_s = 0.0
	_has_first_hit = false
	_post_hit_timer = 0.0
	_wobble_elapsed = 0.0
	_phase_timer = _rng.randf_range(_hold_min_s, _hold_max_s)
	_preview_pos = Vector3(
		_rng.randf_range(-4.5, 4.5),
		_rng.randf_range(1.7, 3.3),
		_rng.randf_range(-15.5, -12.0)
	)
	_spawn_preview_chest(_preview_pos)
	announcement_requested.emit(
		"HOLD FIRE...",
		"MIMIC #%d — WATCH THE CHEST" % _showdown_index,
		_phase_timer,
		COLOR_GOLD
	)


func _begin_draw() -> void:
	phase = Phase.DRAW
	_draw_elapsed_s = 0.0
	_has_first_hit = false
	_post_hit_timer = 0.0
	_phase_timer = DRAW_MAX_WINDOW_SEC
	_clear_preview_chest()
	_spawn_holo_target()
	announcement_requested.emit("STRIKE!", "MIMIC AMBUSH — FASTEST WINS +400", 1.1, COLOR_DRAW)
	_play_sfx("sfx_go", "res://assets/audio/sfx_go.ogg")
	_queue_announcer("ann_draw", "res://assets/audio/ann_draw.ogg")


func _begin_cooldown() -> void:
	_clear_target()
	phase = Phase.COOLDOWN
	_phase_timer = COOLDOWN_SEC


func _spawn_preview_chest(pos: Vector3) -> void:
	_clear_preview_chest()
	var node := Node3D.new()
	node.name = "PreviewMimicChest"
	node.position = pos
	_attach_chest_glb(node, CHEST_GLB_PATH, false)
	var lbl := Label3D.new()
	lbl.text = "HOLD FIRE..."
	lbl.position = Vector3(0.0, 1.35, 0.0)
	lbl.font_size = 42
	lbl.modulate = COLOR_GOLD
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	node.add_child(lbl)
	_target_root.add_child(node)
	_preview_chest_node = node


func _clear_preview_chest() -> void:
	if _preview_chest_node != null and is_instance_valid(_preview_chest_node):
		_preview_chest_node.queue_free()
	_preview_chest_node = null


func _spawn_holo_target() -> void:
	_clear_target()
	var pos: Vector3 = _preview_pos
	var node := Node3D.new()
	node.name = "MimicAmbush"
	node.position = pos

	var chest_path: String = CHEST_GOLD_GLB_PATH if (_showdown_index % 2 == 0) else CHEST_GLB_PATH
	_attach_chest_glb(node, chest_path, true)

	var eye_mat := BlitzHitHelper.make_neon_material(COLOR_WARN, 2.8)
	for side: float in [-0.24, 0.24]:
		var eye := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.14
		sph.height = 0.28
		eye.mesh = sph
		eye.position = Vector3(side, 0.56, 0.45)
		eye.material_override = eye_mat
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(eye)

	var outer := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.85
	torus.outer_radius = 1.02
	outer.mesh = torus
	outer.position = Vector3(0.0, 0.55, 0.0)
	outer.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	outer.material_override = BlitzHitHelper.make_neon_material(COLOR_WARN, 2.0)
	node.add_child(outer)

	var lbl := Label3D.new()
	lbl.text = "STRIKE!"
	lbl.position = Vector3(0.0, 1.45, 0.0)
	lbl.font_size = 54
	lbl.modulate = COLOR_WARN
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	node.add_child(lbl)

	_target_root.add_child(node)
	_holo_target = {
		"id": _showdown_index,
		"pos": pos,
		"base_y": pos.y,
		"age": 0.0,
		"radius": 1.15,
		"screen_radius_px": 54.0,
		"node": node,
		"outer": outer,
	}


func _attach_chest_glb(parent_node: Node3D, glb_path: String, open_lid: bool) -> void:
	if not ResourceLoader.exists(glb_path):
		return
	var packed: Resource = ResourceLoader.load(glb_path)
	if not (packed is PackedScene):
		return
	var inst: Node3D = (packed as PackedScene).instantiate() as Node3D
	if inst == null:
		return
	inst.scale = Vector3(0.85, 0.85, 0.85)
	inst.position = Vector3(0.0, -0.4, 0.0)
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if open_lid and n.name == "chest_lid" and n is Node3D:
			(n as Node3D).rotation_degrees.x = -58.0
		for c: Node in n.get_children():
			stack.append(c)
	parent_node.add_child(inst)


func _animate_holo_target(dt: float) -> void:
	if _holo_target.is_empty():
		return
	_holo_target["age"] = float(_holo_target.get("age", 0.0)) + dt
	var node: Node3D = _holo_target.get("node") as Node3D
	if node != null and is_instance_valid(node):
		var hop: float = absf(sin(float(_holo_target["age"]) * 6.5)) * 0.35
		node.position.y = float(_holo_target.get("base_y", 2.2)) + hop
	var outer: MeshInstance3D = _holo_target.get("outer") as MeshInstance3D
	if outer != null and is_instance_valid(outer):
		outer.rotation.z += dt * 3.5


func _clear_target() -> void:
	_clear_preview_chest()
	if not _holo_target.is_empty():
		var node: Node = _holo_target.get("node")
		if node != null and is_instance_valid(node):
			node.queue_free()
		_holo_target.clear()


func _count_unlocked_players() -> int:
	var c: int = 0
	for pid: String in _active_players:
		if float(_lock_remaining.get(pid, 0.0)) <= 0.0:
			c += 1
	return maxi(1, c)


func _send_haptic(player_id: String, pattern: String) -> void:
	NetHost.send_haptic(player_id, pattern)


func _play_sfx(sfx_id: String, path: String) -> void:
	AudioDirector.play_sfx(sfx_id, path)


func _queue_announcer(clip_id: String, path: String) -> void:
	AudioDirector.queue_announcer(clip_id, path, 2200, 0.9)
