class_name OperationMode
extends GameModeBase
## Mode 1: Operation Stage 1 "Cyber Hangar" co-op campaign with Valkyrie Boss.

const TRAP_SCRIPT: GDScript = preload("res://entities/enemies/emp_core.gd")
const ENEMY_SCRIPTS: Dictionary = {
	"scout_drone": preload("res://entities/enemies/scout_drone.gd"),
	"cover_striker": preload("res://entities/enemies/cover_striker.gd"),
	"aegis_heavy": preload("res://entities/enemies/aegis_heavy.gd"),
	"emp_core": TRAP_SCRIPT,
	"frost_trap": TRAP_SCRIPT,
	"fire_trap": TRAP_SCRIPT,
	"decoy_bot": preload("res://entities/enemies/decoy_bot.gd"),
	"splitting_slime": preload("res://entities/enemies/splitting_slime.gd"),
	"valkyrie_mech": preload("res://entities/enemies/valkyrie_mech.gd"),
}

const DEFAULT_FALLBACK_POSITIONS: Dictionary = {
	"drone": [
		Vector3(-5.5, 3.8, -10.0),
		Vector3(5.5, 3.8, -10.0),
		Vector3(0.0, 3.6, -13.5),
	],
	"cover": [
		Vector3(-5.2, 0.0, -9.8),
		Vector3(-1.9, 0.0, -13.3),
		Vector3(1.9, 0.0, -13.3),
		Vector3(5.2, 0.0, -9.8),
	],
	"center": [
		Vector3(-3.2, 0.0, -17.5),
		Vector3(0.0, 0.0, -18.5),
		Vector3(3.2, 0.0, -17.5),
	],
	"fore": [
		Vector3(-6.2, 0.0, -5.5),
		Vector3(6.2, 0.0, -5.5),
	],
	"boss": [
		Vector3(0.0, 0.45, -24.5),
	],
}

var weapon_controller: WeaponController = WeaponController.new()
var wave_director: WaveDirector = WaveDirector.new(1)
var arena: Node3D = null

var active_enemies: Array[EnemyBase] = []
var active_rockets: Array[DestructibleRocket] = []
var active_crates: Array[WeaponCrate] = []
var boss_ref: ValkyrieMech = null
var boss_defeated: bool = false
var sim_time_ms: int = 0
var player_count: int = 1
var save_on_finish: bool = true

var _last_announced_wave: int = 0
var _spawn_cursor: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init() -> void:
	mode_id = "operation"
	_rng.randomize()


func start_mode(config: Dictionary = {}) -> void:
	super.start_mode(config)
	mode_id = "operation"
	clear_entities()
	boss_ref = null
	boss_defeated = false
	sim_time_ms = 0
	_last_announced_wave = 0
	_spawn_cursor = 0
	time_remaining_s = 165.0
	save_on_finish = bool(config.get("save_on_finish", true))

	if config.has("arena") and config["arena"] is Node3D:
		arena = config["arena"] as Node3D

	var gm: Node = _get_game_manager()
	if gm != null:
		weapon_controller.register_to_game_manager(gm)
		var connected: int = int(gm.call("get_connected_count"))
		player_count = clampi(int(config.get("player_count", maxi(1, connected))), 1, 4)
	else:
		player_count = clampi(int(config.get("player_count", 1)), 1, 4)

	wave_director.configure(player_count)
	if gm != null:
		gm.set("max_team_shield", wave_director.get_team_shield_max())
		gm.set("team_shield", wave_director.get_team_shield_max())
		gm.set("overdrive_pct", 0.0)

	var ad: Node = _get_audio_director()
	if ad != null:
		ad.call("queue_announcer", "ann_breach", "res://assets/audio/ann_breach.ogg")
		ad.call(
			"play_music_stems",
			"res://assets/audio/bgm_base.ogg",
			"res://assets/audio/bgm_combat.ogg"
		)
	announcement_requested.emit(
		"SIEGE DEFENSE: CASTLE GATE", "WAVE 1 — SLIME & SWARM BREACH", 2.5, Color("#22D3EE")
	)


func stop_mode() -> void:
	super.stop_mode()
	clear_entities()


