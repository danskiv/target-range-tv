class_name SplittingSlime
extends EnemyBase
## Gelatinous Splitting Slime: 60 HP (+120) splits into 2 Mini Slimes (30 HP, +75, 0.58x scale).

signal split_requested(pos: Vector3, color: Color)

const DEFAULT_DEF_PATH: String = "res://entities/defs/splitting_slime.tres"
const BREACH_Z_LIMIT: float = -3.8
const BREACH_ATTACK_INTERVAL_S: float = 3.2
const MINI_BASE_HP: int = 30
const MINI_SCORE_VALUE: int = 75
const LARGE_SCORE_VALUE: int = 120
const MINI_SCALE: float = 0.58

const SLIME_PALETTE: Array[Color] = [
	Color("#4ADE80"),
	Color("#C084FC"),
	Color("#38BDF8"),
]

@export var is_mini: bool = false
@export var split_count: int = 2

var slime_color: Color = Color("#4ADE80")

var _phase: float = 0.0
var _base_scale: float = 1.0
var _split_push_x: float = 0.0
var _breach_timer_s: float = 1.6
var _visual_pivot: Node3D = null
var _gel_mesh: MeshInstance3D = null
var _core_mesh: MeshInstance3D = null


func _init() -> void:
	super._init()
	_phase = float(entity_uid % 5) * 0.85
	slime_color = SLIME_PALETTE[entity_uid % SLIME_PALETTE.size()]
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func setup_as_mini(color_override: Color, push_dir_x: float, hp_scale: float = 1.0) -> void:
	is_mini = true
	split_count = 0
	slime_color = color_override
	_base_scale = MINI_SCALE
	_split_push_x = push_dir_x
	max_hp = maxi(1, int(round(float(MINI_BASE_HP) * maxf(hp_scale, 0.1))))
	hp = max_hp
	if _visual_pivot != null:
		_visual_pivot.scale = Vector3(_base_scale, _base_scale, _base_scale)
		_apply_slime_color()


func _on_setup_from_def(hp_scale: float) -> void:
	_breach_timer_s = 1.6
	if is_mini:
		_base_scale = MINI_SCALE
		max_hp = maxi(1, int(round(float(MINI_BASE_HP) * maxf(hp_scale, 0.1))))
		hp = max_hp
	else:
		_base_scale = 1.0


func _get_kill_base_score() -> int:
	if is_mini:
		return MINI_SCORE_VALUE
	return enemy_def.score_value if enemy_def != null else LARGE_SCORE_VALUE


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 2.6
	if is_mini:
		spd *= 1.25
	if position.z < BREACH_Z_LIMIT:
		position.z = minf(BREACH_Z_LIMIT, position.z + spd * world_dt)
	else:
		_breach_timer_s -= world_dt
		if _breach_timer_s <= 0.0:
			_breach_timer_s = BREACH_ATTACK_INTERVAL_S
			var dmg: int = (enemy_def.team_shield_damage if enemy_def != null else 10)
			if is_mini:
				dmg = maxi(4, int(dmg / 2))
			team_attack_landed.emit(dmg, self)

	if absf(_split_push_x) > 0.02:
		position.x += _split_push_x * world_dt
		_split_push_x = move_toward(_split_push_x, 0.0, world_dt * 3.8)

	var hop_freq: float = 4.8 if is_mini else 3.6
	var hop_sin: float = absf(sin(age_world_s * hop_freq + _phase))
	var hop_height: float = (0.72 if is_mini else 0.95) * hop_sin
	position.y = spawn_origin.y + hop_height

	if _visual_pivot != null:
		var stretch_y: float = lerpf(0.74, 1.22, hop_sin)
		var squash_xz: float = lerpf(1.20, 0.86, hop_sin)
		_visual_pivot.scale = Vector3(
			squash_xz * _base_scale,
			stretch_y * _base_scale,
			squash_xz * _base_scale
		)


