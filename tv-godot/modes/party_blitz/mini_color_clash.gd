class_name MiniColorClash
extends Node3D
## Party Blitz Mini-Game 1: Color Clash (25s).
## Shoot your own neon color (+100 + 25*combo) or Gold (+250).
## Hitting an opponent's color awards -50 to shooter and +50 to color owner.
## Solo mode spawns Red Glitch hazard targets (-100).

signal round_finished(summary: Dictionary)
signal vfx_tracer_requested(player_id: String, start_pos: Vector3, end_pos: Vector3, color: Color)
signal vfx_shatter_requested(world_pos: Vector3, color: Color)
signal floating_text_requested(world_pos: Vector3, text: String, color: Color)
signal camera_trauma_requested(amount: float)
signal hit_flash_requested(world_pos: Vector3, color: Color)
signal hitmarker_requested(player_id: String, is_crit: bool)

const DEFAULT_DURATION_SEC: float = 25.0
const OWN_BASE_POINTS: int = 100
const OWN_COMBO_STEP: int = 25
const OPPONENT_PENALTY: int = -50
const OPPONENT_OWNER_BONUS: int = 50
const GOLD_POINTS: int = 250
const GLITCH_PENALTY: int = -100
const MAX_CONCURRENT_TARGETS: int = 8
const SPAWN_INTERVAL_SEC: float = 0.65

const COLOR_GOLD: Color = Color("#F59E0B")
const COLOR_GLITCH: Color = Color("#EF4444")

var is_running: bool = false
var time_remaining_s: float = DEFAULT_DURATION_SEC
var duration_s: float = DEFAULT_DURATION_SEC

var _active_players: Array[String] = ["P1"]
var _targets: Array[Dictionary] = []
var _next_target_id: int = 1
var _spawn_timer: float = 0.0
var _elapsed_s: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _round_scores: Dictionary = {}
var _combos: Dictionary = {}
var _shots_fired: Dictionary = {}
var _shots_hit: Dictionary = {}
var _targets_root: Node3D = null


func _ready() -> void:
	_ensure_root()


func start_round(active_players: Array[String], config: Dictionary = {}) -> void:
	_ensure_root()
	clear_targets()
	_active_players = active_players.duplicate()
	if _active_players.is_empty():
		_active_players = ["P1"]

	duration_s = maxf(0.1, float(config.get("duration_sec", DEFAULT_DURATION_SEC)))
	time_remaining_s = duration_s
	_elapsed_s = 0.0
	_spawn_timer = 0.0
	_next_target_id = 1
	is_running = true

	if config.has("seed"):
		_rng.seed = int(config["seed"])
	else:
		_rng.randomize()

	_round_scores.clear()
	_combos.clear()
	_shots_fired.clear()
	_shots_hit.clear()
	for pid: String in _active_players:
		_round_scores[pid] = 0
		_combos[pid] = 0
		_shots_fired[pid] = 0
		_shots_hit[pid] = 0

	var initial_count: int = int(config.get("initial_targets", 4))
	for _i: int in range(initial_count):
		_spawn_random_target()


func stop_round() -> void:
	is_running = false
	clear_targets()


func tick(real_dt: float) -> void:
	if not is_running:
		return
	var dt: float = maxf(0.0, real_dt)
	_elapsed_s += dt
	time_remaining_s = maxf(0.0, time_remaining_s - dt)

	_update_targets(dt)

	_spawn_timer += dt
	if _spawn_timer >= SPAWN_INTERVAL_SEC and _targets.size() < MAX_CONCURRENT_TARGETS:
		_spawn_timer = 0.0
		_spawn_random_target()

	if time_remaining_s <= 0.0:
		is_running = false
		round_finished.emit(get_round_summary())


