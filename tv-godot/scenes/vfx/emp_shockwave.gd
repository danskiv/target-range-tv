class_name EmpShockwave
extends Node3D
## Expanding additive arcane-fire rune ring + core flash over 0.45s.

signal finished(shockwave: EmpShockwave)

@export var default_duration: float = 0.45
@export var default_radius: float = 4.0

var _active: bool = false
var _elapsed: float = 0.0
var _duration: float = 0.45
var _max_radius: float = 4.0
var _base_color: Color = Color(0.961, 0.620, 0.043, 1.0)

var _ring_mesh: MeshInstance3D
var _core_mesh: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _core_mat: StandardMaterial3D


func _ready() -> void:
	_ensure_meshes()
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
	var ease_out: float = 1.0 - pow(1.0 - t, 3.0)
	var r: float = lerpf(0.25, _max_radius, ease_out)
	var ring_alpha: float = (1.0 - t) * 0.95
	var core_alpha: float = maxf(0.0, 1.0 - t * 2.2)

	_ring_mesh.scale = Vector3(r, 1.0, r)
	_core_mesh.scale = Vector3.ONE * lerpf(0.4, _max_radius * 0.65, ease_out)
	_ring_mat.albedo_color = Color(
		_base_color.r * 1.4, _base_color.g * 1.4, _base_color.b * 1.4, ring_alpha
	)
	_core_mat.albedo_color = Color(1.0, 0.92, 0.72, core_alpha * 0.7)


func trigger(
	world_pos: Vector3,
	color: Color = Color(0.961, 0.620, 0.043, 1.0),
	max_radius: float = -1.0,
	duration: float = -1.0
) -> void:
	_ensure_meshes()
	global_position = world_pos
	_base_color = color.lerp(Color(0.961, 0.620, 0.043, 1.0), 0.25)
	_max_radius = max_radius if max_radius > 0.0 else default_radius
	_duration = duration if duration > 0.0 else default_duration
	_elapsed = 0.0
	_active = true
	_ring_mesh.scale = Vector3(0.25, 1.0, 0.25)
	_core_mesh.scale = Vector3.ONE * 0.4
	_ring_mat.albedo_color = Color(
		_base_color.r * 1.4, _base_color.g * 1.4, _base_color.b * 1.4, 0.95
	)
	_core_mat.albedo_color = Color(1.0, 0.92, 0.72, 0.7)
	visible = true
	set_process(true)


func deactivate() -> void:
	_active = false
	visible = false
	set_process(false)


func _ensure_meshes() -> void:
	if _ring_mesh == null:
		_ring_mesh = get_node_or_null("ShockRing") as MeshInstance3D
		if _ring_mesh == null:
			_ring_mesh = MeshInstance3D.new()
			_ring_mesh.name = "ShockRing"
			add_child(_ring_mesh)
		if _ring_mesh.mesh == null:
			var torus := TorusMesh.new()
			torus.inner_radius = 0.85
			torus.outer_radius = 1.0
			torus.rings = 20
			torus.ring_segments = 8
			_ring_mesh.mesh = torus
		_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if _core_mesh == null:
		_core_mesh = get_node_or_null("FlashSphere") as MeshInstance3D
		if _core_mesh == null:
			_core_mesh = MeshInstance3D.new()
			_core_mesh.name = "FlashSphere"
			add_child(_core_mesh)
		if _core_mesh.mesh == null:
			var sphere := SphereMesh.new()
			sphere.radius = 1.0
			sphere.height = 2.0
			sphere.radial_segments = 14
			sphere.rings = 8
			_core_mesh.mesh = sphere
		_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if _ring_mat == null:
		_ring_mat = StandardMaterial3D.new()
		_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ring_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_ring_mesh.material_override = _ring_mat

	if _core_mat == null:
		_core_mat = StandardMaterial3D.new()
		_core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_core_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_core_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_core_mesh.material_override = _core_mat
