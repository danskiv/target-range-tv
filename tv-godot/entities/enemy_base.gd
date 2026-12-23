class_name EnemyBase
extends Node3D
## Base 3D enemy entity obeying Mali 720p budget with world_dt, blob shadow,
## 80ms white hit-flash, animated .glb support, freeze status, crossfire, and HitResolver.

signal killed(enemy: EnemyBase, killer_id: String, score_awarded: int, was_crossfire: bool)
signal damaged(enemy: EnemyBase, attacker_id: String, damage: int, is_crit: bool)
signal team_attack_landed(damage: int, source: EnemyBase)
signal lock_on_interrupted(enemy: EnemyBase, attacker_id: String)
signal shield_staggered(enemy: EnemyBase, duration_s: float)

const HIT_FLASH_DURATION_S: float = 0.08
const CROSSFIRE_WINDOW_MS: int = 850
const FROZEN_SPEED_SCALE: float = 0.15

const MAT_DARK_HULL_PATH: String = "res://assets/materials/mat_dark_hull.tres"
const MAT_METALLIC_TRIM_PATH: String = "res://assets/materials/mat_metallic_trim.tres"
const MAT_EMISSIVE_CYAN_PATH: String = "res://assets/materials/mat_emissive_cyan.tres"
const MAT_EMISSIVE_MAGENTA_PATH: String = "res://assets/materials/mat_emissive_magenta.tres"
const MAT_EMISSIVE_AMBER_PATH: String = "res://assets/materials/mat_emissive_amber.tres"

static var _next_entity_uid: int = 1
static var _shared_flash_mat: StandardMaterial3D = null
static var _shared_freeze_mat: StandardMaterial3D = null
static var _shared_blob_mat: StandardMaterial3D = null
static var _shared_blob_mesh: QuadMesh = null

@export var enemy_def: EnemyDef = null

var entity_uid: int = 0
var hp: int = 40
var max_hp: int = 40
var alive: bool = true
var stun_remaining_s: float = 0.0
var frozen_timer: float = 0.0
var shield_stagger_remaining_s: float = 0.0
var shield_active: bool = false
var is_occluded_in_cover: bool = false
var lock_on_active: bool = false
var lock_on_remaining_s: float = 0.0
var lock_on_damage_accum: int = 0

var last_hit_by_player_id: String = ""
var last_hit_by_player_ms: int = -1
var spawn_origin: Vector3 = Vector3.ZERO
var age_world_s: float = 0.0

var _flash_remaining_s: float = 0.0
var _flash_meshes: Array[MeshInstance3D] = []
var _flash_orig_mats: Array[Material] = []
var _blob_shadow: MeshInstance3D = null
var _anim_player: AnimationPlayer = null
var _current_anim: String = ""
var _model_root: Node3D = null
var _recent_hits_ms: Dictionary = {}
var _last_crossfire_ms: int = -10000


func _init() -> void:
	entity_uid = _next_entity_uid
	_next_entity_uid += 1


func _ready() -> void:
	if enemy_def != null and max_hp == 40 and hp == 40 and enemy_def.base_hp != 40:
		setup_from_def(enemy_def, 1.0)
	_build_visuals()
	_ensure_blob_shadow()


func setup_from_def(def: EnemyDef, hp_scale: float = 1.0) -> void:
	enemy_def = def
	var base: int = def.base_hp if def != null else 40
	max_hp = maxi(1, int(round(float(base) * maxf(hp_scale, 0.1))))
	hp = max_hp
	alive = true
	stun_remaining_s = 0.0
	frozen_timer = 0.0
	shield_stagger_remaining_s = 0.0
	shield_active = def != null and def.has_front_shield
	is_occluded_in_cover = false
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	_recent_hits_ms.clear()
	last_hit_by_player_id = ""
	last_hit_by_player_ms = -1
	_refresh_tint_materials()
	_set_anim_speed(1.0)
	_on_setup_from_def(hp_scale)


