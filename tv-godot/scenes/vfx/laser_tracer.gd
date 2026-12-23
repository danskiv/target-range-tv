class_name LaserTracer
extends Node3D
## Pooled 3D additive neon laser bolt from muzzle anchor to hit point.

signal finished(tracer: LaserTracer)

@export var default_duration: float = 0.09
@export var default_width: float = 0.04

var _active: bool = false
var _elapsed: float = 0.0
var _duration: float = 0.09
var _base_color: Color = Color(0.133, 0.827, 0.933, 1.0)
var _mesh_instance: MeshInstance3D
var _material: StandardMaterial3D


func _ready() -> void:
	_ensure_visuals()
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	if not _active:
		return
	_elapsed += delta
	if _elapsed >= _duration:
		deactivate()
		finished.emit(self)
		return
	var t: float = clampf(_elapsed / maxf(_duration, 0.001), 0.0, 1.0)
	var alpha: float = (1.0 - t) * (1.0 - t)
	_material.albedo_color = Color(_base_color.r, _base_color.g, _base_color.b, alpha)


func spawn(
	from_world: Vector3,
	to_world: Vector3,
	color: Color,
	width: float = -1.0,
	duration: float = -1.0
) -> void:
	_ensure_visuals()
	var beam_vec: Vector3 = to_world - from_world
	var dist: float = beam_vec.length()
	if dist < 0.01:
		dist = 0.01
		beam_vec = Vector3(0.0, 0.0, -0.01)

	var w: float = width if width > 0.0 else default_width
	_duration = duration if duration > 0.0 else default_duration
	_elapsed = 0.0
	_base_color = color
	_active = true

	global_position = (from_world + to_world) * 0.5
	var dir: Vector3 = beam_vec / dist
	var up_vec: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	look_at(to_world, up_vec)

	_mesh_instance.scale = Vector3(w, w, dist)
	_material.albedo_color = Color(color.r, color.g, color.b, 1.0)
	visible = true
	set_process(true)


func deactivate() -> void:
	_active = false
	visible = false
	set_process(false)


func _ensure_visuals() -> void:
	if _mesh_instance == null:
		_mesh_instance = get_node_or_null("BeamMesh") as MeshInstance3D
		if _mesh_instance == null:
			_mesh_instance = MeshInstance3D.new()
			_mesh_instance.name = "BeamMesh"
			add_child(_mesh_instance)
		if _mesh_instance.mesh == null:
			var box: BoxMesh = BoxMesh.new()
			box.size = Vector3(1.0, 1.0, 1.0)
			_mesh_instance.mesh = box
		_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_material.no_depth_test = false
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mesh_instance.material_override = _material
