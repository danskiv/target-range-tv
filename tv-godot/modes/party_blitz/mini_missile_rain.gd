class_name MiniMissileRain
extends Node3D
## Party Blitz Mini-Game 3: Missile Rain (25s, 3 accelerating waves).
## Rockets fall toward the cyber deck (z = -14..-22).
## Standard missile = 1 hit (+100 + streak bonus);
## Golden Warhead = 2 hits or Rail 1-hit (+300 + streak bonus).
## Deck impacts reset defense streak bonus.

signal round_finished(summary: Dictionary)
signal announcement_requested(text: String, subtext: String, duration: float, color: Color)
signal vfx_tracer_requested(player_id: String, start_pos: Vector3, end_pos: Vector3, color: Color)
signal vfx_shatter_requested(world_pos: Vector3, color: Color)
signal vfx_shockwave_requested(world_pos: Vector3, color: Color, radius: float)
signal floating_text_requested(world_pos: Vector3, text: String, color: Color)
signal camera_trauma_requested(amount: float)
signal hit_flash_requested(world_pos: Vector3, color: Color)
signal hitmarker_requested(player_id: String, is_crit: bool)

const DEFAULT_DURATION_SEC: float = 25.0
const STANDARD_POINTS: int = 100
const GOLDEN_POINTS: int = 300
const STREAK_BONUS_STEP: int = 15
const MAX_STREAK_BONUS_STEPS: int = 5
const DECK_IMPACT_Y: float = 0.35
const SPAWN_Y: float = 8.4
const MAX_CONCURRENT_MISSILES: int = 9

const COLOR_STANDARD: Color = Color("#F97316")
const COLOR_GOLDEN: Color = Color("#FBBF24")
const COLOR_IMPACT: Color = Color("#EF4444")
const BOMB_GLB_PATH: String = "res://assets/models/creatures/Bomb.glb"

var is_running: bool = false
var time_remaining_s: float = DEFAULT_DURATION_SEC
var duration_s: float = DEFAULT_DURATION_SEC
var current_wave: int = 1

var _active_players: Array[String] = ["P1"]
var _missiles: Array[Dictionary] = []
var _next_missile_id: int = 1
var _elapsed_s: float = 0.0
var _spawn_timer: float = 0.0
var _defense_streak: int = 0
var _missiles_missed: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _round_scores: Dictionary = {}
var _missiles_destroyed: Dictionary = {}
var _shots_fired: Dictionary = {}
var _shots_hit: Dictionary = {}
var _missiles_root: Node3D = null


func _ready() -> void:
	_ensure_root()


func start_round(active_players: Array[String], config: Dictionary = {}) -> void:
	_ensure_root()
	clear_missiles()
	_active_players = active_players.duplicate()
	if _active_players.is_empty():
		_active_players = ["P1"]

	duration_s = maxf(0.1, float(config.get("duration_sec", DEFAULT_DURATION_SEC)))
	time_remaining_s = duration_s
	_elapsed_s = 0.0
	_spawn_timer = 0.0
	current_wave = 1
	_defense_streak = 0
	_missiles_missed = 0
	_next_missile_id = 1
	is_running = true

	if config.has("seed"):
		_rng.seed = int(config["seed"])
	else:
		_rng.randomize()

	_round_scores.clear()
	_missiles_destroyed.clear()
	_shots_fired.clear()
	_shots_hit.clear()
	for pid: String in _active_players:
		_round_scores[pid] = 0
		_missiles_destroyed[pid] = 0
		_shots_fired[pid] = 0
		_shots_hit[pid] = 0

	var initial_count: int = int(config.get("initial_missiles", 2))
	for _i: int in range(initial_count):
		_spawn_wave_missile()


func stop_round() -> void:
	is_running = false
	clear_missiles()


func tick(real_dt: float) -> void:
	if not is_running:
		return
	var dt: float = maxf(0.0, real_dt)
	_elapsed_s += dt
	time_remaining_s = maxf(0.0, time_remaining_s - dt)

	var new_wave: int = _compute_wave_index()
	if new_wave != current_wave:
		current_wave = new_wave
		announcement_requested.emit(
			"WAVE %d" % current_wave,
			"INCOMING VELOCITY UP!",
			1.2,
			COLOR_GOLDEN if current_wave == 3 else COLOR_STANDARD
		)

	_update_missiles(dt)

	_spawn_timer += dt
	var spawn_interval: float = _get_wave_spawn_interval(current_wave)
	if _spawn_timer >= spawn_interval and _missiles.size() < MAX_CONCURRENT_MISSILES:
		_spawn_timer = 0.0
		_spawn_wave_missile()

	if time_remaining_s <= 0.0:
		is_running = false
		round_finished.emit(get_round_summary())


