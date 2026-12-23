class_name DecoyBot
extends EnemyBase
## Friendly Villager/Knight (Knight.glb) crossing fire lanes: -150 & combo reset if shot.

signal decoy_penalized(decoy: DecoyBot, shooter_id: String)
signal escaped(decoy: DecoyBot)

const DEFAULT_DEF_PATH: String = "res://entities/defs/decoy_bot.tres"
const KNIGHT_GLB_PATH: String = "res://assets/models/heroes/Knight.glb"
const ANIM_RUN: String = "Running_A"
const CROSS_BOUNDS_X: float = 8.5
const MAX_LIFETIME_S: float = 7.0

var move_direction_x: float = 1.0
var _halo_mesh: MeshInstance3D = null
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
	if _model_root != null:
		_model_root.rotation_degrees = Vector3(0.0, 72.0 if move_direction_x > 0.0 else -72.0, 0.0)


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
	if _model_root != null or _label != null:
		return
	var yaw: float = 72.0 if move_direction_x > 0.0 else -72.0
	var knight: Node3D = _load_glb_model(
		KNIGHT_GLB_PATH,
		Vector3(0.85, 0.85, 0.85),
		Vector3.ZERO,
		Vector3(0.0, yaw, 0.0),
		true
	)
	if knight != null:
		play_anim(ANIM_RUN, true)
	else:
		var fallback := MeshInstance3D.new()
		fallback.name = "FallbackKnight"
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.36
		cyl.bottom_radius = 0.44
		cyl.height = 1.55
		fallback.mesh = cyl
		fallback.position = Vector3(0.0, 0.95, 0.0)
		add_child(fallback)
		_register_flash_mesh(fallback)

	_halo_mesh = MeshInstance3D.new()
	_halo_mesh.name = "AllyGoldHalo"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.62
	torus.outer_radius = 0.78
	torus.rings = 16
	torus.ring_segments = 6
	_halo_mesh.mesh = torus
	_halo_mesh.position = Vector3(0.0, 0.08, 0.0)
	var gold_mat := StandardMaterial3D.new()
	gold_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gold_mat.albedo_color = Color(0.98, 0.78, 0.16, 1.0)
	gold_mat.emission_enabled = true
	gold_mat.emission = Color(0.98, 0.78, 0.16, 1.0)
	gold_mat.emission_energy_multiplier = 2.0
	_halo_mesh.material_override = gold_mat
	_halo_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo_mesh)

	_label = Label3D.new()
	_label.name = "AllyLabel"
	_label.text = "ALLY! HOLD FIRE"
	_label.position = Vector3(0.0, 2.35, 0.0)
	_label.font_size = 46
	_label.modulate = Color(1.0, 0.84, 0.22, 1.0)
	_label.outline_size = 8
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	add_child(_label)

	_create_hitbox("BodyHitbox", 0.78, Vector3(0.0, 1.05, 0.0), "body", "body")
