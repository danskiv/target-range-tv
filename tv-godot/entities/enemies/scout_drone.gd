class_name ScoutDrone
extends EnemyBase
## Fast sine/figure-8 flying drone across mid/upper Z-lanes.

const DEFAULT_DEF_PATH: String = "res://entities/defs/scout_drone.tres"

var _phase: float = 0.0
var _attack_timer_s: float = 8.5
var _body_mesh: MeshInstance3D = null
var _wing_l: MeshInstance3D = null
var _wing_r: MeshInstance3D = null
var _eye_mesh: MeshInstance3D = null


func _init() -> void:
	super._init()
	_phase = float(entity_uid % 7) * 0.9
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 4.2
	var freq: float = spd * 0.45
	var t: float = age_world_s * freq + _phase
	position.x = spawn_origin.x + sin(t) * 2.5
	position.y = spawn_origin.y + sin(t * 2.0) * 0.65
	position.z = spawn_origin.z + cos(t * 0.5) * 0.8

	_attack_timer_s -= world_dt
	if _attack_timer_s <= 0.0:
		_attack_timer_s = 8.5
		var dmg: int = enemy_def.team_shield_damage if enemy_def != null else 8
		team_attack_landed.emit(dmg, self)


func get_body_world_pos() -> Vector3:
	return global_position


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "eye_core",
		"world_pos": global_position + Vector3(0.0, 0.0, 0.35),
		"radius_m": 0.32,
		"radius_px": 14.0,
	}]


func _build_visuals() -> void:
	if _body_mesh != null:
		return
	var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.08, 0.12, 0.2))
	var trim_mat: Material = _load_shared_material(MAT_METALLIC_TRIM_PATH, Color(0.2, 0.28, 0.4))
	var cyan_mat: Material = _load_shared_material(MAT_EMISSIVE_CYAN_PATH, Color(0.13, 0.83, 0.93))

	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "Hull"
	var body_prism := SphereMesh.new()
	body_prism.radius = 0.48
	body_prism.height = 0.64
	body_prism.radial_segments = 6
	body_prism.rings = 3
	_body_mesh.mesh = body_prism
	_body_mesh.material_override = hull_mat
	add_child(_body_mesh)
	_register_flash_mesh(_body_mesh)

	_wing_l = MeshInstance3D.new()
	_wing_l.name = "LeftWing"
	var wing_box := BoxMesh.new()
	wing_box.size = Vector3(0.75, 0.1, 0.38)
	_wing_l.mesh = wing_box
	_wing_l.position = Vector3(-0.68, 0.08, 0.0)
	_wing_l.rotation_degrees = Vector3(0.0, 0.0, -14.0)
	_wing_l.material_override = trim_mat
	add_child(_wing_l)
	_register_flash_mesh(_wing_l)

	_wing_r = MeshInstance3D.new()
	_wing_r.name = "RightWing"
	_wing_r.mesh = wing_box
	_wing_r.position = Vector3(0.68, 0.08, 0.0)
	_wing_r.rotation_degrees = Vector3(0.0, 0.0, 14.0)
	_wing_r.material_override = trim_mat
	add_child(_wing_r)
	_register_flash_mesh(_wing_r)

	_eye_mesh = MeshInstance3D.new()
	_eye_mesh.name = "EyeCore"
	var eye_sphere := SphereMesh.new()
	eye_sphere.radius = 0.2
	eye_sphere.height = 0.4
	eye_sphere.radial_segments = 8
	eye_sphere.rings = 4
	_eye_mesh.mesh = eye_sphere
	_eye_mesh.position = Vector3(0.0, 0.0, 0.36)
	_eye_mesh.material_override = cyan_mat
	_eye_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_eye_mesh)

	_create_hitbox("BodyHitbox", 0.72, Vector3.ZERO, "body", "body")
	_create_hitbox("EyeWeakpoint", 0.32, Vector3(0.0, 0.0, 0.35), "weakpoint", "eye_core")