func set_spawn_origin(pos: Vector3) -> void:
	spawn_origin = pos
	position = pos
	_update_blob_shadow_transform()


func is_frozen() -> bool:
	return frozen_timer > 0.0


func tick_enemy(world_dt: float, real_dt: float = -1.0) -> void:
	var vis_dt: float = real_dt if real_dt >= 0.0 else world_dt
	_tick_hit_flash(vis_dt)
	if not alive:
		return
	var raw_wdt: float = maxf(0.0, world_dt)
	var wdt: float = raw_wdt
	if frozen_timer > 0.0:
		frozen_timer = maxf(0.0, frozen_timer - raw_wdt)
		wdt = raw_wdt * FROZEN_SPEED_SCALE
		if frozen_timer <= 0.0:
			_refresh_tint_materials()
			_set_anim_speed(1.0)
			_on_freeze_ended()
		else:
			_set_anim_speed(FROZEN_SPEED_SCALE)
	elif stun_remaining_s > 0.0:
		_set_anim_speed(0.0)
	else:
		_set_anim_speed(1.0)

	age_world_s += wdt
	if shield_stagger_remaining_s > 0.0:
		shield_stagger_remaining_s = maxf(0.0, shield_stagger_remaining_s - wdt)
		if shield_stagger_remaining_s <= 0.0:
			_on_shield_restored()
	if stun_remaining_s > 0.0:
		stun_remaining_s = maxf(0.0, stun_remaining_s - wdt)
		_on_stun_tick(wdt)
		_update_blob_shadow_transform()
		return
	_on_tick_world(wdt)
	_update_blob_shadow_transform()


func apply_stun(duration_s: float) -> void:
	if not alive:
		return
	stun_remaining_s = maxf(stun_remaining_s, maxf(duration_s, 0.0))
	if enemy_def != null and enemy_def.has_front_shield:
		apply_shield_stagger(duration_s)
	if lock_on_active:
		_interrupt_lock_on("")


func apply_freeze(duration_s: float) -> void:
	if not alive or is_ally_decoy():
		return
	var dur: float = maxf(duration_s, 0.0)
	if dur <= 0.0:
		return
	var newly_frozen: bool = frozen_timer <= 0.0
	frozen_timer = maxf(frozen_timer, dur)
	if enemy_def != null and enemy_def.has_front_shield:
		apply_shield_stagger(dur)
	_refresh_tint_materials()
	_set_anim_speed(FROZEN_SPEED_SCALE)
	if newly_frozen:
		_on_freeze_started()


func apply_shield_stagger(duration_s: float = 2.0) -> void:
	if not alive:
		return
	if enemy_def == null or not enemy_def.has_front_shield:
		return
	shield_active = false
	shield_stagger_remaining_s = maxf(shield_stagger_remaining_s, maxf(duration_s, 0.0))
	_on_shield_staggered()
	shield_staggered.emit(self, shield_stagger_remaining_s)


func trigger_hit_flash() -> void:
	_flash_remaining_s = HIT_FLASH_DURATION_S
	var flash_mat: StandardMaterial3D = _get_shared_flash_mat()
	for mesh: MeshInstance3D in _flash_meshes:
		if is_instance_valid(mesh):
			mesh.material_override = flash_mat


func check_crossfire(player_id: String, now_ms: int) -> bool:
	if player_id.is_empty():
		return false
	last_hit_by_player_id = player_id
	last_hit_by_player_ms = now_ms
	var triggered: bool = false
	if now_ms - _last_crossfire_ms >= CROSSFIRE_WINDOW_MS:
		for other_id: Variant in _recent_hits_ms.keys():
			var pid_str: String = str(other_id)
			if pid_str != player_id:
				var prev_ms: int = int(_recent_hits_ms[other_id])
				if now_ms - prev_ms <= CROSSFIRE_WINDOW_MS:
					triggered = true
					break
	if triggered:
		_last_crossfire_ms = now_ms
		_recent_hits_ms.clear()
	_recent_hits_ms[player_id] = now_ms
	return triggered


