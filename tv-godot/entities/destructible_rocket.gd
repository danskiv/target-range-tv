class_name DestructibleRocket
extends Node3D
## Boss Fireball projectile flying toward camera: +80 if shot down, -12 Team Shield on impact.

signal shot_down(rocket: DestructibleRocket, player_id: String)
signal impacted_camera(rocket: DestructibleRocket, shield_damage: int)

const SCORE_REWARD: int = 80
const SHIELD_DAMAGE: int = 12
const OVERDRIVE_REWARD: float = 8.0
const BOMB_GLB_PATH: String = "res://assets/models/creatures/Bomb.glb"

var rocket_uid: int = 0
var hp: int = 20
var alive: bool = true
var speed_mps: float = 6.5
var target_pos: Vector3 = Vector3(0.0, 2.0, 1.8)
var hit_radius_m: float = 0.65
var hit_radius_px: float = 34.0

var _spin_pivot: Node3D = null
var _core_mesh: MeshInstance3D = null
var _halo_mesh: MeshInstance3D = null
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
	if _spin_pivot != null:
		_spin_pivot.rotate_z(wdt * 9.5)
		_spin_pivot.rotate_x(wdt * 5.2)
	if _halo_mesh != null:
		var pulse: float = 1.0 + sin(Time.get_ticks_msec() * 0.02) * 0.14
		_halo_mesh.scale = Vector3(pulse, pulse, pulse)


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
	if _spin_pivot != null:
		return
	_spin_pivot = Node3D.new()
	_spin_pivot.name = "FireballPivot"
	add_child(_spin_pivot)

	if ResourceLoader.exists(BOMB_GLB_PATH):
		var packed: Resource = ResourceLoader.load(BOMB_GLB_PATH)
		if packed is PackedScene:
			var bomb_inst: Node3D = (packed as PackedScene).instantiate() as Node3D
			if bomb_inst != null:
				bomb_inst.scale = Vector3(0.95, 0.95, 0.95)
				_disable_shadows(bomb_inst)
				_spin_pivot.add_child(bomb_inst)

	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "FireballCore"
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sphere := SphereMesh.new()
	sphere.radius = 0.42
	sphere.height = 0.84
	sphere.radial_segments = 10
	sphere.rings = 5
	_core_mesh.mesh = sphere
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = Color(1.0, 0.38, 0.08, 1.0)
	core_mat.emission_enabled = true
	core_mat.emission = Color(1.0, 0.42, 0.05, 1.0)
	core_mat.emission_energy_multiplier = 2.6
	_core_mesh.material_override = core_mat
	_spin_pivot.add_child(_core_mesh)

	_halo_mesh = MeshInstance3D.new()
	_halo_mesh.name = "FireballAura"
	_halo_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var aura_sphere := SphereMesh.new()
	aura_sphere.radius = 0.56
	aura_sphere.height = 1.12
	aura_sphere.radial_segments = 10
	aura_sphere.rings = 5
	_halo_mesh.mesh = aura_sphere
	var aura_mat := StandardMaterial3D.new()
	aura_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	aura_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	aura_mat.albedo_color = Color(1.0, 0.55, 0.12, 0.42)
	_halo_mesh.material_override = aura_mat
	add_child(_halo_mesh)

	_flame_mesh = MeshInstance3D.new()
	_flame_mesh.name = "FlameTail"
	_flame_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var tail := CylinderMesh.new()
	tail.top_radius = 0.32
	tail.bottom_radius = 0.04
	tail.height = 0.95
	tail.radial_segments = 8
	_flame_mesh.mesh = tail
	_flame_mesh.position = Vector3(0.0, 0.0, 0.62)
	_flame_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.albedo_color = Color(1.0, 0.82, 0.22, 1.0)
	_flame_mesh.material_override = fmat
	add_child(_flame_mesh)


func _disable_shadows(root_node: Node) -> void:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for c: Node in n.get_children():
			stack.append(c)