func clear_entities() -> void:
	for enemy: EnemyBase in active_enemies:
		if is_instance_valid(enemy):
			enemy.queue_free()
	active_enemies.clear()
	for rocket: DestructibleRocket in active_rockets:
		if is_instance_valid(rocket):
			rocket.queue_free()
	active_rockets.clear()
	for crate: WeaponCrate in active_crates:
		if is_instance_valid(crate):
			crate.queue_free()
	active_crates.clear()


func tick_mode(real_dt: float, world_dt: float) -> void:
	if not is_running:
		return
	super.tick_mode(real_dt, world_dt)
	sim_time_ms = int(round(elapsed_real_s * 1000.0))
	time_remaining_s = maxf(0.0, 165.0 - wave_director.elapsed_world_s)

	var gm: Node = _get_game_manager()
	if arena != null and arena.has_method("set_overdrive_visual") and gm != null:
		var clk: CombatClock = gm.get("combat_clock") as CombatClock
		arena.call("set_overdrive_visual", clk != null and clk.is_overdrive_active())

	var spawn_events: Array[Dictionary] = wave_director.tick(world_dt, _count_alive_enemies())
	if wave_director.current_wave_index != _last_announced_wave:
		_last_announced_wave = wave_director.current_wave_index
		_announce_wave(_last_announced_wave, wave_director.current_wave_name)

	for ev: Dictionary in spawn_events:
		_process_spawn_event(ev)

	for enemy: EnemyBase in active_enemies:
		if is_instance_valid(enemy) and enemy.alive:
			enemy.tick_enemy(world_dt, real_dt)

	for rocket: DestructibleRocket in active_rockets:
		if is_instance_valid(rocket) and rocket.alive:
			rocket.tick_rocket(world_dt)

	for crate: WeaponCrate in active_crates:
		if is_instance_valid(crate) and crate.alive:
			crate.tick_crate(world_dt)

	_cleanup_dead_entities()
	_check_end_conditions()


func spawn_enemy(enemy_id: String, pos: Vector3, hp_scale_override: float = -1.0) -> EnemyBase:
	var script_res: Variant = ENEMY_SCRIPTS.get(enemy_id)
	if script_res == null:
		return null
	var enemy: EnemyBase = (script_res as GDScript).new()
	var scale_val: float = (
		hp_scale_override if hp_scale_override > 0.0 else wave_director.get_hp_multiplier()
	)
	enemy.setup_from_def(enemy.enemy_def, scale_val)
	if enemy_id == "frost_trap":
		(enemy as EmpCore).set_trap_kind("frost")
		pos.y = maxf(pos.y, 1.35)
	elif enemy_id == "fire_trap" or enemy_id == "emp_core":
		(enemy as EmpCore).set_trap_kind("fire")
		pos.y = maxf(pos.y, 1.15)
	enemy.set_spawn_origin(pos)
	_connect_enemy_signals(enemy)
	add_child(enemy)
	active_enemies.append(enemy)
	if enemy is ValkyrieMech:
		boss_ref = enemy as ValkyrieMech
	return enemy


func spawn_mini_slime(
	pos: Vector3,
	slime_color: Color,
	push_dir_x: float,
	hp_scale_override: float = -1.0
) -> SplittingSlime:
	var script_res: GDScript = ENEMY_SCRIPTS["splitting_slime"] as GDScript
	var mini: SplittingSlime = script_res.new() as SplittingSlime
	var scale_val: float = (
		hp_scale_override if hp_scale_override > 0.0 else wave_director.get_hp_multiplier()
	)
	mini.setup_from_def(mini.enemy_def, scale_val)
	mini.setup_as_mini(slime_color, push_dir_x, scale_val)
	mini.set_spawn_origin(pos)
	_connect_enemy_signals(mini)
	add_child(mini)
	active_enemies.append(mini)
	return mini


func spawn_rocket(
	from_pos: Vector3,
	target_pos: Vector3 = Vector3(0.0, 2.0, 1.8),
	speed_mps: float = 6.5
) -> DestructibleRocket:
	var rocket := DestructibleRocket.new()
	rocket.shot_down.connect(_on_rocket_shot_down)
	rocket.impacted_camera.connect(_on_rocket_impacted)
	add_child(rocket)
	rocket.launch(from_pos, target_pos, speed_mps)
	active_rockets.append(rocket)
	return rocket