func apply_hit(
	damage: int,
	hit_info: Dictionary = {},
	player_id: String = "",
	now_ms: int = -1
) -> Dictionary:
	if not alive:
		return {
			"damage_dealt": 0,
			"killed": false,
			"is_crit": false,
			"interrupted": false,
			"crossfire": false,
			"was_frozen": false,
			"score_delta": 0,
			"overdrive_delta": 0.0,
			"part_id": "",
		}
	var resolved_ms: int = now_ms if now_ms >= 0 else Time.get_ticks_msec()
	var is_crit: bool = bool(hit_info.get("is_crit", false))
	var part_id: String = str(hit_info.get("part_id", "body"))
	var was_frozen: bool = frozen_timer > 0.0 and not is_ally_decoy()
	var effective_dmg: int = maxi(0, damage) * (2 if was_frozen else 1)
	var dealt: int = _apply_damage_to_part(effective_dmg, part_id, is_crit)
	var was_crossfire: bool = false
	if not is_ally_decoy() and dealt > 0:
		was_crossfire = check_crossfire(player_id, resolved_ms)
	trigger_hit_flash()

	var interrupted: bool = false
	if lock_on_active and dealt > 0:
		lock_on_damage_accum += dealt
		var req_dmg: int = enemy_def.lock_on_interrupt_dmg if enemy_def != null else 30
		if lock_on_damage_accum >= req_dmg or hp <= 0:
			_interrupt_lock_on(player_id)
			interrupted = true

	damaged.emit(self, player_id, dealt, is_crit)

	var score_delta: int = 0
	var overdrive_delta: float = 0.0
	if interrupted and enemy_def != null:
		score_delta += enemy_def.interrupt_bonus_score
		overdrive_delta += 8.0

	var just_killed: bool = false
	if hp <= 0:
		alive = false
		just_killed = true
		var base_score: int = _get_kill_base_score()
		if base_score >= 0:
			score_delta += base_score
			if was_crossfire:
				score_delta += int(round(float(base_score) * 0.5))
		else:
			score_delta = base_score
		if enemy_def != null and not is_ally_decoy():
			overdrive_delta += enemy_def.overdrive_reward
		if was_crossfire and not is_ally_decoy():
			overdrive_delta += 12.0
		_on_killed(player_id)
		killed.emit(self, player_id, score_delta, was_crossfire)
	elif was_crossfire and not is_ally_decoy():
		score_delta += 50
		overdrive_delta += 12.0

	return {
		"damage_dealt": dealt,
		"killed": just_killed,
		"is_crit": is_crit,
		"interrupted": interrupted,
		"crossfire": was_crossfire,
		"was_frozen": was_frozen,
		"score_delta": score_delta,
		"overdrive_delta": overdrive_delta,
		"part_id": part_id,
	}


func is_ally_decoy() -> bool:
	return enemy_def != null and enemy_def.is_ally_decoy


