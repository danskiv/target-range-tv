class_name ScoutDrone
extends EnemyBase
## Fast sine/figure-8 flying Venom Wasp (Wasp.glb) across mid/upper Z-lanes.

const DEFAULT_DEF_PATH: String = "res://entities/defs/scout_drone.tres"
const WASP_GLB_PATH: String = "res://assets/models/creatures/Wasp.glb"
const ANIM_FLY: String = "WaspArmature|Wasp_Flying"
const ANIM_ATTACK: String = "WaspArmature|Wasp_Attack"
const ANIM_DEATH: String = "WaspArmature|Wasp_Death"

var _phase: float = 0.0
var _attack_timer_s: float = 8.5
var _attack_anim_timer_s: float = 0.0
var _eye_mesh: MeshInstance3D = null


func _init() -> void:
	super._init()
	_phase = float(entity_uid % 7) * 0.9
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_setup_from_def(_hp_scale: float) -> void:
	_attack_timer_s = 8.5
	_attack_anim_timer_s = 0.0
	play_anim(ANIM_FLY, true)


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 4.2
	var freq: float = spd * 0.45
	var t: float = age_world_s * freq + _phase
	position.x = spawn_origin.x + sin(t) * 2.5
	position.y = spawn_origin.y + sin(t * 2.0) * 0.65
	position.z = spawn_origin.z + cos(t * 0.5) * 0.8

	if _attack_anim_timer_s > 0.0:
		_attack_anim_timer_s = maxf(0.0, _attack_anim_timer_s - world_dt)
		if _attack_anim_timer_s <= 0.0:
			play_anim(ANIM_FLY, true)

	_attack_timer_s -= world_dt
	if _attack_timer_s <= 0.0:
		_attack_timer_s = 8.5
		_attack_anim_timer_s = 0.65
		play_anim(ANIM_ATTACK, false)
		var dmg: int = enemy_def.team_shield_damage if enemy_def != null else 8
		team_attack_landed.emit(dmg, self)


func _on_killed(_killer_id: String) -> void:
	play_anim(ANIM_DEATH, false)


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
	if _model_root != null or _eye_mesh != null:
		return
	var wasp_model: Node3D = _load_glb_model(
		WASP_GLB_PATH,
		Vector3(0.45, 0.45, 0.45),
		Vector3(0.0, -0.92, 0.0),
		Vector3(0.0, -90.0, 0.0),
		true
	)
	if wasp_model != null:
		play_anim(ANIM_FLY, true)
	else:
		var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.08, 0.18, 0.12))
		var fallback := MeshInstance3D.new()
		fallback.name = "FallbackWasp"
		var body_prism := SphereMesh.new()
		body_prism.radius = 0.48
		body_prism.height = 0.64
		fallback.mesh = body_prism
		fallback.material_override = hull_mat
		add_child(fallback)
		_register_flash_mesh(fallback)

	_eye_mesh = MeshInstance3D.new()
	_eye_mesh.name = "VenomCore"
	var eye_sphere := SphereMesh.new()
	eye_sphere.radius = 0.15
	eye_sphere.height = 0.3
	eye_sphere.radial_segments = 8
	eye_sphere.rings = 4
	_eye_mesh.mesh = eye_sphere
	_eye_mesh.position = Vector3(0.0, 0.05, 0.36)
	var venom_mat := StandardMaterial3D.new()
	venom_mat.albedo_color = Color(0.55, 1.0, 0.2, 1.0)
	venom_mat.emission_enabled = true
	venom_mat.emission = Color(0.55, 1.0, 0.2, 1.0)
	venom_mat.emission_energy_multiplier = 2.0
	_eye_mesh.material_override = venom_mat
	_eye_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_eye_mesh)

	_create_hitbox("BodyHitbox", 0.72, Vector3.ZERO, "body", "body")
	_create_hitbox("EyeWeakpoint", 0.32, Vector3(0.0, 0.0, 0.35), "weakpoint", "eye_core")
