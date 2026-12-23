class_name WeaponCrate
extends Node3D
## Floating mid-arena crate allowing players to switch weapons mid-wave.

signal picked_up(crate: WeaponCrate, player_id: String, weapon_id: String)
signal expired(crate: WeaponCrate)

const PICKUP_SCORE: int = 50
const DEFAULT_LIFETIME_S: float = 16.0

var weapon_id: String = "shotgun"
var alive: bool = true
var hit_radius_m: float = 0.85
var lifetime_remaining_s: float = DEFAULT_LIFETIME_S

var _base_pos: Vector3 = Vector3.ZERO
var _age_s: float = 0.0
var _box_mesh: MeshInstance3D = null
var _label: Label3D = null


func _ready() -> void:
	_build_visuals()


func setup_crate(pos: Vector3, target_weapon_id: String) -> void:
	weapon_id = target_weapon_id
	_base_pos = pos
	position = pos
	alive = true
	_age_s = 0.0
	lifetime_remaining_s = DEFAULT_LIFETIME_S
	if _label != null:
		_label.text = weapon_id.to_upper()


func tick_crate(world_dt: float) -> void:
	if not alive:
		return
	var wdt: float = maxf(0.0, world_dt)
	_age_s += wdt
	lifetime_remaining_s -= wdt
	position = _base_pos + Vector3(0.0, sin(_age_s * 2.4) * 0.25, 0.0)
	if _box_mesh != null:
		_box_mesh.rotate_y(wdt * 1.4)
	if lifetime_remaining_s <= 0.0:
		alive = false
		expired.emit(self)


func apply_shot(player_id: String) -> Dictionary:
	if not alive:
		return {"picked_up": false, "weapon_id": weapon_id, "score_delta": 0}
	alive = false
	picked_up.emit(self, player_id, weapon_id)
	return {
		"picked_up": true,
		"weapon_id": weapon_id,
		"score_delta": PICKUP_SCORE,
	}


func intersect_ray_dist(ray_origin: Vector3, ray_dir: Vector3) -> float:
	if not alive:
		return -1.0
	var dir: Vector3 = ray_dir.normalized()
	if dir.length_squared() < 0.001:
		return -1.0
	return EnemyBase._ray_sphere_dist(ray_origin, dir, position, hit_radius_m)


func _build_visuals() -> void:
	if _box_mesh != null:
		return
	_box_mesh = MeshInstance3D.new()
	_box_mesh.name = "CrateMesh"
	_box_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var box := BoxMesh.new()
	box.size = Vector3(1.1, 0.85, 1.1)
	_box_mesh.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.13, 0.83, 0.93, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.13, 0.83, 0.93, 1.0)
	mat.emission_energy_multiplier = 1.6
	_box_mesh.material_override = mat
	add_child(_box_mesh)

	_label = Label3D.new()
	_label.name = "WeaponLabel"
	_label.text = weapon_id.to_upper()
	_label.position = Vector3(0.0, 0.85, 0.0)
	_label.font_size = 42
	_label.modulate = Color(0.98, 0.75, 0.14, 1.0)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(_label)