func get_hit_targets(
	camera: Camera3D,
	_viewport_size: Vector2 = Vector2(1280.0, 720.0)
) -> Array[Dictionary]:
	if not alive or is_occluded_in_cover or camera == null:
		return []
	var out: Array[Dictionary] = []
	var body_pos: Vector3 = get_body_world_pos()
	if not camera.is_position_behind(body_pos):
		out.append({
			"id": "%d_body" % entity_uid,
			"entity_id": entity_uid,
			"enemy": self,
			"kind": "body",
			"part_id": "body",
			"shield_active": false,
			"screen_pos": camera.unproject_position(body_pos),
			"radius_px": enemy_def.hit_radius_px if enemy_def != null else 28.0,
			"distance": camera.global_position.distance_to(body_pos),
			"point": body_pos,
		})
	for wp: Dictionary in get_weakpoint_descriptors():
		var wp_pos: Vector3 = wp.get("world_pos", body_pos)
		if not camera.is_position_behind(wp_pos):
			out.append({
				"id": "%d_%s" % [entity_uid, str(wp.get("part_id", "weakpoint"))],
				"entity_id": entity_uid,
				"enemy": self,
				"kind": "weakpoint",
				"part_id": str(wp.get("part_id", "weakpoint")),
				"shield_active": false,
				"screen_pos": camera.unproject_position(wp_pos),
				"radius_px": float(wp.get("radius_px", 14.0)),
				"distance": camera.global_position.distance_to(wp_pos),
				"point": wp_pos,
			})
	if shield_active:
		var sh_pos: Vector3 = get_shield_world_pos()
		if not camera.is_position_behind(sh_pos):
			out.append({
				"id": "%d_shield" % entity_uid,
				"entity_id": entity_uid,
				"enemy": self,
				"kind": "shield",
				"part_id": "shield",
				"shield_active": true,
				"screen_pos": camera.unproject_position(sh_pos),
				"radius_px": enemy_def.hit_radius_px * 1.15 if enemy_def != null else 42.0,
				"distance": camera.global_position.distance_to(sh_pos),
				"point": sh_pos,
			})
	return out


func intersect_ray_candidates(ray_origin: Vector3, ray_dir: Vector3) -> Array[Dictionary]:
	if not alive or is_occluded_in_cover:
		return []
	var dir: Vector3 = ray_dir.normalized()
	if dir.length_squared() < 0.001:
		return []
	var out: Array[Dictionary] = []

	if shield_active:
		var sh_pos: Vector3 = get_shield_world_pos()
		var sh_r: float = (enemy_def.body_radius_m * 1.1) if enemy_def != null else 1.05
		var d_sh: float = _ray_sphere_dist(ray_origin, dir, sh_pos, sh_r)
		if d_sh >= 0.0:
			out.append({
				"id": "%d_shield" % entity_uid,
				"entity_id": entity_uid,
				"enemy": self,
				"kind": "shield",
				"part_id": "shield",
				"shield_active": true,
				"distance": d_sh,
				"point": ray_origin + dir * d_sh,
			})

	for wp: Dictionary in get_weakpoint_descriptors():
		var wp_pos: Vector3 = wp.get("world_pos", get_body_world_pos())
		var wp_r: float = float(wp.get("radius_m", 0.35))
		var d_wp: float = _ray_sphere_dist(ray_origin, dir, wp_pos, wp_r)
		if d_wp >= 0.0:
			out.append({
				"id": "%d_%s" % [entity_uid, str(wp.get("part_id", "weakpoint"))],
				"entity_id": entity_uid,
				"enemy": self,
				"kind": "weakpoint",
				"part_id": str(wp.get("part_id", "weakpoint")),
				"shield_active": false,
				"distance": d_wp,
				"point": ray_origin + dir * d_wp,
			})

	var body_pos: Vector3 = get_body_world_pos()
	var body_r: float = enemy_def.body_radius_m if enemy_def != null else 0.75
	var d_body: float = _ray_sphere_dist(ray_origin, dir, body_pos, body_r)
	if d_body >= 0.0:
		out.append({
			"id": "%d_body" % entity_uid,
			"entity_id": entity_uid,
			"enemy": self,
			"kind": "body",
			"part_id": "body",
			"shield_active": false,
			"distance": d_body,
			"point": ray_origin + dir * d_body,
		})
	return out


func get_body_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 1.1, 0.0)


func get_shield_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 1.1, 0.85)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	var wp_r_m: float = enemy_def.weakpoint_radius_m if enemy_def != null else 0.32
	if wp_r_m <= 0.0:
		return []
	var wp_r_px: float = enemy_def.weakpoint_radius_px if enemy_def != null else 14.0
	return [{
		"part_id": "weakpoint",
		"world_pos": get_body_world_pos() + Vector3(0.0, 0.35, 0.15),
		"radius_m": wp_r_m,
		"radius_px": wp_r_px,
	}]


func get_weakpoint_multiplier() -> float:
	return enemy_def.weakpoint_mult if enemy_def != null else 1.5


