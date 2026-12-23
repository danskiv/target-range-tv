class_name DecoyBot
extends EnemyBase
## Friendly ALLY hologram crossing fire lanes; shooting it penalizes -150 & resets combo.

signal decoy_penalized(decoy: DecoyBot, shooter_id: String)
signal escaped(decoy: DecoyBot)

const DEFAULT_DEF_PATH: String = "res://entities/defs/decoy_bot.tres"
const CROSS_BOUNDS_X: float = 8.5
const MAX_LIFETIME_S: float = 7.0

var move_direction_x: float = 1.0
var _body_mesh: MeshInstance3D = null
var _label: Label3D = null


func _init() -> void:
	super._init()
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func set_spawn_origin(pos: Vector3) -> void:
	super.set_spawn_origin(pos)
	move_direction_x = 1.0 if pos.x <= 0.0 else -1.0


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 2.8
	position.x += move_direction_x * spd * world_dt
	if absf(position.x) > CROSS_BOUNDS_X or age_world_s >= MAX_LIFETIME_S:
		alive = false
		escaped.emit(self)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return []


func _on_killed(killer_id: String) -> void:
	decoy_penalized.emit(self, killer_id)


func _build_visuals() -> void:
	if _body_mesh != null:
		return
	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "HologramHull"
	_body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.36
	cyl.bottom_radius = 0.44
	cyl.height = 1.55
	cyl.radial_segments = 8
	_body_mesh.mesh = cyl
	_body_mesh.position = Vector3(0.0, 0.95, 0.0)
	var holo_mat := StandardMaterial3D.new()
	holo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	holo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	holo_mat.albedo_color = Color(0.29, 0.87, 0.5, 0.58)
	holo_mat.emission_enabled = true
	holo_mat.emission = Color(0.29, 0.87, 0.5, 1.0)
	holo_mat.emission_energy_multiplier = 1.8
	_body_mesh.material_override = holo_mat
	add_child(_body_mesh)
	_register_flash_mesh(_body_mesh)

	_label = Label3D.new()
	_label.name = "AllyLabel"
	_label.text = "ALLY"
	_label.position = Vector3(0.0, 2.05, 0.0)
	_label.font_size = 48
	_label.modulate = Color(0.29, 0.87, 0.5, 1.0)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(_label)

	_create_hitbox("BodyHitbox", 0.78, Vector3(0.0, 1.05, 0.0), "body", "body")
