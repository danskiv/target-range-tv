class_name GameModeBase
extends Node3D

signal mode_finished(results: Dictionary)
signal announcement_requested(text: String, subtext: String, duration: float, color: Color)
signal vfx_tracer_requested(player_id: String, start_pos: Vector3, end_pos: Vector3, color: Color)
signal vfx_shatter_requested(world_pos: Vector3, color: Color)
signal vfx_shockwave_requested(world_pos: Vector3, color: Color, radius: float)
signal floating_text_requested(world_pos: Vector3, text: String, color: Color)
signal camera_trauma_requested(amount: float)
signal hit_flash_requested(world_pos: Vector3, color: Color)
signal hitmarker_requested(player_id: String, is_crit: bool)

var mode_id: String = ""
var is_running: bool = false
var elapsed_real_s: float = 0.0
var time_remaining_s: float = 0.0


func start_mode(_config: Dictionary = {}) -> void:
	is_running = true
	elapsed_real_s = 0.0


func stop_mode() -> void:
	is_running = false


func tick_mode(real_dt: float, _world_dt: float) -> void:
	if not is_running:
		return
	elapsed_real_s += real_dt


func handle_player_shot(
	_player_id: String,
	_weapon_id: String,
	_norm_pos: Vector2,
	_ray_origin: Vector3,
	_ray_dir: Vector3,
	_camera: Camera3D
) -> Dictionary:
	return {"hit": false}


func get_hud_snapshot() -> Dictionary:
	return {
		"mode_id": mode_id,
		"banner": mode_id.to_upper(),
		"time_left_s": int(ceil(maxf(0.0, time_remaining_s))),
		"sub_banner": "",
	}
