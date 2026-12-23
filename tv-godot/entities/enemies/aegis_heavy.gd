class_name AegisHeavy
extends EnemyBase
## Armored Skeleton Brute (Skeleton_Warrior.glb 1.25x) behind Front Shield + 2.0x Skull Weakpoint.

const DEFAULT_DEF_PATH: String = "res://entities/defs/aegis_heavy.tres"
const WARRIOR_GLB_PATH: String = "res://assets/models/skeletons/Skeleton_Warrior.glb"
const BREACH_Z_LIMIT: float = -3.8
const BREACH_ATTACK_INTERVAL_S: float = 3.5

const ANIM_WALK: String = "Walking_D_Skeletons"
const ANIM_BLOCK: String = "Blocking"
const ANIM_STAGGER: String = "Hit_B"
const ANIM_DEATH: String = "Death_A"

var _breach_timer_s: float = 1.5
var _head_wp_mesh: MeshInstance3D = null
var _shield_mesh: MeshInstance3D = null
var _shield_hitbox: Area3D = null


func _init() -> void:
	super._init()
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_setup_from_def(_hp_scale: float) -> void:
	shield_active = true
	_breach_timer_s = 1.5
	play_anim(ANIM_WALK, true)


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 1.35
	if position.z < BREACH_Z_LIMIT:
		position.z = minf(BREACH_Z_LIMIT, position.z + spd * world_dt)
		if shield_stagger_remaining_s <= 0.0:
			play_anim(ANIM_WALK, true)
	else:
		if shield_stagger_remaining_s <= 0.0:
			play_anim(ANIM_BLOCK, true)
		_breach_timer_s -= world_dt
		if _breach_timer_s <= 0.0:
			_breach_timer_s = BREACH_ATTACK_INTERVAL_S
			var dmg: int = enemy_def.team_shield_damage if enemy_def != null else 20
			team_attack_landed.emit(dmg, self)


func _on_shield_staggered() -> void:
	if _shield_mesh != null:
		_shield_mesh.visible = false
	if _shield_hitbox != null:
		_shield_hitbox.set_meta("shield_active", false)
	play_anim(ANIM_STAGGER, false)


func _on_shield_restored() -> void:
	shield_active = true
	if _shield_mesh != null:
		_shield_mesh.visible = alive
	if _shield_hitbox != null:
		_shield_hitbox.set_meta("shield_active", true)
	if alive:
		play_anim(ANIM_WALK if position.z < BREACH_Z_LIMIT else ANIM_BLOCK, true)


func _on_killed(_killer_id: String) -> void:
	if _shield_mesh != null:
		_shield_mesh.visible = false
	play_anim(ANIM_DEATH, false)


func get_body_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 1.3, 0.0)


func get_shield_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 1.12, 0.96)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "head",
		"world_pos": global_position + Vector3(0.0, 2.28, 0.12),
		"radius_m": 0.44,
		"radius_px": 18.0,
	}]


func intersect_ray_candidates(ray_origin: Vector3, ray_dir: Vector3) -> Array[Dictionary]:
	if not alive:
		return []
	var dir: Vector3 = ray_dir.normalized()
	if dir.length_squared() < 0.001:
		return []
	var out: Array[Dictionary] = []

	if shield_active:
		var sh_pos: Vector3 = get_shield_world_pos()
		var d_sh: float = _ray_sphere_dist(ray_origin, dir, sh_pos, 0.95)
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
		var wp_r: float = float(wp.get("radius_m", 0.44))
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
	var d_body: float = _ray_sphere_dist(ray_origin, dir, body_pos, 0.92)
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


func _build_visuals() -> void:
	if _model_root != null or _shield_mesh != null:
		return
	var model: Node3D = _load_glb_model(
		WARRIOR_GLB_PATH,
		Vector3(1.25, 1.25, 1.25),
		Vector3.ZERO,
		Vector3.ZERO,
		true
	)
	if model != null:
		play_anim(ANIM_WALK, true)
	else:
		var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.18, 0.16, 0.2))
		var fallback := MeshInstance3D.new()
		fallback.name = "FallbackBrute"
		var hull_box := BoxMesh.new()
		hull_box.size = Vector3(1.25, 2.0, 0.9)
		fallback.mesh = hull_box
		fallback.position = Vector3(0.0, 1.15, 0.0)
		fallback.material_override = hull_mat
		add_child(fallback)
		_register_flash_mesh(fallback)

	var amber_mat: Material = _load_shared_material(MAT_EMISSIVE_AMBER_PATH, Color(0.98, 0.75, 0.14))
	_head_wp_mesh = MeshInstance3D.new()
	_head_wp_mesh.name = "SkullWeakpointHalo"
	var wp_ring := TorusMesh.new()
	wp_ring.inner_radius = 0.28
	wp_ring.outer_radius = 0.36
	wp_ring.rings = 14
	wp_ring.ring_segments = 6
	_head_wp_mesh.mesh = wp_ring
	_head_wp_mesh.position = Vector3(0.0, 2.28, 0.12)
	_head_wp_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_head_wp_mesh.material_override = amber_mat
	_head_wp_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_head_wp_mesh)

	_shield_mesh = MeshInstance3D.new()
	_shield_mesh.name = "FrontShield"
	_shield_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shield_box := BoxMesh.new()
	shield_box.size = Vector3(1.55, 1.75, 0.12)
	_shield_mesh.mesh = shield_box
	_shield_mesh.position = Vector3(0.0, 1.12, 0.96)
	var sh_mat := StandardMaterial3D.new()
	sh_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sh_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sh_mat.albedo_color = Color(0.22, 0.78, 1.0, 0.38)
	sh_mat.emission_enabled = true
	sh_mat.emission = Color(0.22, 0.78, 1.0, 1.0)
	sh_mat.emission_energy_multiplier = 1.6
	_shield_mesh.material_override = sh_mat
	_shield_mesh.visible = shield_active
	add_child(_shield_mesh)

	_shield_hitbox = _create_hitbox(
		"ShieldHitbox", 0.95, Vector3(0.0, 1.12, 0.96), "shield", "shield"
	)
	_create_hitbox("BodyHitbox", 0.92, Vector3(0.0, 1.3, 0.0), "body", "body")
	_create_hitbox(
		"SkullWeakpointHitbox", 0.44, Vector3(0.0, 2.28, 0.12), "weakpoint", "head"
	)