func play_anim(anim_name: String, loop: bool = true, speed: float = 1.0) -> void:
	if _anim_player == null or not is_instance_valid(_anim_player):
		return
	if not _anim_player.has_animation(anim_name):
		return
	var anim: Animation = _anim_player.get_animation(anim_name)
	if anim != null:
		anim.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	if _current_anim == anim_name and loop and _anim_player.is_playing():
		return
	_current_anim = anim_name
	var eff_speed: float = speed * (FROZEN_SPEED_SCALE if frozen_timer > 0.0 else 1.0)
	_anim_player.play(anim_name, 0.12, eff_speed)


func _load_glb_model(
	glb_path: String,
	model_scale: Vector3 = Vector3.ONE,
	offset: Vector3 = Vector3.ZERO,
	rot_deg: Vector3 = Vector3.ZERO,
	register_flash: bool = true
) -> Node3D:
	if not ResourceLoader.exists(glb_path):
		return null
	var packed: Resource = ResourceLoader.load(glb_path)
	if not (packed is PackedScene):
		return null
	var inst: Node3D = (packed as PackedScene).instantiate() as Node3D
	if inst == null:
		return null
	inst.name = "ModelGLB"
	inst.scale = model_scale
	inst.position = offset
	inst.rotation_degrees = rot_deg
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is AnimationPlayer and _anim_player == null:
			_anim_player = node as AnimationPlayer
		elif node is MeshInstance3D:
			var mi: MeshInstance3D = node as MeshInstance3D
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if register_flash:
				_register_flash_mesh(mi)
		for child: Node in node.get_children():
			stack.append(child)
	add_child(inst)
	_model_root = inst
	return inst


func _set_anim_speed(speed_val: float) -> void:
	if _anim_player != null and is_instance_valid(_anim_player):
		_anim_player.speed_scale = speed_val


func _get_kill_base_score() -> int:
	return enemy_def.score_value if enemy_def != null else 100


func _apply_damage_to_part(damage: int, _part_id: String, _is_crit: bool) -> int:
	var dealt: int = mini(hp, damage)
	hp = maxi(0, hp - damage)
	return dealt


func _interrupt_lock_on(attacker_id: String) -> void:
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	_on_lock_on_interrupted()
	lock_on_interrupted.emit(self, attacker_id)


func _on_setup_from_def(_hp_scale: float) -> void:
	pass


func _build_visuals() -> void:
	pass


func _on_tick_world(_world_dt: float) -> void:
	pass


func _on_stun_tick(_world_dt: float) -> void:
	pass


func _on_freeze_started() -> void:
	pass


func _on_freeze_ended() -> void:
	pass


func _on_shield_staggered() -> void:
	pass


func _on_shield_restored() -> void:
	if enemy_def != null and enemy_def.has_front_shield:
		shield_active = true


func _on_lock_on_interrupted() -> void:
	pass


func _on_killed(_killer_id: String) -> void:
	pass


func _register_flash_mesh(mesh: MeshInstance3D) -> void:
	if mesh == null:
		return
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flash_meshes.append(mesh)
	_flash_orig_mats.append(mesh.material_override)


func _create_hitbox(
	hb_name: String,
	radius: float,
	local_offset: Vector3,
	kind: String,
	part_id: String
) -> Area3D:
	var area := Area3D.new()
	area.name = hb_name
	area.position = local_offset
	area.collision_layer = 1
	area.collision_mask = 0
	area.set_meta("entity_id", entity_uid)
	area.set_meta("enemy", self)
	area.set_meta("part_id", part_id)
	if kind == "weakpoint":
		area.add_to_group("weakpoint")
		area.set_meta("is_weakpoint", true)
	elif kind == "shield":
		area.add_to_group("shield")
		area.set_meta("is_shield", true)
		area.set_meta("shield_active", shield_active)
	var col := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(0.15, radius)
	col.shape = sphere
	area.add_child(col)
	add_child(area)
	return area