func spawn_target(
	kind: String,
	owner_id: String = "",
	world_pos: Vector3 = Vector3.ZERO,
	ttl_s: float = 4.5
) -> int:
	_ensure_root()
	var tid: int = _next_target_id
	_next_target_id += 1

	var col: Color = COLOR_GOLD
	var label_txt: String = "GOLD +250"
	if kind == "player":
		var pid: String = owner_id if PlayerSlot.PALETTE.has(owner_id) else "P1"
		col = Color(str(PlayerSlot.PALETTE[pid]))
		label_txt = pid
	elif kind == "glitch":
		col = COLOR_GLITCH
		label_txt = "GLITCH!"

	var node := Node3D.new()
	node.name = "SlimeTarget_%d" % tid
	node.position = world_pos

	var slime_pivot := Node3D.new()
	slime_pivot.name = "SlimePivot"
	node.add_child(slime_pivot)

	var gel_mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.68
	sphere.height = 1.08
	sphere.radial_segments = 12
	sphere.rings = 6
	gel_mesh.mesh = sphere
	gel_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gel_mat := BlitzHitHelper.make_neon_material(col, 1.55)
	gel_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gel_mat.albedo_color = Color(col.r, col.g, col.b, 0.8)
	gel_mesh.material_override = gel_mat
	slime_pivot.add_child(gel_mesh)

	var core_mesh := MeshInstance3D.new()
	var core_s := SphereMesh.new()
	core_s.radius = 0.28
	core_s.height = 0.52
	core_s.radial_segments = 8
	core_s.rings = 4
	core_mesh.mesh = core_s
	core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	core_mesh.material_override = BlitzHitHelper.make_neon_material(col.lightened(0.45), 2.1)
	slime_pivot.add_child(core_mesh)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	eye_mat.albedo_color = Color.WHITE
	var pupil_mat := StandardMaterial3D.new()
	pupil_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pupil_mat.albedo_color = Color(0.05, 0.05, 0.1, 1.0)
	for side: float in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var esph := SphereMesh.new()
		esph.radius = 0.13
		esph.height = 0.26
		eye.mesh = esph
		eye.position = Vector3(side * 0.22, 0.14, 0.54)
		eye.material_override = eye_mat
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slime_pivot.add_child(eye)

		var pupil := MeshInstance3D.new()
		var psph := SphereMesh.new()
		psph.radius = 0.07
		psph.height = 0.14
		pupil.mesh = psph
		pupil.position = Vector3(side * 0.22, 0.14, 0.64)
		pupil.material_override = pupil_mat
		pupil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slime_pivot.add_child(pupil)

	var lbl := Label3D.new()
	lbl.text = label_txt
	lbl.position = Vector3(0.0, 0.98, 0.0)
	lbl.font_size = 44
	lbl.modulate = col
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	node.add_child(lbl)

	_targets_root.add_child(node)

	_targets.append({
		"id": tid,
		"kind": kind,
		"owner_id": owner_id,
		"color": col,
		"pos": world_pos,
		"base_y": world_pos.y,
		"phase": _rng.randf_range(0.0, TAU),
		"radius": 0.95,
		"screen_radius_px": 42.0,
		"ttl": ttl_s,
		"node": node,
		"mesh": slime_pivot,
	})
	return tid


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

	_shots_fired[player_id] = int(_shots_fired.get(player_id, 0)) + 1

	var shot_info: Dictionary = BlitzHitHelper.build_shot_rays(
		weapon_id, norm_pos, ray_origin, ray_dir, camera, _rng
	)
	var hits: Array[Dictionary] = BlitzHitHelper.find_hit_targets(
		shot_info, _targets, camera, false
	)

	var end_pos: Vector3 = ray_origin + ray_dir.normalized() * 24.0
	if not hits.is_empty():
		end_pos = hits[0]["pos"]
	var p_col: Color = Color(str(PlayerSlot.PALETTE.get(player_id, "#22D3EE")))
	vfx_tracer_requested.emit(
		player_id,
		ray_origin + Vector3(0.0, -0.45, -0.8),
		end_pos,
		p_col
	)

	if hits.is_empty():
		return {"hit": false, "points": 0}

	var total_points: int = 0
	var events: Array[Dictionary] = []
	for hit_rec: Dictionary in hits:
		var idx: int = _find_target_index(int(hit_rec["id"]))
		if idx < 0:
			continue
		var tgt: Dictionary = _targets[idx]
		var res: Dictionary = _apply_target_hit(player_id, tgt)
		total_points += int(res["points"])
		events.append(res)
		_remove_target_at(idx)

	return {
		"hit": not events.is_empty(),
		"points": total_points,
		"events": events,
	}