func spawn_weapon_crate(pos: Vector3, weapon_id: String) -> WeaponCrate:
	var crate := WeaponCrate.new()
	crate.setup_crate(pos, weapon_id)
	crate.picked_up.connect(_on_crate_picked_up)
	add_child(crate)
	active_crates.append(crate)
	return crate


func handle_player_shot(
	player_id: String,
	weapon_id: String,
	norm_pos: Vector2,
	ray_origin: Vector3,
	ray_dir: Vector3,
	camera: Camera3D
) -> Dictionary:
	var wdef: WeaponDef = weapon_controller.get_weapon(weapon_id)
	var ad: Node = _get_audio_director()
	if ad != null:
		ad.call("play_sfx", wdef.sfx_id, wdef.get_sfx_path())

	var rays: Array[Dictionary] = weapon_controller.generate_pellet_rays(
		wdef.weapon_id, norm_pos, camera, ray_origin, ray_dir
	)
	var weapon_params: Dictionary = wdef.to_game_manager_dict()

	var any_hit: bool = false
	var any_crit: bool = false
	var any_crossfire: bool = false
	var total_damage: int = 0
	var total_raw_damage: int = 0
	var total_score: int = 0
	var kills: int = 0
	var rockets_down: int = 0
	var crate_picked: String = ""
	var blocked_by_shield: bool = false
	var staggered_shield_uids: Dictionary = {}

	for ray_info: Dictionary in rays:
		var origin: Vector3 = ray_info["origin"]
		var dir: Vector3 = ray_info["direction"]
		var best_end: Vector3 = origin + dir * 45.0

		# 1. Check Weapon Crates
		var hit_crate: WeaponCrate = _raycast_crates(origin, dir)
		if hit_crate != null:
			var c_res: Dictionary = hit_crate.apply_shot(player_id)
			if bool(c_res.get("picked_up", false)):
				any_hit = true
				crate_picked = str(c_res.get("weapon_id", ""))
				total_score += int(c_res.get("score_delta", 50))
				best_end = hit_crate.global_position
				_emit_tracer(player_id, origin, best_end)
				continue

		# 2. Check Destructible Rockets
		var hit_rocket: DestructibleRocket = _raycast_rockets(origin, dir)
		if hit_rocket != null:
			var r_res: Dictionary = hit_rocket.apply_hit(wdef.damage, player_id)
			if bool(r_res.get("hit", false)):
				any_hit = true
				total_damage += wdef.damage
				if bool(r_res.get("killed", false)):
					rockets_down += 1
					total_score += int(r_res.get("score_delta", 80))
				best_end = hit_rocket.global_position
				_emit_tracer(player_id, origin, best_end)
				continue

		# 3. Resolve Enemy Hit Chain (with Cover Pillars)
		var candidates: Array[Dictionary] = _collect_ray_candidates(origin, dir)
		var chain: Dictionary = HitResolver.resolve_hit_chain(candidates, weapon_params)
		if bool(chain.get("blocked_by_shield", false)):
			blocked_by_shield = true
			_play_sfx("sfx_shield_block")
			_send_haptic(player_id, "hit")

		for shield_eid: Variant in chain.get("staggered_shields", []):
			staggered_shield_uids[int(shield_eid)] = true

		var hits: Array = chain.get("hits", [])
		for h: Variant in hits:
			if typeof(h) != TYPE_DICTIONARY:
				continue
			var h_dict: Dictionary = h as Dictionary
			var eid: int = int(h_dict.get("entity_id", -1))
			var enemy: EnemyBase = _find_enemy_by_uid(eid)
			if enemy == null or not enemy.alive:
				continue

			any_hit = true
			var is_crit: bool = bool(h_dict.get("is_crit", false))
			if is_crit:
				any_crit = true
			var dmg: int = int(h_dict.get("damage", wdef.damage))
			if is_crit and enemy.get_weakpoint_multiplier() > wdef.weakpoint_mult:
				dmg = HitResolver.compute_hit_damage(
					wdef.damage, true, enemy.get_weakpoint_multiplier()
				)

			var apply_res: Dictionary = enemy.apply_hit(dmg, h_dict, player_id, sim_time_ms)
			total_damage += int(apply_res.get("damage_dealt", 0))
			total_raw_damage += dmg
			var delta_score: int = int(apply_res.get("score_delta", 0))
			total_score += delta_score
			if bool(apply_res.get("crossfire", false)):
				any_crossfire = true
			if bool(apply_res.get("killed", false)):
				kills += 1

			var od_delta: float = float(apply_res.get("overdrive_delta", 0.0))
			if od_delta > 0.0:
				_add_overdrive(od_delta)

			_record_player_score(player_id, delta_score, is_crit)

			best_end = h_dict.get("point", enemy.get_body_world_pos())
			_emit_hit_vfx(player_id, enemy, best_end, dmg, is_crit, apply_res)

		_emit_tracer(player_id, origin, best_end)

	for sh_uid: Variant in staggered_shield_uids.keys():
		var sh_enemy: EnemyBase = _find_enemy_by_uid(int(sh_uid))
		if sh_enemy != null:
			sh_enemy.apply_shield_stagger(2.0)

	if any_hit:
		hitmarker_requested.emit(player_id, any_crit)
		_play_sfx("sfx_crit" if any_crit else "sfx_hit")
		_send_haptic(player_id, "crit" if any_crit else "hit")

	return {
		"hit": any_hit,
		"is_crit": any_crit,
		"crossfire": any_crossfire,
		"damage": total_damage,
		"raw_damage": total_raw_damage,
		"score_delta": total_score,
		"kills": kills,
		"rockets_down": rockets_down,
		"crate_picked": crate_picked,
		"blocked_by_shield": blocked_by_shield,
	}


