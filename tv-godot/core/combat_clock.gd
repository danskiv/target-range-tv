class_name CombatClock
extends RefCounted
## World combat clock supporting Overdrive time dilation decoupled from real-time UI/aim.

var world_time_scale: float = 1.0
var overdrive_remaining: float = 0.0


func start_overdrive(duration: float = 5.0, scale: float = 0.4) -> void:
	world_time_scale = clampf(scale, 0.05, 1.0)
	overdrive_remaining = maxf(duration, 0.0)
	if overdrive_remaining <= 0.0:
		world_time_scale = 1.0


func tick(real_dt: float) -> float:
	if real_dt <= 0.0:
		return 0.0
	if overdrive_remaining <= 0.0:
		world_time_scale = 1.0
		return real_dt
	var active_dt: float = minf(real_dt, overdrive_remaining)
	var rest_dt: float = maxf(real_dt - active_dt, 0.0)
	var scaled: float = active_dt * world_time_scale + rest_dt
	overdrive_remaining -= active_dt
	if overdrive_remaining <= 0.000001:
		overdrive_remaining = 0.0
		world_time_scale = 1.0
	return scaled


func is_overdrive_active() -> bool:
	return overdrive_remaining > 0.0


func reset() -> void:
	world_time_scale = 1.0
	overdrive_remaining = 0.0