func get_active_targets() -> Array[Dictionary]:
	return _targets.duplicate()


func get_player_round_score(player_id: String) -> int:
	return int(_round_scores.get(player_id, 0))


func get_player_combo(player_id: String) -> int:
	return int(_combos.get(player_id, 0))


func get_round_summary() -> Dictionary:
	return {
		"mini_game": "color_clash",
		"scores": _round_scores.duplicate(true),
		"shots_fired": _shots_fired.duplicate(true),
		"shots_hit": _shots_hit.duplicate(true),
	}


func clear_targets() -> void:
	for tgt: Dictionary in _targets:
		var node: Node = tgt.get("node")
		if node != null and is_instance_valid(node):
			node.queue_free()
	_targets.clear()


func _ensure_root() -> void:
	if _targets_root == null:
		_targets_root = Node3D.new()
		_targets_root.name = "ColorClashTargets"
		add_child(_targets_root)


func _spawn_random_target() -> void:
	var x: float = _rng.randf_range(-6.2, 6.2)
	var y: float = _rng.randf_range(1.4, 4.3)
	var z: float = _rng.randf_range(-19.5, -11.0)
	var pos := Vector3(x, y, z)

	var roll: float = _rng.randf()
	if _active_players.size() == 1:
		if roll < 0.14:
			spawn_target("gold", "", pos, 3.6)
		elif roll < 0.44:
			spawn_target("glitch", "", pos, 4.2)
		else:
			spawn_target("player", _active_players[0], pos, 4.4)
		return

	if roll < 0.14:
		spawn_target("gold", "", pos, 3.6)
	else:
		var owner: String = _active_players[_rng.randi_range(0, _active_players.size() - 1)]
		spawn_target("player", owner, pos, 4.4)


func _update_targets(dt: float) -> void:
	for i: int in range(_targets.size() - 1, -1, -1):
		var tgt: Dictionary = _targets[i]
		tgt["ttl"] = float(tgt["ttl"]) - dt
		if float(tgt["ttl"]) <= 0.0:
			_remove_target_at(i)
			continue
		var phase: float = float(tgt["phase"]) + _elapsed_s * 3.8
		var hop_s: float = absf(sin(phase))
		var pos: Vector3 = tgt["pos"]
		pos.y = float(tgt["base_y"]) + hop_s * 0.52
		tgt["pos"] = pos
		var node: Node3D = tgt.get("node") as Node3D
		if node != null and is_instance_valid(node):
			node.position = pos
		var pivot: Node3D = tgt.get("mesh") as Node3D
		if pivot != null and is_instance_valid(pivot):
			var sy: float = lerpf(0.76, 1.2, hop_s)
			var sxz: float = lerpf(1.18, 0.88, hop_s)
			pivot.scale = Vector3(sxz, sy, sxz)
			pivot.rotation.y = sin(phase * 0.5) * 0.25


