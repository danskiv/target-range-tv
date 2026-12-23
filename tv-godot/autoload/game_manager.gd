extends Node
## Authoritative global state machine, 4-player roster, weapon registry, and calibration lock.

signal state_changed(old_state: int, new_state: int)
signal player_connected(player_id: String, is_reclaim: bool)
signal player_disconnected(player_id: String, in_grace: bool)
signal player_aim_updated(player_id: String, aim_norm: Vector2)
signal player_fire_requested(
	player_id: String,
	weapon_id: String,
	aim_norm: Vector2,
	shot_seq: int
)
signal player_reload_requested(player_id: String)
signal player_weapon_changed(player_id: String, weapon_id: String)
signal overdrive_activated(duration: float, time_scale: float)
signal calibration_started(player_id: String)
signal calibration_prompt_changed(player_id: String, step: int, point: Dictionary)
signal calibration_finished(player_id: String, ok: bool, reason: String)
signal hud_dirty(player_id: String)

enum GameState {
	BOOT,
	LOBBY,
	CALIBRATING,
	COUNTDOWN,
	PLAYING,
	BLITZ_INTERMISSION,
	RESULTS,
}

const STATE_NAMES: Dictionary = {
	GameState.BOOT: "BOOT",
	GameState.LOBBY: "LOBBY",
	GameState.CALIBRATING: "CALIBRATING",
	GameState.COUNTDOWN: "COUNTDOWN",
	GameState.PLAYING: "PLAYING",
	GameState.BLITZ_INTERMISSION: "BLITZ_INTERMISSION",
	GameState.RESULTS: "RESULTS",
}

const SHIELD_BY_PLAYERS: Dictionary = {
	1: 100,
	2: 120,
	3: 140,
	4: 160,
}

const OVERDRIVE_DURATION_SEC: float = 5.0
const OVERDRIVE_TIME_SCALE: float = 0.4

var state: GameState = GameState.BOOT
var slots: Array[PlayerSlot] = []
var combat_clock: CombatClock = CombatClock.new()
var active_calib_player: Variant = null
var calib_step: int = 0
var team_shield: int = 100
var max_team_shield: int = 100
var overdrive_pct: float = 0.0
var selected_mode: String = "operation"
var selected_difficulty: String = "normal"
var current_stage: int = 1
var room_code: String = "PS42"
var last_world_dt: float = 0.0

var _slots_by_id: Dictionary = {}
var _weapons: Dictionary = {}


func _ready() -> void:
	_init_slots()
	_init_default_weapons()
	room_code = _generate_room_code()
	set_state(GameState.LOBBY)


func _process(delta: float) -> void:
	tick_simulation(delta)


func tick_simulation(delta: float) -> float:
	last_world_dt = combat_clock.tick(delta)
	for slot: PlayerSlot in slots:
		if slot.slot_state != PlayerSlot.SlotState.CONNECTED:
			continue
		if slot.fire_cooldown > 0.0:
			slot.fire_cooldown = maxf(0.0, slot.fire_cooldown - delta)
		if slot.reloading:
			slot.reload_remaining -= delta
			if slot.reload_remaining <= 0.0:
				slot.reloading = false
				slot.reload_remaining = 0.0
				slot.ammo = slot.max_ammo
				hud_dirty.emit(slot.player_id)
		elif slot.is_firing:
			var w: Dictionary = get_weapon_stats(slot.weapon_id)
			if bool(w.get("full_auto", false)) and slot.fire_cooldown <= 0.0:
				_try_fire_slot(slot, 0)
	return last_world_dt


func set_state(new_state: GameState) -> void:
	if state == new_state:
		return
	var old_state: GameState = state
	state = new_state
	state_changed.emit(old_state, new_state)


func get_state_name() -> String:
	return str(STATE_NAMES.get(state, "LOBBY"))


func get_slot(player_id: String) -> PlayerSlot:
	return _slots_by_id.get(player_id, null)


func get_connected_slots() -> Array[PlayerSlot]:
	var out: Array[PlayerSlot] = []
	for slot: PlayerSlot in slots:
		if slot.slot_state == PlayerSlot.SlotState.CONNECTED:
			out.append(slot)
	return out


