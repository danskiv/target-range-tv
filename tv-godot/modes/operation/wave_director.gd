class_name WaveDirector
extends RefCounted
## Timeline director (~165s) for Siege Defense Mode with 1P..4P exact scaling.

const HP_SCALE_BY_PLAYERS: Dictionary = {
	1: 1.0,
	2: 1.6,
	3: 2.2,
	4: 2.8,
}

const MAX_CONCURRENT_BY_PLAYERS: Dictionary = {
	1: 5,
	2: 7,
	3: 9,
	4: 11,
}

const SHIELD_BY_PLAYERS: Dictionary = {
	1: 100,
	2: 120,
	3: 140,
	4: 160,
}

var player_count: int = 1
var hp_multiplier: float = 1.0
var max_concurrent: int = 5
var team_shield_max: int = 100

var elapsed_world_s: float = 0.0
var current_wave_index: int = 1
var current_wave_name: String = "SLIME & SWARM BREACH"
var boss_spawned: bool = false

var _waves: Array[WaveDef] = []
var _scheduled_events: Array[Dictionary] = []
var _next_event_idx: int = 0
var _pending_spawns: Array[Dictionary] = []


func _init(p_count: int = 1) -> void:
	configure(p_count)


func configure(p_count: int) -> void:
	player_count = clampi(p_count, 1, 4)
	hp_multiplier = float(HP_SCALE_BY_PLAYERS.get(player_count, 1.0))
	max_concurrent = int(MAX_CONCURRENT_BY_PLAYERS.get(player_count, 5))
	team_shield_max = int(SHIELD_BY_PLAYERS.get(player_count, 100))
	reset()


func reset() -> void:
	elapsed_world_s = 0.0
	current_wave_index = 1
	current_wave_name = "SLIME & SWARM BREACH"
	boss_spawned = false
	_next_event_idx = 0
	_pending_spawns.clear()
	_build_stage1_timeline()


func get_hp_multiplier() -> float:
	return hp_multiplier


func get_max_concurrent() -> int:
	return max_concurrent


func get_team_shield_max() -> int:
	return team_shield_max


func scale_hp(base_hp: int) -> int:
	return maxi(1, int(round(float(base_hp) * hp_multiplier)))


func get_waves() -> Array[WaveDef]:
	return _waves


func is_timeline_complete() -> bool:
	return _next_event_idx >= _scheduled_events.size() and _pending_spawns.is_empty()


func tick(world_dt: float, active_enemy_count: int) -> Array[Dictionary]:
	elapsed_world_s += maxf(0.0, world_dt)
	_update_active_wave_metadata()

	while _next_event_idx < _scheduled_events.size():
		var ev: Dictionary = _scheduled_events[_next_event_idx]
		if float(ev.get("time_s", 0.0)) > elapsed_world_s:
			break
		_pending_spawns.append(ev.duplicate(true))
		_next_event_idx += 1

	var emitted: Array[Dictionary] = []
	var spawned_enemies_count: int = 0
	var remaining: Array[Dictionary] = []

	for ev: Dictionary in _pending_spawns:
		var ev_type: String = str(ev.get("type", "enemy"))
		var enemy_id: String = str(ev.get("enemy_id", ""))
		if ev_type == "crate":
			emitted.append(ev)
			continue
		if enemy_id == "valkyrie_mech":
			if not boss_spawned:
				boss_spawned = true
				emitted.append(ev)
				spawned_enemies_count += 1
			continue
		if active_enemy_count + spawned_enemies_count < max_concurrent:
			emitted.append(ev)
			spawned_enemies_count += 1
		else:
			remaining.append(ev)

	_pending_spawns = remaining
	return emitted


func _update_active_wave_metadata() -> void:
	for w: WaveDef in _waves:
		if elapsed_world_s >= w.start_time_s and (
			w.is_boss_wave or elapsed_world_s < w.end_time_s
		):
			current_wave_index = w.wave_index
			current_wave_name = w.wave_name
			return