func spawn_missile(
	is_golden: bool = false,
	world_pos: Vector3 = Vector3(0.0, SPAWN_Y, -18.0),
	fall_speed: float = -1.0
) -> int:
	_ensure_root()
	var mid: int = _next_missile_id
	_next_missile_id += 1

	var speed: float = fall_speed if fall_speed > 0.0 else _get_wave_fall_speed(current_wave)
	var col: Color = COLOR_GOLDEN if is_golden else COLOR_STANDARD
	var hp: int = 2 if is_golden else 1

	var node := Node3D.new()
	node.name = "Fireball_%d" % mid
	node.position = world_pos

	if ResourceLoader.exists(BOMB_GLB_PATH):
		var packed: Resource = ResourceLoader.load(BOMB_GLB_PATH)
		if packed is PackedScene:
			var bomb_inst: Node3D = (packed as PackedScene).instantiate() as Node3D
			if bomb_inst != null:
				var sc: float = 1.35 if is_golden else 1.0
				bomb_inst.scale = Vector3(sc, sc, sc)
				var stack: Array[Node] = [bomb_inst]
				while not stack.is_empty():
					var bn: Node = stack.pop_back()
					if bn is MeshInstance3D:
						(bn as MeshInstance3D).cast_shadow = (
							GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
						)
					for bc: Node in bn.get_children():
						stack.append(bc)
				node.add_child(bomb_inst)

	var body := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.62 if is_golden else 0.44
	sph.height = 1.24 if is_golden else 0.88
	sph.radial_segments = 10
	sph.rings = 5
	body.mesh = sph
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var fire_mat := BlitzHitHelper.make_neon_material(col, 2.2 if is_golden else 1.8)
	fire_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fire_mat.albedo_color = Color(col.r, col.g, col.b, 0.72)
	body.material_override = fire_mat
	node.add_child(body)

	var tail := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.04
	cone.bottom_radius = 0.48 if is_golden else 0.34
	cone.height = 1.15
	tail.mesh = cone
	tail.position = Vector3(0.0, 0.78, 0.0)
	tail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail.material_override = BlitzHitHelper.make_neon_material(Color(1.0, 0.85, 0.25, 1.0), 1.8)
	node.add_child(tail)

	var lbl := Label3D.new()
	lbl.text = "DRAGON METEOR (2)" if is_golden else "FIREBALL"
	lbl.position = Vector3(0.0, 1.35, 0.0)
	lbl.font_size = 38
	lbl.modulate = col
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	node.add_child(lbl)

	_missiles_root.add_child(node)

	_missiles.append({
		"id": mid,
		"is_golden": is_golden,
		"hp": hp,
		"max_hp": hp,
		"speed": speed,
		"color": col,
		"pos": world_pos,
		"radius": 1.05 if is_golden else 0.90,
		"screen_radius_px": 46.0 if is_golden else 38.0,
		"node": node,
		"label": lbl,
	})
	return mid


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
		shot_info, _missiles, camera, false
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
	var destroyed_count: int = 0
	for hit_rec: Dictionary in hits:
		var idx: int = _find_missile_index(int(hit_rec["id"]))
		if idx < 0:
			continue
		var res: Dictionary = _apply_missile_hit(player_id, weapon_id, idx)
		total_points += int(res["points"])
		if bool(res["destroyed"]):
			destroyed_count += 1

	return {
		"hit": true,
		"points": total_points,
		"destroyed_count": destroyed_count,
	}


func get_active_missiles() -> Array[Dictionary]:
	return _missiles.duplicate()


func get_defense_streak() -> int:
	return _defense_streak


func get_missiles_missed() -> int:
	return _missiles_missed


func get_missiles_destroyed(player_id: String) -> int:
	return int(_missiles_destroyed.get(player_id, 0))


func get_player_round_score(player_id: String) -> int:
	return int(_round_scores.get(player_id, 0))


func get_round_summary() -> Dictionary:
	return {
		"mini_game": "missile_rain",
		"scores": _round_scores.duplicate(true),
		"missiles_destroyed": _missiles_destroyed.duplicate(true),
		"shots_fired": _shots_fired.duplicate(true),
		"shots_hit": _shots_hit.duplicate(true),
		"missiles_missed": _missiles_missed,
		"final_streak": _defense_streak,
	}


func clear_missiles() -> void:
	for m: Dictionary in _missiles:
		var node: Node = m.get("node")
		if node != null and is_instance_valid(node):
			node.queue_free()
	_missiles.clear()


func _ensure_root() -> void:
	if _missiles_root == null:
		_missiles_root = Node3D.new()
		_missiles_root.name = "MissileRainTargets"
		add_child(_missiles_root)


func _compute_wave_index() -> int:
	var progress: float = _elapsed_s / maxf(duration_s, 0.01)
	if progress < 0.32:
		return 1
	if progress < 0.68:
		return 2
	return 3


func _get_wave_fall_speed(wave: int) -> float:
	match wave:
		1:
			return 2.6
		2:
			return 3.5
		_:
			return 4.5


func _get_wave_spawn_interval(wave: int) -> float:
	match wave:
		1:
			return 1.15
		2:
			return 0.85
		_:
			return 0.60


