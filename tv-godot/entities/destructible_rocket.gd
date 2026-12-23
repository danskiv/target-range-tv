class_name DestructibleRocket
extends Node3D
## Boss rocket flying toward camera: +80 if shot down, -12 Team Shield on impact.

signal shot_down(rocket: DestructibleRocket, player_id: String)
signal impacted_camera(rocket: DestructibleRocket, shield_damage: int)

const SCORE_REWARD: int = 80
const SHIELD_DAMAGE: int = 12
const OVERDRIVE_REWARD: float = 8.0

var rocket_uid: int = 0
var hp: int = 20
var alive: bool = true
var speed_mps: float = 6.5
var target_pos: Vector3 = Vector3(0.0, 2.0, 1.8)
var hit_radius_m: float = 0.65
var hit_radius_px: float = 34.0

var _mesh: MeshInstance3D = null
var _flame_mesh: MeshInstance3D = null


func _ready() -> void:
	_build_visuals()


func launch(from_pos: Vector3, to_pos: Vector3, move_speed: float = 6.5) -> void:
	position = from_pos
	if is_inside_tree():
		global_position = from_pos
	target_pos = to_pos
	speed_mps = maxf(1.0, move_speed)
	hp = 20
	alive = true
	if is_inside_tree():
		look_at(target_pos, Vector3.UP)


func tick_rocket(world_dt: float) -> void:
	if not alive:
		return
	var wdt: float = maxf(0.0, world_dt)
	var to_target: Vector3 = target_pos - position
	var dist: float = to_target.length()
	var step: float = speed_mps * wdt
	if dist <= maxf(0.65, step):
		alive = false
		impacted_camera.emit(self, SHIELD_DAMAGE)
		return
	position += (to_target / dist) * step
	if _mesh != null:
		_mesh.rotate_z(wdt * 9.0)


func apply_hit(damage: int, player_id: String = "") -> Dictionary:
	if not alive:
		return {"hit": false, "killed": false, "score_delta": 0}
	hp = maxi(0, hp - maxi(0, damage))
	if hp <= 0:
		alive = false
		shot_down.emit(self, player_id)
		return {
			"hit": true,
			"killed": true,
			"score_delta": SCORE_REWARD,
			"overdrive_delta": OVERDRIVE_REWARD,
		}
	return {"hit": true, "killed": false, "score_delta": 0, "overdrive_delta": 0.0}


func intersect_ray_dist(ray_origin: Vector3, ray_dir: Vector3) -> float:
	if not alive:
		return -1.0
	var dir: Vector3 = ray_dir.normalized()
	if dir.length_squared() < 0.001:
		return -1.0
	return EnemyBase._ray_sphere_dist(ray_origin, dir, position, hit_radius_m)


func _build_visuals() -> void:
	if _mesh != null:
		return
	_mesh = MeshInstance3D.new()
	_mesh.name = "RocketBody"
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.06
	cyl.bottom_radius = 0.18
	cyl.height = 0.95
	cyl.radial_segments = 8
	_mesh.mesh = cyl
	_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.25, 0.35, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.28, 0.35, 1.0)
	mat.emission_energy_multiplier = 2.2
	_mesh.material_override = mat
	add_child(_mesh)

	_flame_mesh = MeshInstance3D.new()
	_flame_mesh.name = "FlameTail"
	_flame_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sphere := SphereMesh.new()
	sphere.radius = 0.22
	sphere.height = 0.44
	sphere.radial_segments = 8
	sphere.rings = 4
	_flame_mesh.mesh = sphere
	_flame_mesh.position = Vector3(0.0, 0.0, 0.52)
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.albedo_color = Color(1.0, 0.78, 0.2, 1.0)
	_flame_mesh.material_override = fmat
	add_child(_flame_mesh)
