class_name CyberHangarStage1
extends Node3D
## MONSTER BASTION Sunset Castle Courtyard Arena obeying Mali 720p 60 FPS budget.
##
## Features 0 real-time shadows, 1 warm sunset DirectionalLight3D + 1 pooled
## OmniLight3D, ProceduralSky sunset WorldEnvironment with Glow levels 2 & 3 only,
## 4 physical stone cover pillars on collision layer 2, and SpawnMarkers.

const SUNSET_AMBIENT := Color(0.360784, 0.239216, 0.368627, 1.0)
const FREEZE_AMBIENT := Color(0.18, 0.32, 0.48, 1.0)
const SUNSET_HORIZON := Color(0.878431, 0.478431, 0.278431, 1.0)
const FREEZE_HORIZON := Color(0.22, 0.74, 0.97, 1.0)

var _flash_timer: float = 0.0
var _flash_duration: float = 0.18
var _flash_peak_energy: float = 4.5
var _flame_phase: float = 0.0
var _flames: Array[MeshInstance3D] = []

@onready var camera_rig: CameraRig = $CameraRig
@onready var flash_light: OmniLight3D = $FlashOmniLight
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var flames_root: Node3D = $Architecture/TorchFlames


func _ready() -> void:
	if flash_light != null:
		flash_light.light_energy = 0.0
		flash_light.shadow_enabled = false
	_cache_torch_flames()


func _process(delta: float) -> void:
	if _flash_timer > 0.0 and flash_light != null:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		var ratio: float = _flash_timer / maxf(_flash_duration, 0.001)
		flash_light.light_energy = _flash_peak_energy * ratio * ratio

	if not _flames.is_empty():
		_flame_phase += delta * 9.5
		for i: int in range(_flames.size()):
			var flame: MeshInstance3D = _flames[i]
			if flame == null:
				continue
			var pulse: float = 0.92 + 0.16 * sin(_flame_phase + float(i) * 1.7)
			flame.scale = Vector3(pulse, 0.95 + 0.22 * cos(_flame_phase * 1.3 + float(i)), pulse)


func flash_explosion(
	world_pos: Vector3,
	color: Color = Color(0.961, 0.620, 0.043, 1.0),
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
	if world_env == null or world_env.environment == null:
		return
	var env: Environment = world_env.environment
	env.glow_intensity = 0.85 if active else 0.55
	env.ambient_light_color = FREEZE_AMBIENT if active else SUNSET_AMBIENT
	if env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
		var sky_mat: ProceduralSkyMaterial = env.sky.sky_material as ProceduralSkyMaterial
		sky_mat.sky_horizon_color = FREEZE_HORIZON if active else SUNSET_HORIZON


func get_camera_rig() -> CameraRig:
	return camera_rig


func get_spawn_markers(category: String) -> Array[Marker3D]:
	var result: Array[Marker3D] = []
	var group_node: Node = get_node_or_null("SpawnMarkers/" + category)
	if group_node == null:
		return result
	for child: Node in group_node.get_children():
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
	for child: Node in group_node.get_children():
		if child is StaticBody3D:
			pillars.append(child as StaticBody3D)
	return pillars


func _cache_torch_flames() -> void:
	_flames.clear()
	if flames_root == null:
		return
	for child: Node in flames_root.get_children():
		if child is MeshInstance3D:
			_flames.append(child as MeshInstance3D)
