class_name CameraRig
extends Node3D
## Dynamic parallax camera rig with decoupled trauma screen-shake.
##
## Follows the average aim of connected players with smooth exponential
## damping while isolating trauma shake onto a child ShakePivot so aim
## raycasts never suffer shake-induced bias.

@export var max_offset: Vector2 = Vector2(0.85, 0.45)
@export var max_rot_deg: Vector2 = Vector2(4.0, 2.5)
@export var parallax_speed: float = 6.5
@export var trauma_decay: float = 2.6
@export var max_shake_offset: Vector2 = Vector2(0.18, 0.14)
@export var max_shake_roll_deg: float = 2.2
@export var camera_fov: float = 55.0

var target_offset: Vector2 = Vector2.ZERO
var target_rot_deg: Vector2 = Vector2.ZERO

var _base_origin: Vector3 = Vector3(0.0, 2.2, 2.5)
var _mean_aim: Vector2 = Vector2(0.5, 0.5)
var _has_external_aim: bool = false
var _trauma: float = 0.0
var _shake_time: float = 0.0

var _parallax_pivot: Node3D
var _aim_ref_camera: Camera3D
var _shake_pivot: Node3D
var _main_camera: Camera3D


func _ready() -> void:
	_ensure_rig_nodes()
	_base_origin = position


func _process(delta: float) -> void:
	var real_dt: float = clampf(delta, 0.0, 0.1)
	_update_mean_aim_from_game_manager()

	var centered: Vector2 = (_mean_aim - Vector2(0.5, 0.5)) * 2.0
	target_offset = Vector2(centered.x * max_offset.x, -centered.y * max_offset.y)
	target_rot_deg = Vector2(-centered.y * max_rot_deg.y, -centered.x * max_rot_deg.x)

	var alpha: float = 1.0 - exp(-parallax_speed * real_dt)
	_parallax_pivot.position.x = lerpf(_parallax_pivot.position.x, target_offset.x, alpha)
	_parallax_pivot.position.y = lerpf(_parallax_pivot.position.y, target_offset.y, alpha)
	_parallax_pivot.rotation_degrees.x = lerpf(
		_parallax_pivot.rotation_degrees.x, target_rot_deg.x, alpha
	)
	_parallax_pivot.rotation_degrees.y = lerpf(
		_parallax_pivot.rotation_degrees.y, target_rot_deg.y, alpha
	)

	_update_shake(real_dt)


func set_mean_aim(norm_pos: Vector2) -> void:
	_mean_aim = Vector2(clampf(norm_pos.x, 0.0, 1.0), clampf(norm_pos.y, 0.0, 1.0))
	_has_external_aim = true


func clear_external_aim() -> void:
	_has_external_aim = false


func add_trauma(amount: float) -> void:
	_trauma = clampf(_trauma + maxf(amount, 0.0), 0.0, 1.0)


func reset_parallax() -> void:
	_mean_aim = Vector2(0.5, 0.5)
	_trauma = 0.0
	if _parallax_pivot != null:
		_parallax_pivot.position = Vector3.ZERO
		_parallax_pivot.rotation_degrees = Vector3.ZERO
	if _shake_pivot != null:
		_shake_pivot.position = Vector3.ZERO
		_shake_pivot.rotation_degrees = Vector3.ZERO


func get_camera() -> Camera3D:
	_ensure_rig_nodes()
	return _main_camera


func get_reference_camera() -> Camera3D:
	_ensure_rig_nodes()
	return _aim_ref_camera


func project_aim_ray(norm_pos: Vector2) -> Dictionary:
	_ensure_rig_nodes()
	var clamped: Vector2 = Vector2(clampf(norm_pos.x, 0.0, 1.0), clampf(norm_pos.y, 0.0, 1.0))
	var viewport: Viewport = get_viewport()
	if viewport == null or not _aim_ref_camera.is_inside_tree():
		return {
			"origin": _parallax_pivot.global_position,
			"direction": -_parallax_pivot.global_transform.basis.z.normalized(),
		}
	var vp_size: Vector2 = viewport.get_visible_rect().size
	var screen_pos: Vector2 = Vector2(clamped.x * vp_size.x, clamped.y * vp_size.y)
	return {
		"origin": _aim_ref_camera.project_ray_origin(screen_pos),
		"direction": _aim_ref_camera.project_ray_normal(screen_pos).normalized(),
	}


