class_name LaserTracer
extends Node3D
## Pooled 3D gold-arcane bolt tracer from hero/muzzle anchor to hit point.

signal finished(tracer: LaserTracer)

@export var default_duration: float = 0.11
@export var default_width: float = 0.055

var _active: bool = false
var _elapsed: float = 0.0
var _duration: float = 0.11
var _base_color: Color = Color(0.961, 0.620, 0.043, 1.0)
var _mesh_instance: MeshInstance3D
var _core_mesh: MeshInstance3D
var _material: StandardMaterial3D
var _core_material: StandardMaterial3D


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
	_material.albedo_color = Color(
		_base_color.r * 1.6,
		_base_color.g * 1.6,
		_base_color.b * 1.6,
		alpha
	)
	_core_material.albedo_color = Color(1.8, 1.65, 1.25, alpha)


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
	var gold_arcane := Color(0.984, 0.749, 0.220, 1.0)
	_base_color = color.lerp(gold_arcane, 0.38)
	_active = true

	global_position = (from_world + to_world) * 0.5
	var dir: Vector3 = beam_vec / dist
	var up_vec: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	look_at(to_world, up_vec)

	_mesh_instance.scale = Vector3(w, w, dist)
	_core_mesh.scale = Vector3(w * 0.42, w * 0.42, dist)
	_material.albedo_color = Color(
		_base_color.r * 1.6,
		_base_color.g * 1.6,
		_base_color.b * 1.6,
		1.0
	)
	_core_material.albedo_color = Color(1.8, 1.65, 1.25, 1.0)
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
			var box := BoxMesh.new()
			box.size = Vector3(1.0, 1.0, 1.0)
			_mesh_instance.mesh = box
		_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if _core_mesh == null:
		_core_mesh = get_node_or_null("CoreMesh") as MeshInstance3D
		if _core_mesh == null:
			_core_mesh = MeshInstance3D.new()
			_core_mesh.name = "CoreMesh"
			_core_mesh.mesh = _mesh_instance.mesh
			add_child(_core_mesh)
		_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_material.no_depth_test = false
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mesh_instance.material_override = _material

	if _core_material == null:
		_core_material = StandardMaterial3D.new()
		_core_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_core_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_core_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_core_material.no_depth_test = false
		_core_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_core_mesh.material_override = _core_material