func get_hud_snapshot() -> Dictionary:
	var gm: Node = _get_game_manager()
	var shield_val: int = int(gm.get("team_shield")) if gm != null else 100
	var od_val: float = float(gm.get("overdrive_pct")) if gm != null else 0.0
	return {
		"mode_id": mode_id,
		"banner": "WAVE %d — %s" % [wave_director.current_wave_index, wave_director.current_wave_name],
		"time_left_s": int(ceil(maxf(0.0, time_remaining_s))),
		"sub_banner": "SHIELD %d | OD %d%%" % [shield_val, int(round(od_val))],
		"wave_index": wave_director.current_wave_index,
		"wave_name": wave_director.current_wave_name,
		"boss_hp": boss_ref.hp if boss_ref != null and boss_ref.alive else 0,
		"boss_max_hp": boss_ref.max_hp if boss_ref != null else 0,
	}


func _process_spawn_event(ev: Dictionary) -> void:
	var ev_type: String = str(ev.get("type", "enemy"))
	var lane: String = str(ev.get("lane", "center"))
	var pos: Vector3 = _pick_spawn_position(lane)
	if ev_type == "crate":
		spawn_weapon_crate(pos + Vector3(0.0, 1.8, 4.0), str(ev.get("weapon_id", "shotgun")))
		return
	var enemy_id: String = str(ev.get("enemy_id", "scout_drone"))
	spawn_enemy(enemy_id, pos)


func _pick_spawn_position(lane: String) -> Vector3:
	if arena != null and arena.has_method("get_spawn_markers"):
		var cat: String = "CenterLaneSpawns"
		match lane:
			"drone":
				cat = "DroneSpawns"
			"cover":
				cat = "CoverSpawns"
			"fore":
				cat = "ForeLaneSpawns"
			"boss":
				if arena.has_method("get_boss_anchor"):
					var anchor: Variant = arena.call("get_boss_anchor")
					if anchor is Marker3D:
						return (anchor as Marker3D).global_position
		var markers: Array = arena.call("get_spawn_markers", cat)
		if not markers.is_empty():
			var m: Marker3D = markers[_spawn_cursor % markers.size()] as Marker3D
			_spawn_cursor += 1
			return m.global_position
	var list: Array = DEFAULT_FALLBACK_POSITIONS.get(lane, DEFAULT_FALLBACK_POSITIONS["center"])
	var picked: Vector3 = list[_spawn_cursor % list.size()] as Vector3
	_spawn_cursor += 1
	return picked