func get_player_muzzle_world(norm_pos: Vector2, bottom_offset_x: float = 0.0) -> Vector3:
	_ensure_rig_nodes()
	var clamped: Vector2 = Vector2(clampf(norm_pos.x, 0.0, 1.0), clampf(norm_pos.y, 0.0, 1.0))
	var basis: Basis = _aim_ref_camera.global_transform.basis
	var origin: Vector3 = _aim_ref_camera.global_position
	var x_span: float = (clamped.x - 0.5) * 1.4 + bottom_offset_x
	return origin + basis.x * x_span - basis.y * 0.68 - basis.z * 1.1


func unproject_world_position(world_pos: Vector3) -> Vector2:
	_ensure_rig_nodes()
	if not _aim_ref_camera.is_inside_tree():
		return Vector2.ZERO
	return _aim_ref_camera.unproject_position(world_pos)


func is_world_behind_camera(world_pos: Vector3) -> bool:
	_ensure_rig_nodes()
	return _aim_ref_camera.is_position_behind(world_pos)


func _ensure_rig_nodes() -> void:
	if _parallax_pivot == null:
		_parallax_pivot = get_node_or_null("ParallaxPivot") as Node3D
		if _parallax_pivot == null:
			_parallax_pivot = Node3D.new()
			_parallax_pivot.name = "ParallaxPivot"
			add_child(_parallax_pivot)

	if _aim_ref_camera == null:
		_aim_ref_camera = _parallax_pivot.get_node_or_null("AimReferenceCamera") as Camera3D
		if _aim_ref_camera == null:
			_aim_ref_camera = Camera3D.new()
			_aim_ref_camera.name = "AimReferenceCamera"
			_parallax_pivot.add_child(_aim_ref_camera)
		_aim_ref_camera.current = false
		_aim_ref_camera.fov = camera_fov
		_aim_ref_camera.near = 0.1
		_aim_ref_camera.far = 120.0

	if _shake_pivot == null:
		_shake_pivot = _parallax_pivot.get_node_or_null("ShakePivot") as Node3D
		if _shake_pivot == null:
			_shake_pivot = Node3D.new()
			_shake_pivot.name = "ShakePivot"
			_parallax_pivot.add_child(_shake_pivot)

	if _main_camera == null:
		_main_camera = _shake_pivot.get_node_or_null("Camera3D") as Camera3D
		if _main_camera == null:
			_main_camera = Camera3D.new()
			_main_camera.name = "Camera3D"
			_shake_pivot.add_child(_main_camera)
		_main_camera.current = true
		_main_camera.fov = camera_fov
		_main_camera.near = 0.1
		_main_camera.far = 120.0


func _update_shake(real_dt: float) -> void:
	if _trauma <= 0.001:
		_trauma = 0.0
		_shake_pivot.position = Vector3.ZERO
		_shake_pivot.rotation_degrees = Vector3.ZERO
		return

	_shake_time += real_dt * 38.0
	var shake: float = _trauma * _trauma
	var ox: float = sin(_shake_time * 1.37) * cos(_shake_time * 0.73) * max_shake_offset.x * shake
	var oy: float = cos(_shake_time * 1.71) * sin(_shake_time * 0.91) * max_shake_offset.y * shake
	var roll: float = sin(_shake_time * 2.13) * max_shake_roll_deg * shake

	_shake_pivot.position = Vector3(ox, oy, 0.0)
	_shake_pivot.rotation_degrees = Vector3(0.0, 0.0, roll)
	_trauma = maxf(0.0, _trauma - trauma_decay * real_dt)


func _update_mean_aim_from_game_manager() -> void:
	if _has_external_aim:
		return
	var gm: Node = get_node_or_null("/root/GameManager")
	if gm == null:
		return
	var players_var: Variant = gm.get("players")
	if not (players_var is Dictionary):
		return
	var players: Dictionary = players_var
	var sum_aim: Vector2 = Vector2.ZERO
	var count: int = 0
	for slot_val in players.values():
		if slot_val == null:
			continue
		var connected: Variant = slot_val.get("connected")
		if connected is bool and not connected:
			continue
		var aim_val: Variant = slot_val.get("aim_norm")
		if aim_val is Vector2:
			sum_aim += aim_val
			count += 1
	if count > 0:
		_mean_aim = (sum_aim / float(count)).clamp(Vector2.ZERO, Vector2.ONE)
	else:
		_mean_aim = Vector2(0.5, 0.5)