func _on_killed(_killer_id: String) -> void:
	if not is_mini and split_count > 0:
		split_requested.emit(global_position, slime_color)


func get_body_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 0.65 * _base_scale, 0.0)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "nucleus",
		"world_pos": global_position + Vector3(0.0, 0.62 * _base_scale, 0.14 * _base_scale),
		"radius_m": 0.34 * _base_scale,
		"radius_px": 15.0,
	}]


func _build_visuals() -> void:
	if _visual_pivot != null:
		return
	_visual_pivot = Node3D.new()
	_visual_pivot.name = "SlimePivot"
	_visual_pivot.scale = Vector3(_base_scale, _base_scale, _base_scale)
	add_child(_visual_pivot)

	_gel_mesh = MeshInstance3D.new()
	_gel_mesh.name = "GelatinBody"
	var gel_sphere := SphereMesh.new()
	gel_sphere.radius = 0.72
	gel_sphere.height = 1.18
	gel_sphere.radial_segments = 12
	gel_sphere.rings = 6
	_gel_mesh.mesh = gel_sphere
	_gel_mesh.position = Vector3(0.0, 0.58, 0.0)
	_visual_pivot.add_child(_gel_mesh)

	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "NucleusCore"
	var core_sphere := SphereMesh.new()
	core_sphere.radius = 0.28
	core_sphere.height = 0.56
	core_sphere.radial_segments = 8
	core_sphere.rings = 4
	_core_mesh.mesh = core_sphere
	_core_mesh.position = Vector3(0.0, 0.56, 0.08)
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_pivot.add_child(_core_mesh)

	_apply_slime_color()
	_register_flash_mesh(_gel_mesh)

	var white_mat := StandardMaterial3D.new()
	white_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	white_mat.albedo_color = Color(0.98, 0.99, 1.0, 1.0)
	var pupil_mat := StandardMaterial3D.new()
	pupil_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pupil_mat.albedo_color = Color(0.05, 0.06, 0.1, 1.0)

	for side: float in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var esph := SphereMesh.new()
		esph.radius = 0.14
		esph.height = 0.28
		esph.radial_segments = 8
		esph.rings = 4
		eye.mesh = esph
		eye.position = Vector3(side * 0.24, 0.72, 0.56)
		eye.material_override = white_mat
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_visual_pivot.add_child(eye)

		var pupil := MeshInstance3D.new()
		var psph := SphereMesh.new()
		psph.radius = 0.075
		psph.height = 0.15
		psph.radial_segments = 6
		psph.rings = 3
		pupil.mesh = psph
		pupil.position = Vector3(side * 0.24, 0.72, 0.66)
		pupil.material_override = pupil_mat
		pupil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_visual_pivot.add_child(pupil)

	_create_hitbox(
		"BodyHitbox", 0.78 * _base_scale, Vector3(0.0, 0.62 * _base_scale, 0.0), "body", "body"
	)
	_create_hitbox(
		"NucleusWeakpoint",
		0.34 * _base_scale,
		Vector3(0.0, 0.62 * _base_scale, 0.14 * _base_scale),
		"weakpoint",
		"nucleus"
	)


func _apply_slime_color() -> void:
	if _gel_mesh != null:
		var gel_mat := StandardMaterial3D.new()
		gel_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		gel_mat.albedo_color = Color(slime_color.r, slime_color.g, slime_color.b, 0.76)
		gel_mat.emission_enabled = true
		gel_mat.emission = slime_color
		gel_mat.emission_energy_multiplier = 0.9
		gel_mat.roughness = 0.12
		gel_mat.metallic = 0.08
		_gel_mesh.material_override = gel_mat
		var idx: int = _flash_meshes.find(_gel_mesh)
		if idx >= 0 and idx < _flash_orig_mats.size():
			_flash_orig_mats[idx] = gel_mat
	if _core_mesh != null:
		var core_mat := StandardMaterial3D.new()
		core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		core_mat.albedo_color = slime_color.lightened(0.45)
		_core_mesh.material_override = core_mat