func _spawn_wave_missile() -> void:
	var x: float = _rng.randf_range(-6.6, 6.6)
	var z: float = _rng.randf_range(-22.0, -14.0)
	var golden_chance: float = 0.20 if current_wave == 1 else (0.30 if current_wave == 2 else 0.38)
	var is_golden: bool = _rng.randf() < golden_chance
	spawn_missile(is_golden, Vector3(x, SPAWN_Y, z))


func _update_missiles(dt: float) -> void:
	for i: int in range(_missiles.size() - 1, -1, -1):
		var m: Dictionary = _missiles[i]
		var pos: Vector3 = m["pos"]
		pos.y -= float(m["speed"]) * dt
		m["pos"] = pos
		var node: Node3D = m.get("node") as Node3D
		if node != null and is_instance_valid(node):
			node.position = pos
			node.rotation.y += dt * 2.2
		if pos.y <= DECK_IMPACT_Y:
			_on_missile_impacted_deck(i)


func _apply_missile_hit(player_id: String, weapon_id: String, idx: int) -> Dictionary:
	var m: Dictionary = _missiles[idx]
	var is_golden: bool = bool(m["is_golden"])
	var world_pos: Vector3 = m["pos"]
	var col: Color = m["color"]

	_shots_hit[player_id] = int(_shots_hit.get(player_id, 0)) + 1

	var dmg_hits: int = 2 if (is_golden and weapon_id == "rail") else 1
	var hp_left: int = int(m["hp"]) - dmg_hits
	m["hp"] = hp_left

	if hp_left > 0:
		var lbl: Label3D = m.get("label") as Label3D
		if lbl != null and is_instance_valid(lbl):
			lbl.text = "DRAGON METEOR (%d)" % hp_left
		hit_flash_requested.emit(world_pos, col)
		floating_text_requested.emit(world_pos, "ARMOR CRACK!", COLOR_GOLDEN)
		hitmarker_requested.emit(player_id, false)
		_send_haptic(player_id, "hit")
		_play_sfx("sfx_hit", "res://assets/audio/sfx_hit.ogg")
		return {"destroyed": false, "points": 0}

	_defense_streak += 1
	var streak_bonus: int = mini(_defense_streak - 1, MAX_STREAK_BONUS_STEPS) * STREAK_BONUS_STEP
	var base_pts: int = GOLDEN_POINTS if is_golden else STANDARD_POINTS
	var total_pts: int = base_pts + streak_bonus

	_round_scores[player_id] = int(_round_scores.get(player_id, 0)) + total_pts
	_missiles_destroyed[player_id] = int(_missiles_destroyed.get(player_id, 0)) + 1
	GameManager.record_hit(player_id, total_pts, is_golden)

	vfx_shatter_requested.emit(world_pos, col)
	hit_flash_requested.emit(world_pos, col)
	floating_text_requested.emit(
		world_pos,
		"+%d" % total_pts if streak_bonus <= 0 else "+%d (x%d)" % [total_pts, _defense_streak],
		col
	)
	hitmarker_requested.emit(player_id, is_golden)
	if is_golden:
		camera_trauma_requested.emit(0.18)
	_send_haptic(player_id, "crit" if is_golden else "hit")
	_play_sfx(
		"sfx_crit" if is_golden else "sfx_hit",
		"res://assets/audio/sfx_crit.ogg" if is_golden else "res://assets/audio/sfx_hit.ogg"
	)

	_remove_missile_at(idx)
	return {"destroyed": true, "points": total_pts}


func _on_missile_impacted_deck(idx: int) -> void:
	var m: Dictionary = _missiles[idx]
	var impact_pos: Vector3 = m["pos"]
	impact_pos.y = DECK_IMPACT_Y
	_missiles_missed += 1
	_defense_streak = 0

	for pid: String in _active_players:
		var slot: PlayerSlot = GameManager.get_slot(pid)
		if slot != null:
			slot.combo = 0
			GameManager.hud_dirty.emit(pid)
		_send_haptic(pid, "damage")

	vfx_shockwave_requested.emit(impact_pos, COLOR_IMPACT, 3.2)
	floating_text_requested.emit(
		impact_pos + Vector3(0.0, 0.8, 0.0),
		"DECK HIT! STREAK LOST",
		COLOR_IMPACT
	)
	camera_trauma_requested.emit(0.32)
	_play_sfx("sfx_damage", "res://assets/audio/sfx_damage.ogg")
	_remove_missile_at(idx)


func _find_missile_index(mid: int) -> int:
	for i: int in range(_missiles.size()):
		if int(_missiles[i]["id"]) == mid:
			return i
	return -1


func _remove_missile_at(idx: int) -> void:
	if idx < 0 or idx >= _missiles.size():
		return
	var node: Node = _missiles[idx].get("node")
	if node != null and is_instance_valid(node):
		node.queue_free()
	_missiles.remove_at(idx)


func _send_haptic(player_id: String, pattern: String) -> void:
	NetHost.send_haptic(player_id, pattern)


func _play_sfx(sfx_id: String, path: String) -> void:
	AudioDirector.play_sfx(sfx_id, path)