func get_connected_count() -> int:
	var count: int = 0
	for slot: PlayerSlot in slots:
		if slot.slot_state == PlayerSlot.SlotState.CONNECTED:
			count += 1
	return count


func register_weapon_def(weapon_id: String, def_data: Variant) -> void:
	if typeof(def_data) == TYPE_DICTIONARY:
		_weapons[weapon_id] = (def_data as Dictionary).duplicate(true)
	elif def_data is Object:
		var obj: Object = def_data
		var base: Dictionary = get_weapon_stats(weapon_id)
		for key: String in base.keys():
			if key in obj:
				base[key] = obj.get(key)
		_weapons[weapon_id] = base


func get_weapon_stats(weapon_id: String) -> Dictionary:
	if _weapons.has(weapon_id):
		return (_weapons[weapon_id] as Dictionary).duplicate(true)
	return (_weapons["pistol"] as Dictionary).duplicate(true)


func handle_aim(player_id: String, aim_norm: Vector2, raw_q_valid: bool) -> void:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return
	var clamped := Vector2(clampf(aim_norm.x, 0.0, 1.0), clampf(aim_norm.y, 0.0, 1.0))
	slot.aim_norm = clamped
	slot.aim_smoothed = slot.aim_smoothed.lerp(clamped, 0.65)
	slot.raw_q_valid = raw_q_valid
	player_aim_updated.emit(player_id, clamped)


func handle_fire_start(player_id: String, shot_seq: int = 0) -> bool:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return false
	if not _can_fire_in_state():
		return false
	slot.is_firing = true
	return _try_fire_slot(slot, shot_seq)


func handle_fire_stop(player_id: String, _shot_seq: int = 0) -> void:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return
	slot.is_firing = false


func handle_controller_action(
	player_id: String,
	action: String,
	payload: Dictionary = {}
) -> bool:
	match action:
		"RELOAD":
			return _do_reload(player_id)
		"WEAPON_SELECT":
			return _do_weapon_select(player_id, str(payload.get("weapon", "")))
		"OVERDRIVE_TRIGGER":
			return _do_overdrive_trigger(player_id)
		"RECENTER":
			return _do_recenter(player_id)
		"SETTINGS_UPDATE":
			return _do_settings_update(player_id, payload)
		_:
			return false


func request_calibration_start(player_id: String) -> Dictionary:
	if active_calib_player != null and str(active_calib_player) != player_id:
		return {"ok": false, "reason": "CALIB_BUSY_OTHER_PLAYER"}
	if state != GameState.LOBBY:
		return {"ok": false, "reason": "INVALID_STATE"}
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return {"ok": false, "reason": "INVALID_STATE"}

	active_calib_player = player_id
	calib_step = 0
	slot.is_firing = false
	set_state(GameState.CALIBRATING)
	calibration_started.emit(player_id)
	calibration_prompt_changed.emit(player_id, 0, WsProtocol.CALIB_POINTS[0])
	return {"ok": true, "reason": "OK"}


func handle_calibration_capture(player_id: String, payload: Dictionary) -> Dictionary:
	if state != GameState.CALIBRATING or active_calib_player != player_id:
		return {"ok": false, "reason": "INVALID_STATE", "finished": false}
	var step: int = int(payload.get("step", -1))
	if step != calib_step:
		return {"ok": false, "reason": "STEP_MISMATCH", "finished": false}
	if calib_step < 4:
		calib_step += 1
		calibration_prompt_changed.emit(player_id, calib_step, WsProtocol.CALIB_POINTS[calib_step])
		return {
			"ok": true,
			"reason": "STEP_ADVANCED",
			"finished": false,
			"next_step": calib_step,
		}
	var fit_ok: bool = bool(payload.get("fit_ok", true))
	var reason: String = str(payload.get("reason", "OK" if fit_ok else "HIGH_RESIDUAL"))
	active_calib_player = null
	calib_step = 0
	set_state(GameState.LOBBY)
	calibration_finished.emit(player_id, fit_ok, reason)
	return {"ok": fit_ok, "reason": reason, "finished": true}