func _build_stage1_timeline() -> void:
	_waves.clear()
	_scheduled_events.clear()

	# Wave 1 (0:00 - 0:35): Slime & Swarm Breach
	var w1 := WaveDef.new()
	w1.wave_index = 1
	w1.wave_name = "SLIME & SWARM BREACH"
	w1.start_time_s = 0.0
	w1.end_time_s = 35.0
	w1.spawns = [
		{"time_s": 0.5, "type": "enemy", "enemy_id": "splitting_slime", "lane": "center"},
		{"time_s": 2.0, "type": "enemy", "enemy_id": "scout_drone", "lane": "drone"},
		{"time_s": 4.5, "type": "enemy", "enemy_id": "frost_trap", "lane": "center"},
		{"time_s": 6.5, "type": "enemy", "enemy_id": "cover_striker", "lane": "cover"},
		{"time_s": 12.0, "type": "enemy", "enemy_id": "splitting_slime", "lane": "center"},
		{"time_s": 16.0, "type": "enemy", "enemy_id": "fire_trap", "lane": "center"},
		{"time_s": 19.0, "type": "enemy", "enemy_id": "scout_drone", "lane": "drone"},
		{"time_s": 25.0, "type": "enemy", "enemy_id": "cover_striker", "lane": "cover"},
	]
	_waves.append(w1)

	# Wave 2 (0:35 - 1:15): Skeleton Siege & Traps
	var w2 := WaveDef.new()
	w2.wave_index = 2
	w2.wave_name = "SKELETON SIEGE & TRAPS"
	w2.start_time_s = 35.0
	w2.end_time_s = 75.0
	w2.crate_weapon_id = "shotgun"
	w2.spawns = [
		{"time_s": 35.5, "type": "crate", "weapon_id": "shotgun", "lane": "center"},
		{"time_s": 36.0, "type": "enemy", "enemy_id": "aegis_heavy", "lane": "center"},
		{"time_s": 38.0, "type": "enemy", "enemy_id": "frost_trap", "lane": "center"},
		{"time_s": 40.0, "type": "enemy", "enemy_id": "cover_striker", "lane": "cover"},
		{"time_s": 44.0, "type": "enemy", "enemy_id": "decoy_bot", "lane": "fore"},
		{"time_s": 49.0, "type": "enemy", "enemy_id": "splitting_slime", "lane": "center"},
		{"time_s": 54.0, "type": "enemy", "enemy_id": "fire_trap", "lane": "center"},
		{"time_s": 56.0, "type": "enemy", "enemy_id": "aegis_heavy", "lane": "center"},
		{"time_s": 61.0, "type": "enemy", "enemy_id": "scout_drone", "lane": "drone"},
		{"time_s": 64.0, "type": "crate", "weapon_id": "smg", "lane": "center"},
		{"time_s": 68.0, "type": "enemy", "enemy_id": "decoy_bot", "lane": "fore"},
	]
	_waves.append(w2)

	# Wave 3 (1:15 - 1:55): Necro Vanguard
	var w3 := WaveDef.new()
	w3.wave_index = 3
	w3.wave_name = "NECRO VANGUARD"
	w3.start_time_s = 75.0
	w3.end_time_s = 115.0
	w3.crate_weapon_id = "rail"
	w3.spawns = [
		{"time_s": 75.5, "type": "crate", "weapon_id": "rail", "lane": "center"},
		{"time_s": 76.0, "type": "enemy", "enemy_id": "aegis_heavy", "lane": "center"},
		{"time_s": 77.5, "type": "enemy", "enemy_id": "splitting_slime", "lane": "center"},
		{"time_s": 79.0, "type": "enemy", "enemy_id": "frost_trap", "lane": "center"},
		{"time_s": 81.0, "type": "enemy", "enemy_id": "fire_trap", "lane": "center"},
		{"time_s": 84.0, "type": "enemy", "enemy_id": "cover_striker", "lane": "cover"},
		{"time_s": 88.0, "type": "enemy", "enemy_id": "aegis_heavy", "lane": "center"},
		{"time_s": 92.0, "type": "enemy", "enemy_id": "scout_drone", "lane": "drone"},
		{"time_s": 97.0, "type": "enemy", "enemy_id": "splitting_slime", "lane": "center"},
		{"time_s": 102.0, "type": "enemy", "enemy_id": "cover_striker", "lane": "cover"},
		{"time_s": 107.0, "type": "enemy", "enemy_id": "decoy_bot", "lane": "fore"},
	]
	_waves.append(w3)

	# Boss Wave (1:55 - 2:45+): DREAD NECRO-LORD
	var w4 := WaveDef.new()
	w4.wave_index = 4
	w4.wave_name = "DREAD NECRO-LORD"
	w4.start_time_s = 115.0
	w4.end_time_s = 165.0
	w4.is_boss_wave = true
	w4.spawns = [
		{"time_s": 115.5, "type": "enemy", "enemy_id": "valkyrie_mech", "lane": "boss"},
	]
	_waves.append(w4)

	for w: WaveDef in _waves:
		for raw_ev: Dictionary in w.spawns:
			var ev: Dictionary = raw_ev.duplicate(true)
			ev["wave_index"] = w.wave_index
			ev["wave_name"] = w.wave_name
			_scheduled_events.append(ev)
	_scheduled_events.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			return float(a.get("time_s", 0.0)) < float(b.get("time_s", 0.0))
	)