func _collect_ray_candidates(origin: Vector3, dir: Vector3) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	if arena != null and arena.has_method("get_cover_pillars"):
		var pillars: Array = arena.call("get_cover_pillars")
		for p_var: Variant in pillars:
			if not (p_var is Node3D):
				continue
			var pillar: Node3D = p_var as Node3D
			var half_ext := Vector3(0.675, 1.35, 0.55)
			var d_box: float = _ray_aabb_dist(
				origin, dir, pillar.global_position - half_ext, pillar.global_position + half_ext
			)
			if d_box >= 0.0:
				candidates.append({
					"id": pillar,
					"entity_id": pillar.get_instance_id(),
					"kind": "cover",
					"distance": d_box,
					"point": origin + dir * d_box,
				})
	for enemy: EnemyBase in active_enemies:
		if not is_instance_valid(enemy) or not enemy.alive:
			continue
		candidates.append_array(enemy.intersect_ray_candidates(origin, dir))
	return candidates


func _raycast_crates(origin: Vector3, dir: Vector3) -> WeaponCrate:
	var best: WeaponCrate = null
	var best_d: float = 1e9
	for crate: WeaponCrate in active_crates:
		if not is_instance_valid(crate) or not crate.alive:
			continue
		var d: float = crate.intersect_ray_dist(origin, dir)
		if d >= 0.0 and d < best_d:
			best_d = d
			best = crate
	return best


func _raycast_rockets(origin: Vector3, dir: Vector3) -> DestructibleRocket:
	var best: DestructibleRocket = null
	var best_d: float = 1e9
	for rocket: DestructibleRocket in active_rockets:
		if not is_instance_valid(rocket) or not rocket.alive:
			continue
		var d: float = rocket.intersect_ray_dist(origin, dir)
		if d >= 0.0 and d < best_d:
			best_d = d
			best = rocket
	return best


func _find_enemy_by_uid(uid: int) -> EnemyBase:
	for enemy: EnemyBase in active_enemies:
		if is_instance_valid(enemy) and enemy.entity_uid == uid:
			return enemy
	return null


func _count_alive_enemies() -> int:
	var cnt: int = 0
	for enemy: EnemyBase in active_enemies:
		if is_instance_valid(enemy) and enemy.alive:
			cnt += 1
	return cnt


func _cleanup_dead_entities() -> void:
	for i: int in range(active_enemies.size() - 1, -1, -1):
		var e: EnemyBase = active_enemies[i]
		if not is_instance_valid(e) or (not e.alive and e != boss_ref):
			if is_instance_valid(e):
				e.queue_free()
			active_enemies.remove_at(i)
	for i: int in range(active_rockets.size() - 1, -1, -1):
		var r: DestructibleRocket = active_rockets[i]
		if not is_instance_valid(r) or not r.alive:
			if is_instance_valid(r):
				r.queue_free()
			active_rockets.remove_at(i)
	for i: int in range(active_crates.size() - 1, -1, -1):
		var c: WeaponCrate = active_crates[i]
		if not is_instance_valid(c) or not c.alive:
			if is_instance_valid(c):
				c.queue_free()
			active_crates.remove_at(i)


func _connect_enemy_signals(enemy: EnemyBase) -> void:
	enemy.team_attack_landed.connect(_on_enemy_team_attack)
	enemy.lock_on_interrupted.connect(_on_enemy_lock_interrupted)
	enemy.killed.connect(_on_enemy_killed)
	if enemy is EmpCore:
		(enemy as EmpCore).detonated.connect(_on_emp_detonated)
	elif enemy is DecoyBot:
		(enemy as DecoyBot).decoy_penalized.connect(_on_decoy_penalized)
	elif enemy is SplittingSlime:
		(enemy as SplittingSlime).split_requested.connect(_on_slime_split_requested)
	elif enemy is ValkyrieMech:
		var boss: ValkyrieMech = enemy as ValkyrieMech
		boss.phase_changed.connect(_on_boss_phase_changed)
		boss.rocket_launch_requested.connect(_on_boss_rocket_requested)
		boss.escort_summon_requested.connect(_on_boss_escort_requested)