func cancel_calibration(player_id: String, reason: String = "ABORTED_BY_HOST") -> void:
	if active_calib_player == null:
		return
	if not player_id.is_empty() and str(active_calib_player) != player_id:
		return
	var target_pid: String = str(active_calib_player)
	active_calib_player = null
	calib_step = 0
	if state == GameState.CALIBRATING:
		set_state(GameState.LOBBY)
	calibration_finished.emit(target_pid, false, reason)


func start_countdown() -> bool:
	if active_calib_player != null or state != GameState.LOBBY or get_connected_count() <= 0:
		return false
	var count: int = clampi(get_connected_count(), 1, 4)
	max_team_shield = int(SHIELD_BY_PLAYERS.get(count, 100))
	team_shield = max_team_shield
	overdrive_pct = 0.0
	combat_clock.reset()
	for slot: PlayerSlot in slots:
		slot.reset_round_stats()
		if slot.slot_state == PlayerSlot.SlotState.CONNECTED:
			hud_dirty.emit(slot.player_id)
	set_state(GameState.COUNTDOWN)
	return true


func add_overdrive(amount_pct: float) -> void:
	overdrive_pct = clampf(overdrive_pct + maxf(amount_pct, 0.0), 0.0, 100.0)
	for slot: PlayerSlot in get_connected_slots():
		hud_dirty.emit(slot.player_id)


func apply_team_damage(damage: int) -> void:
	team_shield = maxi(0, team_shield - maxi(0, damage))
	for slot: PlayerSlot in get_connected_slots():
		hud_dirty.emit(slot.player_id)


func record_hit(player_id: String, points: int, is_crit: bool = false) -> void:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return
	slot.shots_hit += 1
	if is_crit:
		slot.crit_hits += 1
	if points >= 0:
		slot.combo += 1
		slot.max_combo = maxi(slot.max_combo, slot.combo)
		slot.score += points
	else:
		slot.combo = 0
		slot.score = maxi(0, slot.score + points)
	hud_dirty.emit(player_id)


func reset_for_tests() -> void:
	active_calib_player = null
	calib_step = 0
	selected_mode = "operation"
	selected_difficulty = "normal"
	current_stage = 1
	team_shield = 100
	max_team_shield = 100
	overdrive_pct = 0.0
	combat_clock.reset()
	for slot: PlayerSlot in slots:
		slot.reset_slot()
	state = GameState.LOBBY


func _do_recenter(player_id: String) -> bool:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return false
	var center := Vector2(0.5, 0.5)
	slot.aim_norm = center
	slot.aim_smoothed = center
	player_aim_updated.emit(player_id, center)
	return true


func _do_reload(player_id: String) -> bool:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return false
	if slot.reloading or slot.ammo >= slot.max_ammo:
		return false
	var w: Dictionary = get_weapon_stats(slot.weapon_id)
	slot.reloading = true
	slot.is_firing = false
	slot.reload_remaining = float(w.get("reload_sec", 1.1))
	player_reload_requested.emit(player_id)
	hud_dirty.emit(player_id)
	return true


func _do_weapon_select(player_id: String, weapon_id: String) -> bool:
	var valid_state: bool = (
		state == GameState.LOBBY
		or state == GameState.PLAYING
		or state == GameState.BLITZ_INTERMISSION
	)
	if not valid_state or not WsProtocol.VALID_WEAPONS.has(weapon_id):
		return false
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return false
	var w: Dictionary = get_weapon_stats(weapon_id)
	slot.weapon_id = weapon_id
	slot.max_ammo = int(w.get("mag_size", 8))
	slot.ammo = slot.max_ammo
	slot.reloading = false
	slot.reload_remaining = 0.0
	slot.is_firing = false
	slot.fire_cooldown = 0.0
	player_weapon_changed.emit(player_id, weapon_id)
	hud_dirty.emit(player_id)
	return true


func _do_overdrive_trigger(player_id: String) -> bool:
	if state != GameState.PLAYING:
		return false
	if overdrive_pct < 100.0 or combat_clock.is_overdrive_active():
		return false
	overdrive_pct = 0.0
	combat_clock.start_overdrive(OVERDRIVE_DURATION_SEC, OVERDRIVE_TIME_SCALE)
	overdrive_activated.emit(OVERDRIVE_DURATION_SEC, OVERDRIVE_TIME_SCALE)
	for slot: PlayerSlot in get_connected_slots():
		hud_dirty.emit(slot.player_id)
	if not player_id.is_empty():
		hud_dirty.emit(player_id)
	return true