func _apply_target_hit(shooter_id: String, tgt: Dictionary) -> Dictionary:
	var kind: String = str(tgt["kind"])
	var owner_id: String = str(tgt.get("owner_id", ""))
	var world_pos: Vector3 = tgt["pos"]
	var col: Color = tgt["color"]

	if kind == "gold":
		_shots_hit[shooter_id] = int(_shots_hit.get(shooter_id, 0)) + 1
		var new_combo: int = int(_combos.get(shooter_id, 0)) + 1
		_combos[shooter_id] = new_combo
		_round_scores[shooter_id] = int(_round_scores.get(shooter_id, 0)) + GOLD_POINTS
		GameManager.record_hit(shooter_id, GOLD_POINTS, true)
		_emit_hit_feedback(shooter_id, world_pos, "+%d GOLD!" % GOLD_POINTS, COLOR_GOLD, true)
		_send_haptic(shooter_id, "crit")
		_play_sfx("sfx_crit", "res://assets/audio/sfx_crit.ogg")
		return {"outcome": "gold", "points": GOLD_POINTS, "owner_id": ""}

	if kind == "glitch":
		_combos[shooter_id] = 0
		_round_scores[shooter_id] = maxi(0, int(_round_scores.get(shooter_id, 0)) + GLITCH_PENALTY)
		_apply_game_manager_penalty(shooter_id, GLITCH_PENALTY)
		_emit_hit_feedback(shooter_id, world_pos, "%d GLITCH!" % GLITCH_PENALTY, COLOR_GLITCH, false)
		camera_trauma_requested.emit(0.28)
		_send_haptic(shooter_id, "hazard")
		_play_sfx("sfx_decoy_penalty", "res://assets/audio/sfx_decoy_penalty.ogg")
		return {"outcome": "glitch", "points": GLITCH_PENALTY, "owner_id": ""}

	# Colored player target
	if owner_id == shooter_id:
		_shots_hit[shooter_id] = int(_shots_hit.get(shooter_id, 0)) + 1
		var next_combo: int = int(_combos.get(shooter_id, 0)) + 1
		_combos[shooter_id] = next_combo
		var pts: int = OWN_BASE_POINTS + (next_combo - 1) * OWN_COMBO_STEP
		_round_scores[shooter_id] = int(_round_scores.get(shooter_id, 0)) + pts
		GameManager.record_hit(shooter_id, pts, false)
		var txt: String = "+%d" % pts if next_combo <= 1 else "+%d x%d" % [pts, next_combo]
		_emit_hit_feedback(shooter_id, world_pos, txt, col, false)
		_send_haptic(shooter_id, "hit")
		_play_sfx("sfx_hit", "res://assets/audio/sfx_hit.ogg")
		return {"outcome": "own", "points": pts, "owner_id": owner_id}

	# Opponent color hit: -50 shooter, +50 owner
	_combos[shooter_id] = 0
	_round_scores[shooter_id] = maxi(0, int(_round_scores.get(shooter_id, 0)) + OPPONENT_PENALTY)
	_apply_game_manager_penalty(shooter_id, OPPONENT_PENALTY)

	if not owner_id.is_empty():
		_round_scores[owner_id] = int(_round_scores.get(owner_id, 0)) + OPPONENT_OWNER_BONUS
		var owner_slot: PlayerSlot = GameManager.get_slot(owner_id)
		if owner_slot != null:
			owner_slot.score += OPPONENT_OWNER_BONUS
			GameManager.hud_dirty.emit(owner_id)
		_send_haptic(owner_id, "hit")

	_emit_hit_feedback(
		shooter_id,
		world_pos,
		"%d (%s +%d)" % [OPPONENT_PENALTY, owner_id, OPPONENT_OWNER_BONUS],
		COLOR_GLITCH,
		false
	)
	camera_trauma_requested.emit(0.22)
	_send_haptic(shooter_id, "hazard")
	_play_sfx("sfx_decoy_penalty", "res://assets/audio/sfx_decoy_penalty.ogg")
	return {"outcome": "opponent", "points": OPPONENT_PENALTY, "owner_id": owner_id}


func _apply_game_manager_penalty(player_id: String, delta_pts: int) -> void:
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot == null:
		return
	slot.combo = 0
	slot.score = maxi(0, slot.score + delta_pts)
	GameManager.hud_dirty.emit(player_id)


func _emit_hit_feedback(
	player_id: String,
	world_pos: Vector3,
	text: String,
	color: Color,
	is_crit: bool
) -> void:
	vfx_shatter_requested.emit(world_pos, color)
	hit_flash_requested.emit(world_pos, color)
	floating_text_requested.emit(world_pos, text, color)
	hitmarker_requested.emit(player_id, is_crit)


func _find_target_index(tid: int) -> int:
	for i: int in range(_targets.size()):
		if int(_targets[i]["id"]) == tid:
			return i
	return -1


func _remove_target_at(idx: int) -> void:
	if idx < 0 or idx >= _targets.size():
		return
	var node: Node = _targets[idx].get("node")
	if node != null and is_instance_valid(node):
		node.queue_free()
	_targets.remove_at(idx)


func _send_haptic(player_id: String, pattern: String) -> void:
	NetHost.send_haptic(player_id, pattern)


func _play_sfx(sfx_id: String, path: String) -> void:
	AudioDirector.play_sfx(sfx_id, path)
