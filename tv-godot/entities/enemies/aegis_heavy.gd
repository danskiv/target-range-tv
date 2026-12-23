class_name AegisHeavy
extends EnemyBase
## Heavy advancing unit behind a Front Energy Shield with a 2.0x shoulder weakpoint.

const DEFAULT_DEF_PATH: String = "res://entities/defs/aegis_heavy.tres"
const BREACH_Z_LIMIT: float = -3.8
const BREACH_ATTACK_INTERVAL_S: float = 3.5

var _breach_timer_s: float = 1.5
var _body_mesh: MeshInstance3D = null
var _shoulder_wp_mesh: MeshInstance3D = null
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


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 1.35
	if position.z < BREACH_Z_LIMIT:
		position.z = minf(BREACH_Z_LIMIT, position.z + spd * world_dt)
	else:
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


func _on_shield_restored() -> void:
	shield_active = true
	if _shield_mesh != null:
		_shield_mesh.visible = alive
	if _shield_hitbox != null:
		_shield_hitbox.set_meta("shield_active", true)


func get_shield_world_pos() -> Vector3:
	return global_position + Vector3(-0.15, 1.05, 0.92)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "shoulder_core",
		"world_pos": global_position + Vector3(1.15, 1.75, 0.12),
		"radius_m": 0.42,
		"radius_px": 16.0,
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
		var wp_r: float = float(wp.get("radius_m", 0.42))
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
	var d_body: float = _ray_sphere_dist(ray_origin, dir, body_pos, 0.85)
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
	if _body_mesh != null:
		return
	var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.06, 0.09, 0.16))
	var amber_mat: Material = _load_shared_material(MAT_EMISSIVE_AMBER_PATH, Color(0.98, 0.75, 0.14))

	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "HeavyHull"
	var hull_box := BoxMesh.new()
	hull_box.size = Vector3(1.25, 1.85, 0.9)
	_body_mesh.mesh = hull_box
	_body_mesh.position = Vector3(0.0, 1.05, 0.0)
	_body_mesh.material_override = hull_mat
	add_child(_body_mesh)
	_register_flash_mesh(_body_mesh)

	_shoulder_wp_mesh = MeshInstance3D.new()
	_shoulder_wp_mesh.name = "ShoulderWeakpoint"
	var wp_sphere := SphereMesh.new()
	wp_sphere.radius = 0.34
	wp_sphere.height = 0.68
	wp_sphere.radial_segments = 8
	wp_sphere.rings = 4
	_shoulder_wp_mesh.mesh = wp_sphere
	_shoulder_wp_mesh.position = Vector3(1.15, 1.75, 0.12)
	_shoulder_wp_mesh.material_override = amber_mat
	_shoulder_wp_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_shoulder_wp_mesh)

	_shield_mesh = MeshInstance3D.new()
	_shield_mesh.name = "FrontShield"
	_shield_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shield_box := BoxMesh.new()
	shield_box.size = Vector3(1.45, 1.85, 0.12)
	_shield_mesh.mesh = shield_box
	_shield_mesh.position = Vector3(-0.15, 1.05, 0.92)
	var sh_mat := StandardMaterial3D.new()
	sh_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sh_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sh_mat.albedo_color = Color(0.13, 0.83, 0.93, 0.42)
	sh_mat.emission_enabled = true
	sh_mat.emission = Color(0.13, 0.83, 0.93, 1.0)
	sh_mat.emission_energy_multiplier = 1.6
	_shield_mesh.material_override = sh_mat
	_shield_mesh.visible = shield_active
	add_child(_shield_mesh)

	_shield_hitbox = _create_hitbox(
		"ShieldHitbox", 0.95, Vector3(-0.15, 1.05, 0.92), "shield", "shield"
	)
	_create_hitbox("BodyHitbox", 0.85, Vector3(0.0, 1.1, 0.0), "body", "body")
	_create_hitbox(
		"ShoulderWeakpointHitbox", 0.42, Vector3(1.15, 1.75, 0.12), "weakpoint", "shoulder_core"
	)
