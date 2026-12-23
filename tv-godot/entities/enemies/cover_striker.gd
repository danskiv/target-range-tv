class_name CoverStriker
extends EnemyBase
## Skeleton Raider (Skeleton_Rogue.glb): peeks from cover pillars with a 2.6s red Lock-On Ring.

const DEFAULT_DEF_PATH: String = "res://entities/defs/cover_striker.tres"
const ROGUE_GLB_PATH: String = "res://assets/models/skeletons/Skeleton_Rogue.glb"
const COVER_HIDE_DURATION_S: float = 1.2
const PEEK_OFFSET_X: float = 0.95

const ANIM_IDLE: String = "Idle"
const ANIM_RUN: String = "Running_A"
const ANIM_SHOOT: String = "1H_Ranged_Shoot"
const ANIM_HIT: String = "Hit_A"
const ANIM_DEATH: String = "Death_A"

var peek_direction: float = 1.0
var _cover_timer_s: float = 0.6
var _hit_anim_timer_s: float = 0.0

var _head_glow_mesh: MeshInstance3D = null
var _lock_ring_mesh: MeshInstance3D = null
var _lock_ring_mat: StandardMaterial3D = null


func _init() -> void:
	super._init()
	peek_direction = -1.0 if (entity_uid % 2 == 0) else 1.0
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_setup_from_def(_hp_scale: float) -> void:
	is_occluded_in_cover = true
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	_cover_timer_s = 0.55
	_hit_anim_timer_s = 0.0
	play_anim(ANIM_IDLE, true)


func start_peeking() -> void:
	is_occluded_in_cover = false
	lock_on_active = true
	lock_on_remaining_s = enemy_def.lock_on_duration_s if enemy_def != null else 2.6
	lock_on_damage_accum = 0
	position.x = spawn_origin.x + peek_direction * PEEK_OFFSET_X
	play_anim(ANIM_SHOOT, true)
	_update_lock_ring_visual()


func retreat_to_cover() -> void:
	is_occluded_in_cover = true
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	_cover_timer_s = COVER_HIDE_DURATION_S
	position.x = spawn_origin.x
	play_anim(ANIM_RUN, true)
	_update_lock_ring_visual()


func _on_tick_world(world_dt: float) -> void:
	if _hit_anim_timer_s > 0.0:
		_hit_anim_timer_s = maxf(0.0, _hit_anim_timer_s - world_dt)
		if _hit_anim_timer_s <= 0.0:
			play_anim(ANIM_SHOOT if lock_on_active else ANIM_IDLE, true)

	if is_occluded_in_cover:
		_cover_timer_s -= world_dt
		if _cover_timer_s <= 0.0:
			start_peeking()
		return

	if lock_on_active:
		lock_on_remaining_s = maxf(0.0, lock_on_remaining_s - world_dt)
		_update_lock_ring_visual()
		if lock_on_remaining_s <= 0.0:
			var dmg: int = enemy_def.team_shield_damage if enemy_def != null else 15
			retreat_to_cover()
			team_attack_landed.emit(dmg, self)


func _apply_damage_to_part(damage: int, part_id: String, is_crit: bool) -> int:
	var dealt: int = super._apply_damage_to_part(damage, part_id, is_crit)
	if dealt > 0 and hp > 0:
		_hit_anim_timer_s = 0.35
		play_anim(ANIM_HIT, false)
	return dealt


func _on_killed(_killer_id: String) -> void:
	play_anim(ANIM_DEATH, false)
	if _lock_ring_mesh != null:
		_lock_ring_mesh.visible = false


func _on_lock_on_interrupted() -> void:
	retreat_to_cover()


func get_lock_on_progress() -> float:
	var total: float = enemy_def.lock_on_duration_s if enemy_def != null else 2.6
	if total <= 0.0 or not lock_on_active:
		return 0.0
	return clampf(1.0 - (lock_on_remaining_s / total), 0.0, 1.0)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "head",
		"world_pos": global_position + Vector3(0.0, 1.68, 0.08),
		"radius_m": 0.32,
		"radius_px": 14.0,
	}]


func _update_lock_ring_visual() -> void:
	if _lock_ring_mesh == null:
		return
	_lock_ring_mesh.visible = lock_on_active and alive
	if not _lock_ring_mesh.visible:
		return
	var total: float = enemy_def.lock_on_duration_s if enemy_def != null else 2.6
	var ratio: float = clampf(lock_on_remaining_s / maxf(total, 0.01), 0.0, 1.0)
	var ring_scale: float = lerpf(0.25, 1.85, ratio)
	_lock_ring_mesh.scale = Vector3(ring_scale, ring_scale, 1.0)


func _build_visuals() -> void:
	if _model_root != null or _lock_ring_mesh != null:
		return
	var model: Node3D = _load_glb_model(
		ROGUE_GLB_PATH,
		Vector3(0.85, 0.85, 0.85),
		Vector3.ZERO,
		Vector3.ZERO,
		true
	)
	if model != null:
		play_anim(ANIM_SHOOT if lock_on_active else ANIM_IDLE, true)
	else:
		var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.15, 0.14, 0.18))
		var torso := MeshInstance3D.new()
		torso.name = "FallbackTorso"
		var torso_box := BoxMesh.new()
		torso_box.size = Vector3(0.75, 1.15, 0.55)
		torso.mesh = torso_box
		torso.position = Vector3(0.0, 0.95, 0.0)
		torso.material_override = hull_mat
		add_child(torso)
		_register_flash_mesh(torso)

	var mag_mat: Material = _load_shared_material(MAT_EMISSIVE_MAGENTA_PATH, Color(0.91, 0.47, 0.98))
	_head_glow_mesh = MeshInstance3D.new()
	_head_glow_mesh.name = "HeadMarker"
	var crown_ring := TorusMesh.new()
	crown_ring.inner_radius = 0.22
	crown_ring.outer_radius = 0.28
	crown_ring.rings = 12
	crown_ring.ring_segments = 6
	_head_glow_mesh.mesh = crown_ring
	_head_glow_mesh.position = Vector3(0.0, 1.72, 0.05)
	_head_glow_mesh.material_override = mag_mat
	_head_glow_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_head_glow_mesh)

	_lock_ring_mesh = MeshInstance3D.new()
	_lock_ring_mesh.name = "LockOnRing"
	_lock_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var torus := TorusMesh.new()
	torus.inner_radius = 0.72
	torus.outer_radius = 0.88
	torus.rings = 18
	torus.ring_segments = 6
	_lock_ring_mesh.mesh = torus
	_lock_ring_mesh.position = Vector3(0.0, 1.35, 0.55)
	_lock_ring_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_lock_ring_mat = StandardMaterial3D.new()
	_lock_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lock_ring_mat.albedo_color = Color(1.0, 0.14, 0.24, 1.0)
	_lock_ring_mat.emission_enabled = true
	_lock_ring_mat.emission = Color(1.0, 0.14, 0.24, 1.0)
	_lock_ring_mat.emission_energy_multiplier = 2.4
	_lock_ring_mesh.material_override = _lock_ring_mat
	_lock_ring_mesh.visible = false
	add_child(_lock_ring_mesh)

	_create_hitbox("BodyHitbox", 0.8, Vector3(0.0, 1.1, 0.0), "body", "body")
	_create_hitbox("HeadWeakpoint", 0.32, Vector3(0.0, 1.68, 0.08), "weakpoint", "head")