func _do_settings_update(player_id: String, payload: Dictionary) -> bool:
	var slot: PlayerSlot = get_slot(player_id)
	if slot == null:
		return false
	for key: String in [
		"sensitivity",
		"deadzone_deg",
		"curve_gamma",
		"tilt_reload_enabled",
		"haptics_enabled",
	]:
		if payload.has(key):
			slot.settings[key] = payload[key]
	return true


func _can_fire_in_state() -> bool:
	return (
		state == GameState.LOBBY
		or state == GameState.PLAYING
		or state == GameState.BLITZ_INTERMISSION
	)


func _try_fire_slot(slot: PlayerSlot, shot_seq: int) -> bool:
	if slot.reloading or slot.fire_cooldown > 0.0:
		return false
	if slot.ammo <= 0:
		slot.is_firing = false
		_do_reload(slot.player_id)
		return false
	var w: Dictionary = get_weapon_stats(slot.weapon_id)
	slot.ammo -= 1
	slot.shots_fired += 1
	slot.fire_cooldown = float(w.get("cooldown_sec", 0.2))
	player_fire_requested.emit(slot.player_id, slot.weapon_id, slot.aim_norm, shot_seq)
	if slot.ammo <= 0:
		slot.is_firing = false
	hud_dirty.emit(slot.player_id)
	return true


func _init_slots() -> void:
	slots.clear()
	_slots_by_id.clear()
	for pid: String in PlayerSlot.PLAYER_IDS:
		var s := PlayerSlot.new(pid)
		slots.append(s)
		_slots_by_id[pid] = s


func _init_default_weapons() -> void:
	_weapons = {
		"pistol": {
			"id": "pistol",
			"damage": 40,
			"weakpoint_mult": 1.5,
			"mag_size": 8,
			"fire_rate_hz": 5.0,
			"cooldown_sec": 0.2,
			"full_auto": false,
			"pellets": 1,
			"spread_deg": 0.5,
			"hit_radius_px": 18.0,
			"pierce_count": 1,
			"pierces_shield": false,
			"staggers_shield": false,
			"reload_sec": 1.1,
			"haptic": "fire_pistol",
		},
		"shotgun": {
			"id": "shotgun",
			"damage": 28,
			"weakpoint_mult": 1.25,
			"mag_size": 4,
			"fire_rate_hz": 1.4,
			"cooldown_sec": 0.715,
			"full_auto": false,
			"pellets": 5,
			"spread_deg": 6.5,
			"hit_radius_px": 14.0,
			"pierce_count": 1,
			"pierces_shield": false,
			"staggers_shield": true,
			"reload_sec": 1.7,
			"haptic": "fire_shotgun",
		},
		"smg": {
			"id": "smg",
			"damage": 22,
			"weakpoint_mult": 1.3,
			"mag_size": 24,
			"fire_rate_hz": 11.0,
			"cooldown_sec": 0.09,
			"full_auto": true,
			"pellets": 1,
			"spread_deg": 3.2,
			"hit_radius_px": 20.0,
			"pierce_count": 1,
			"pierces_shield": false,
			"staggers_shield": false,
			"reload_sec": 1.4,
			"haptic": "fire_smg",
		},
		"rail": {
			"id": "rail",
			"damage": 150,
			"weakpoint_mult": 2.2,
			"mag_size": 3,
			"fire_rate_hz": 0.9,
			"cooldown_sec": 1.1,
			"full_auto": false,
			"pellets": 1,
			"spread_deg": 0.0,
			"hit_radius_px": 12.0,
			"pierce_count": 3,
			"pierces_shield": true,
			"staggers_shield": true,
			"reload_sec": 2.1,
			"haptic": "fire_rail",
		},
	}


func _generate_room_code() -> String:
	var alphabet: String = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var code: String = ""
	for _i: int in range(4):
		code += alphabet[rng.randi_range(0, alphabet.length() - 1)]
	return code
