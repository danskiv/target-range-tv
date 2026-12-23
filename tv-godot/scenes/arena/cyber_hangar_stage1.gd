class_name CyberHangarStage1
extends Node3D
## Stage 1 Stylized 3D Cyber Hangar obeying Mali 720p 60 FPS hard budget.
##
## Features 0 real-time shadows, 1 DirectionalLight3D + 1 pooled OmniLight3D,
## WorldEnvironment with Glow levels 2 & 3 only, 3 Z-lanes with 4 physical
## cover pillars on collision layer 2, and structured SpawnMarkers.

var _flash_timer: float = 0.0
var _flash_duration: float = 0.18
var _flash_peak_energy: float = 4.5

@onready var camera_rig: CameraRig = $CameraRig
@onready var flash_light: OmniLight3D = $FlashOmniLight
@onready var floor_mesh: MeshInstance3D = $Architecture/GridFloor
@onready var world_env: WorldEnvironment = $WorldEnvironment


func _ready() -> void:
	if flash_light != null:
		flash_light.light_energy = 0.0
		flash_light.shadow_enabled = false


func _process(delta: float) -> void:
	if _flash_timer > 0.0 and flash_light != null:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		var ratio: float = _flash_timer / maxf(_flash_duration, 0.001)
		flash_light.light_energy = _flash_peak_energy * ratio * ratio


func flash_explosion(
	world_pos: Vector3,
	color: Color = Color(0.133, 0.827, 0.933, 1.0),
	energy: float = 4.5,
	radius: float = 9.0,
	duration: float = 0.18
) -> void:
	if flash_light == null:
		return
	flash_light.global_position = world_pos
	flash_light.light_color = color
	flash_light.omni_range = radius
	_flash_peak_energy = energy
	_flash_duration = maxf(duration, 0.05)
	_flash_timer = _flash_duration
	flash_light.light_energy = energy


func set_overdrive_visual(active: bool) -> void:
	if floor_mesh != null and floor_mesh.material_override is ShaderMaterial:
		var mat: ShaderMaterial = floor_mesh.material_override as ShaderMaterial
		mat.set_shader_parameter("scroll_speed", 0.65 if active else 1.6)
		mat.set_shader_parameter("emission_boost", 1.95 if active else 1.55)
	if world_env != null and world_env.environment != null:
		world_env.environment.glow_intensity = 0.95 if active else 0.7


func get_camera_rig() -> CameraRig:
	return camera_rig


func get_spawn_markers(category: String) -> Array[Marker3D]:
	var result: Array[Marker3D] = []
	var group_node: Node = get_node_or_null("SpawnMarkers/" + category)
	if group_node == null:
		return result
	for child in group_node.get_children():
		if child is Marker3D:
			result.append(child as Marker3D)
	return result


func get_boss_anchor() -> Marker3D:
	return get_node_or_null("SpawnMarkers/BossPad/BossAnchor") as Marker3D


func get_cover_pillars() -> Array[StaticBody3D]:
	var pillars: Array[StaticBody3D] = []
	var group_node: Node = get_node_or_null("CoverPillars")
	if group_node == null:
		return pillars
	for child in group_node.get_children():
		if child is StaticBody3D:
			pillars.append(child as StaticBody3D)
	return pillars