func _on_enemy_team_attack(damage: int, source: EnemyBase) -> void:
	var gm: Node = _get_game_manager()
	if gm != null:
		gm.call("apply_team_damage", damage)
		for slot: PlayerSlot in gm.call("get_connected_slots"):
			_send_haptic(slot.player_id, "damage")
	_play_sfx("sfx_damage")
	camera_trauma_requested.emit(0.42)
	if is_instance_valid(source):
		floating_text_requested.emit(
			source.get_body_world_pos(), "-%d SHIELD" % damage, Color("#EF4444")
		)


func _on_enemy_lock_interrupted(enemy: EnemyBase, _attacker_id: String) -> void:
	_add_overdrive(8.0)
	floating_text_requested.emit(
		enemy.get_body_world_pos() + Vector3(0.0, 0.7, 0.0), "INTERRUPT!", Color("#FBBF24")
	)


func _on_enemy_killed(
	enemy: EnemyBase,
	_killer_id: String,
	_score_awarded: int,
	_was_crossfire: bool
) -> void:
	var vfx_color: Color = Color("#4ADE80") if enemy.is_ally_decoy() else Color("#22D3EE")
	vfx_shatter_requested.emit(enemy.get_body_world_pos(), vfx_color)
	if enemy is ValkyrieMech:
		boss_defeated = true
		camera_trauma_requested.emit(0.85)


func _on_emp_detonated(
	core: EmpCore,
	center: Vector3,
	radius_m: float,
	_damage: int,
	_stun_s: float,
	killer_id: String
) -> void:
	var is_frost: bool = core.trap_kind == "frost"
	var wave_col: Color = Color("#38BDF8") if is_frost else Color("#F97316")
	vfx_shockwave_requested.emit(center, wave_col, radius_m)
	_play_sfx("sfx_emp_blast")
	camera_trauma_requested.emit(0.35 if is_frost else 0.5)
	if is_frost:
		floating_text_requested.emit(center + Vector3(0.0, 0.7, 0.0), "FROZEN! 2X DMG", wave_col)
	else:
		floating_text_requested.emit(center + Vector3(0.0, 0.7, 0.0), "KABOOM! 150", wave_col)
	var visited: Dictionary = {}
	var res: Dictionary = core.detonate_into(active_enemies, killer_id, sim_time_ms, visited)
	var extra_score: int = int(res.get("score_delta", 0))
	if extra_score > 0 and not killer_id.is_empty():
		_record_player_score(killer_id, extra_score, false)


func _on_slime_split_requested(slime_pos: Vector3, slime_color: Color) -> void:
	var ground_pos := Vector3(slime_pos.x, 0.0, slime_pos.z)
	vfx_shatter_requested.emit(slime_pos, slime_color)
	floating_text_requested.emit(slime_pos + Vector3(0.0, 0.6, 0.0), "SPLIT!", slime_color)
	spawn_mini_slime(ground_pos + Vector3(-0.7, 0.0, 0.25), slime_color, -2.4)
	spawn_mini_slime(ground_pos + Vector3(0.7, 0.0, 0.25), slime_color, 2.4)


func _on_decoy_penalized(decoy: DecoyBot, shooter_id: String) -> void:
	_play_sfx("sfx_decoy_penalty")
	if not shooter_id.is_empty():
		_send_haptic(shooter_id, "hazard")
	floating_text_requested.emit(
		decoy.get_body_world_pos() + Vector3(0.0, 0.6, 0.0), "-150 ALLY!", Color("#EF4444")
	)


func _on_boss_phase_changed(boss: ValkyrieMech, new_phase: int) -> void:
	announcement_requested.emit(
		"DREAD NECRO-LORD PHASE %d" % new_phase, "SOUL CORE EXPOSED!", 2.2, Color("#E879F9")
	)
	vfx_shockwave_requested.emit(boss.get_body_world_pos(), Color("#E879F9"), 5.0)
	camera_trauma_requested.emit(0.55)


