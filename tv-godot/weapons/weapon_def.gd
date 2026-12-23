class_name WeaponDef
extends Resource
## Data-driven weapon definition resource for PULSE STRIKE v3.0.

@export var weapon_id: String = "pistol"
@export var display_name: String = "Pulse Pistol"
@export var damage: int = 40
@export var pellets: int = 1
@export var weakpoint_mult: float = 1.5
@export var mag_size: int = 8
@export var fire_rate_hz: float = 5.0
@export var cooldown_ms: int = 200
@export var full_auto: bool = false
@export var hit_radius_px: float = 18.0
@export var spread_deg: float = 0.5
@export var pierce_count: int = 1
@export var pierces_shield: bool = false
@export var staggers_shield: bool = false
@export var reload_time_s: float = 1.1
@export var haptic_pattern: String = "fire_pistol"
@export var sfx_id: String = "sfx_pistol"


func get_cooldown_sec() -> float:
	return maxf(0.01, float(cooldown_ms) / 1000.0)


func get_sfx_path() -> String:
	if sfx_id.is_empty():
		return ""
	return "res://assets/audio/%s.ogg" % sfx_id


func to_game_manager_dict() -> Dictionary:
	return {
		"id": weapon_id,
		"weapon_id": weapon_id,
		"display_name": display_name,
		"damage": damage,
		"weakpoint_mult": weakpoint_mult,
		"mag_size": mag_size,
		"fire_rate_hz": fire_rate_hz,
		"cooldown_ms": cooldown_ms,
		"cooldown_sec": get_cooldown_sec(),
		"full_auto": full_auto,
		"pellets": pellets,
		"spread_deg": spread_deg,
		"hit_radius_px": hit_radius_px,
		"pierce_count": pierce_count,
		"pierces_shield": pierces_shield,
		"staggers_shield": staggers_shield,
		"reload_time_s": reload_time_s,
		"reload_sec": reload_time_s,
		"haptic_pattern": haptic_pattern,
		"haptic": haptic_pattern,
		"sfx_id": sfx_id,
	}