func _load_shared_material(path: String, fallback_color: Color) -> Material:
	if ResourceLoader.exists(path):
		var res: Resource = ResourceLoader.load(path)
		if res is Material:
			return res as Material
	var mat := StandardMaterial3D.new()
	mat.albedo_color = fallback_color
	return mat


func _ensure_blob_shadow() -> void:
	if _blob_shadow != null:
		return
	_blob_shadow = MeshInstance3D.new()
	_blob_shadow.name = "BlobShadow"
	_blob_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _shared_blob_mesh == null:
		_shared_blob_mesh = QuadMesh.new()
		_shared_blob_mesh.size = Vector2(1.8, 1.8)
	_blob_shadow.mesh = _shared_blob_mesh
	if _shared_blob_mat == null:
		_shared_blob_mat = StandardMaterial3D.new()
		_shared_blob_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shared_blob_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_shared_blob_mat.albedo_color = Color(0.01, 0.02, 0.05, 0.55)
	_blob_shadow.material_override = _shared_blob_mat
	_blob_shadow.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	add_child(_blob_shadow)
	_update_blob_shadow_transform()


func _update_blob_shadow_transform() -> void:
	if _blob_shadow == null:
		return
	_blob_shadow.position = Vector3(0.0, -position.y + 0.03, 0.0)


func _tick_hit_flash(dt: float) -> void:
	if _flash_remaining_s <= 0.0:
		return
	_flash_remaining_s = maxf(0.0, _flash_remaining_s - maxf(0.0, dt))
	if _flash_remaining_s <= 0.0:
		_refresh_tint_materials()


func _refresh_tint_materials() -> void:
	if _flash_remaining_s > 0.0:
		var flash_mat: StandardMaterial3D = _get_shared_flash_mat()
		for mesh: MeshInstance3D in _flash_meshes:
			if is_instance_valid(mesh):
				mesh.material_override = flash_mat
		return
	if frozen_timer > 0.0:
		var freeze_mat: StandardMaterial3D = _get_shared_freeze_mat()
		for mesh: MeshInstance3D in _flash_meshes:
			if is_instance_valid(mesh):
				mesh.material_override = freeze_mat
		return
	for i: int in range(_flash_meshes.size()):
		var mesh: MeshInstance3D = _flash_meshes[i]
		if is_instance_valid(mesh):
			mesh.material_override = _flash_orig_mats[i]


static func _get_shared_flash_mat() -> StandardMaterial3D:
	if _shared_flash_mat == null:
		_shared_flash_mat = StandardMaterial3D.new()
		_shared_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shared_flash_mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		_shared_flash_mat.emission_enabled = true
		_shared_flash_mat.emission = Color(1.0, 1.0, 1.0, 1.0)
		_shared_flash_mat.emission_energy_multiplier = 2.5
	return _shared_flash_mat


static func _get_shared_freeze_mat() -> StandardMaterial3D:
	if _shared_freeze_mat == null:
		_shared_freeze_mat = StandardMaterial3D.new()
		_shared_freeze_mat.albedo_color = Color(0.45, 0.88, 1.0, 1.0)
		_shared_freeze_mat.emission_enabled = true
		_shared_freeze_mat.emission = Color(0.22, 0.78, 1.0, 1.0)
		_shared_freeze_mat.emission_energy_multiplier = 1.1
		_shared_freeze_mat.roughness = 0.15
	return _shared_freeze_mat


static func _ray_sphere_dist(
	origin: Vector3,
	dir: Vector3,
	center: Vector3,
	radius: float
) -> float:
	var oc: Vector3 = origin - center
	var b: float = oc.dot(dir)
	var c: float = oc.dot(oc) - radius * radius
	var disc: float = b * b - c
	if disc < 0.0:
		return -1.0
	var sqrt_d: float = sqrt(disc)
	var t: float = -b - sqrt_d
	if t >= 0.0:
		return t
	t = -b + sqrt_d
	if t >= 0.0:
		return t
	return -1.0