func _on_boss_rocket_requested(from_pos: Vector3, target_pos: Vector3, speed_mps: float) -> void:
	spawn_rocket(from_pos, target_pos, speed_mps)


func _on_boss_escort_requested(spawn_pos: Vector3) -> void:
	if _count_alive_enemies() < wave_director.get_max_concurrent():
		spawn_enemy("scout_drone", spawn_pos)


func _on_rocket_shot_down(rocket: DestructibleRocket, player_id: String) -> void:
	vfx_shatter_requested.emit(rocket.global_position, Color("#FBBF24"))
	_add_overdrive(DestructibleRocket.OVERDRIVE_REWARD)
	if not player_id.is_empty():
		_record_player_score(player_id, DestructibleRocket.SCORE_REWARD, false)
	floating_text_requested.emit(
		rocket.global_position, "+%d INTERCEPT" % DestructibleRocket.SCORE_REWARD, Color("#FBBF24")
	)


func _on_rocket_impacted(rocket: DestructibleRocket, shield_dmg: int) -> void:
	var gm: Node = _get_game_manager()
	if gm != null:
		gm.call("apply_team_damage", shield_dmg)
	_play_sfx("sfx_damage")
	camera_trauma_requested.emit(0.5)
	floating_text_requested.emit(
		rocket.global_position, "-%d SHIELD" % shield_dmg, Color("#EF4444")
	)


func _on_crate_picked_up(crate: WeaponCrate, player_id: String, weapon_id: String) -> void:
	var gm: Node = _get_game_manager()
	if gm != null and not player_id.is_empty():
		gm.call("handle_controller_action", player_id, "WEAPON_SELECT", {"weapon": weapon_id})
		_record_player_score(player_id, WeaponCrate.PICKUP_SCORE, false)
	vfx_shatter_requested.emit(crate.global_position, Color("#22D3EE"))
	floating_text_requested.emit(
		crate.global_position, "EQUIP %s" % weapon_id.to_upper(), Color("#22D3EE")
	)


func _check_end_conditions() -> void:
	var gm: Node = _get_game_manager()
	var shield_val: int = int(gm.get("team_shield")) if gm != null else 100
	if shield_val <= 0:
		_finish_operation(false)
	elif boss_defeated:
		_finish_operation(true)


func _finish_operation(victory: bool) -> void:
	if not is_running:
		return
	is_running = false

	var gm: Node = _get_game_manager()
	var team_score: int = 0
	var total_shots: int = 0
	var total_hits: int = 0
	var total_crits: int = 0
	var player_results: Array[Dictionary] = []

	if gm != null:
		var slot_list: Array = gm.get("slots")
		for slot_var: Variant in slot_list:
			if not (slot_var is PlayerSlot):
				continue
			var slot: PlayerSlot = slot_var as PlayerSlot
			if slot.slot_state == PlayerSlot.SlotState.CONNECTED or slot.shots_fired > 0:
				team_score += slot.score
				total_shots += slot.shots_fired
				total_hits += slot.shots_hit
				total_crits += slot.crit_hits
				player_results.append({
					"player_id": slot.player_id,
					"score": slot.score,
					"accuracy_pct": slot.get_accuracy_pct(),
					"max_combo": slot.max_combo,
					"crit_hits": slot.crit_hits,
				})

	var accuracy_pct: int = 0
	if total_shots > 0:
		accuracy_pct = clampi(int(round(float(total_hits) * 100.0 / float(total_shots))), 0, 100)

	if save_on_finish:
		var ss: Node = _get_save_store()
		if ss != null:
			ss.call("record_operation_result", team_score, 1, accuracy_pct, player_count, victory)
			ss.call("record_player_shots", total_shots, total_hits, total_crits)

	var ad: Node = _get_audio_director()
	if ad != null:
		var clip: String = "ann_victory" if victory else "ann_gameover"
		ad.call("queue_announcer", clip, "res://assets/audio/%s.ogg" % clip)

	var results: Dictionary = {
		"mode_id": "operation",
		"victory": victory,
		"team_score": team_score,
		"accuracy_pct": accuracy_pct,
		"player_count": player_count,
		"elapsed_s": int(round(elapsed_real_s)),
		"boss_defeated": boss_defeated,
		"players": player_results,
	}
	mode_finished.emit(results)


