class_name ShatterBurst
extends Node3D
## Pooled low-poly CPUParticles3D burst (sparks/splinters) for Mali 60 FPS compliance.

signal finished(burst_node: ShatterBurst)

var _active: bool = false
var _elapsed: float = 0.0
var _duration: float = 0.6
var _particles: CPUParticles3D
var _material: StandardMaterial3D


func _ready() -> void:
	_ensure_particles()
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	if not _active:
		return
	_elapsed += delta
	if _elapsed >= _duration:
		deactivate()
		finished.emit(self)


func burst(
	world_pos: Vector3,
	color: Color = Color(0.961, 0.620, 0.043, 1.0),
	scale_mult: float = 1.0
) -> void:
	_ensure_particles()
	global_position = world_pos
	scale = Vector3.ONE * maxf(scale_mult, 0.25)
	var warm_col: Color = color.lerp(Color(1.0, 0.78, 0.28, 1.0), 0.25)
	_material.albedo_color = warm_col
	_particles.color = warm_col
	_particles.restart()
	_particles.emitting = true
	_elapsed = 0.0
	_duration = _particles.lifetime + 0.08
	_active = true
	visible = true
	set_process(true)


func deactivate() -> void:
	_active = false
	if _particles != null:
		_particles.emitting = false
	visible = false
	set_process(false)


func _ensure_particles() -> void:
	if _particles == null:
		_particles = get_node_or_null("Particles") as CPUParticles3D
		if _particles == null:
			_particles = CPUParticles3D.new()
			_particles.name = "Particles"
			add_child(_particles)
		_particles.emitting = false
		_particles.amount = 14
		_particles.lifetime = 0.55
		_particles.one_shot = true
		_particles.explosiveness = 1.0
		_particles.direction = Vector3(0.0, 0.6, 0.0)
		_particles.spread = 180.0
		_particles.initial_velocity_min = 3.5
		_particles.initial_velocity_max = 8.5
		_particles.gravity = Vector3(0.0, -9.8, 0.0)
		_particles.scale_amount_min = 0.10
		_particles.scale_amount_max = 0.24
		_particles.angular_velocity_min = -320.0
		_particles.angular_velocity_max = 320.0
		_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if _particles.mesh == null:
			var prism := PrismMesh.new()
			prism.size = Vector3(0.8, 0.8, 0.8)
			_particles.mesh = prism

	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.albedo_color = Color(0.961, 0.620, 0.043, 1.0)
		_particles.material_override = _material
