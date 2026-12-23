class_name PlayerSlot
extends RefCounted
## Authoritative runtime state for one controller slot (P1..P4).

enum SlotState { FREE, CONNECTED, DISCONNECTED_GRACE }

const PLAYER_IDS: Array[String] = ["P1", "P2", "P3", "P4"]
const PALETTE: Dictionary = {
	"P1": "#22D3EE",
	"P2": "#E879F9",
	"P3": "#4ADE80",
	"P4": "#FBBF24",
}

var player_id: String = "P1"
var color_hex: String = "#22D3EE"
var color: Color = Color("#22D3EE")
var slot_state: SlotState = SlotState.FREE
var peer_id: int = -1
var device_id: String = ""
var name: String = ""
var reconnect_token: String = ""
var session_epoch: int = 0
var last_seen_ms: int = 0
var grace_deadline_ms: int = 0
var last_aim_seq: int = 0

var weapon_id: String = "pistol"
var ammo: int = 8
var max_ammo: int = 8
var reloading: bool = false
var reload_remaining: float = 0.0
var is_firing: bool = false
var fire_cooldown: float = 0.0

var aim_norm: Vector2 = Vector2(0.5, 0.5)
var aim_smoothed: Vector2 = Vector2(0.5, 0.5)
var raw_q_valid: bool = true

var score: int = 0
var combo: int = 0
var max_combo: int = 0
var shots_fired: int = 0
var shots_hit: int = 0
var crit_hits: int = 0
var settings: Dictionary = {}


func _init(p_id: String = "P1") -> void:
	player_id = p_id if PLAYER_IDS.has(p_id) else "P1"
	color_hex = str(PALETTE.get(player_id, "#22D3EE"))
	color = Color(color_hex)
	reset_slot()


func to_hud_payload(overdrive_pct: float = 0.0, shield: int = 100) -> Dictionary:
	return {
		"weapon": weapon_id,
		"ammo": ammo,
		"max_ammo": max_ammo,
		"reloading": reloading,
		"overdrive_pct": overdrive_pct,
		"shield": shield,
		"score": score,
		"combo": combo,
	}


func get_accuracy_pct() -> int:
	if shots_fired <= 0:
		return 0
	return clampi(int(round(float(shots_hit) * 100.0 / float(shots_fired))), 0, 100)


func reset_round_stats() -> void:
	score = 0
	combo = 0
	max_combo = 0
	shots_fired = 0
	shots_hit = 0
	crit_hits = 0
	reloading = false
	reload_remaining = 0.0
	is_firing = false
	fire_cooldown = 0.0
	ammo = max_ammo


func reset_slot() -> void:
	slot_state = SlotState.FREE
	peer_id = -1
	device_id = ""
	name = ""
	reconnect_token = ""
	last_seen_ms = 0
	grace_deadline_ms = 0
	last_aim_seq = 0
	weapon_id = "pistol"
	max_ammo = 8
	ammo = 8
	aim_norm = Vector2(0.5, 0.5)
	aim_smoothed = Vector2(0.5, 0.5)
	raw_q_valid = true
	settings = _default_settings()
	reset_round_stats()


func _default_settings() -> Dictionary:
	return {
		"sensitivity": 1.0,
		"deadzone_deg": 0.10,
		"curve_gamma": 1.15,
		"tilt_reload_enabled": true,
		"haptics_enabled": true,
	}