func _announce_wave(wave_idx: int, wave_name: String) -> void:
	var color: Color = Color("#E879F9") if wave_idx >= 4 else Color("#22D3EE")
	announcement_requested.emit("WAVE %d" % wave_idx, wave_name, 2.2, color)
	if wave_idx >= 4:
		var ad: Node = _get_audio_director()
		if ad != null:
			ad.call("queue_announcer", "ann_boss", "res://assets/audio/ann_boss.ogg")


func _emit_hit_vfx(
	player_id: String,
	enemy: EnemyBase,
	hit_pos: Vector3,
	dmg: int,
	is_crit: bool,
	apply_res: Dictionary
) -> void:
	var col: Color = Color("#FBBF24") if is_crit else Color("#FFFFFF")
	if not enemy.is_ally_decoy():
		var txt: String = "%d!" % dmg if is_crit else "%d" % dmg
		floating_text_requested.emit(hit_pos, txt, col)
	hit_flash_requested.emit(hit_pos, col)
	if bool(apply_res.get("crossfire", false)):
		floating_text_requested.emit(
			hit_pos + Vector3(0.0, 0.85, 0.0), "CROSSFIRE! +50%", Color("#22D3EE")
		)
		var ad: Node = _get_audio_director()
		if ad != null:
			ad.call("queue_announcer", "ann_crossfire", "res://assets/audio/ann_crossfire.ogg")
		if not player_id.is_empty():
			vfx_tracer_requested.emit(
				player_id,
				enemy.get_body_world_pos() + Vector3(-1.5, 0.5, 0.0),
				enemy.get_body_world_pos() + Vector3(1.5, 0.5, 0.0),
				Color("#E879F9")
			)


func _emit_tracer(player_id: String, from_pos: Vector3, to_pos: Vector3) -> void:
	var col: Color = Color(str(PlayerSlot.PALETTE.get(player_id, "#22D3EE")))
	vfx_tracer_requested.emit(player_id, from_pos, to_pos, col)


func _record_player_score(player_id: String, points: int, is_crit: bool) -> void:
	var gm: Node = _get_game_manager()
	if gm != null and not player_id.is_empty():
		gm.call("record_hit", player_id, points, is_crit)


func _add_overdrive(amount_pct: float) -> void:
	var gm: Node = _get_game_manager()
	if gm != null:
		gm.call("add_overdrive", amount_pct)


func _send_haptic(player_id: String, pattern: String) -> void:
	var nh: Node = _get_net_host()
	if nh != null and not player_id.is_empty():
		nh.call("send_haptic", player_id, pattern)


func _play_sfx(sfx_id: String) -> void:
	var ad: Node = _get_audio_director()
	if ad != null:
		ad.call("play_sfx", sfx_id, "res://assets/audio/%s.ogg" % sfx_id)


func _get_game_manager() -> Node:
	return get_node_or_null("/root/GameManager")


func _get_audio_director() -> Node:
	return get_node_or_null("/root/AudioDirector")


func _get_net_host() -> Node:
	return get_node_or_null("/root/NetHost")


func _get_save_store() -> Node:
	return get_node_or_null("/root/SaveStore")


static func _ray_aabb_dist(
	origin: Vector3,
	dir: Vector3,
	box_min: Vector3,
	box_max: Vector3
) -> float:
	var t_min: float = 0.0
	var t_max: float = 1e9
	for axis: int in range(3):
		var d: float = dir[axis]
		var o: float = origin[axis]
		if absf(d) < 1e-6:
			if o < box_min[axis] or o > box_max[axis]:
				return -1.0
		else:
			var inv_d: float = 1.0 / d
			var t1: float = (box_min[axis] - o) * inv_d
			var t2: float = (box_max[axis] - o) * inv_d
			if t1 > t2:
				var tmp: float = t1
				t1 = t2
				t2 = tmp
			t_min = maxf(t_min, t1)
			t_max = minf(t_max, t2)
			if t_min > t_max:
				return -1.0
	return t_min
