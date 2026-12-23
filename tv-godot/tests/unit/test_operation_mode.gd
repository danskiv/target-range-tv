extends RefCounted
## Unit tests for Weapons, Enemies, WaveDirector, OperationMode, and ValkyrieMech.

var _failures: Array[String] = []
var _tree: SceneTree = null
var _mode: OperationMode = null
var _temp_save_path: String = "/tmp/pulse_strike_op_test_save.json"
var _captured_finish: Array[Dictionary] = []


func set_tree(tree: SceneTree) -> void:
	_tree = tree


func clear_failures() -> void:
	_failures.clear()


func get_failures() -> Array[String]:
	return _failures


func before_each() -> void:
	GameManager.reset_for_tests()
	NetHost.reset_for_tests()
	AudioDirector.reset_for_tests()
	_captured_finish.clear()
	_cleanup_temp_save()
	SaveStore.set_save_path(_temp_save_path, true)
	SaveStore.reset_all()


func after_each() -> void:
	if _mode != null and is_instance_valid(_mode):
		_mode.stop_mode()
		if _mode.get_parent() != null:
			_mode.get_parent().remove_child(_mode)
		_mode.free()
	_mode = null
	_cleanup_temp_save()


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s (expected=%s, actual=%s)" % [msg, str(expected), str(actual)])


func _assert_approx(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s (expected=%.4f, actual=%.4f)" % [msg, expected, actual])


func _on_test_mode_finished(res: Dictionary) -> void:
	_captured_finish.append(res)


func _cleanup_temp_save() -> void:
	if FileAccess.file_exists(_temp_save_path):
		DirAccess.remove_absolute(_temp_save_path)
	if FileAccess.file_exists(_temp_save_path + ".tmp"):
		DirAccess.remove_absolute(_temp_save_path + ".tmp")


func _connect_players(count: int) -> void:
	for i: int in range(count):
		var pid: int = NetHost.register_virtual_peer(1000 + i)
		NetHost.process_incoming_envelope(pid, {
			"v": 3,
			"type": "HELLO",
			"ts": 1000 + i,
			"seq": 1,
			"player_id": null,
			"payload": {
				"name": "Player%d" % (i + 1),
				"device_id": "op-dev-%d" % i,
				"room_code": GameManager.room_code,
			},
		}, 1000 + i)


func _create_mode(p_count: int) -> OperationMode:
	_connect_players(p_count)
	GameManager.start_countdown()
	GameManager.set_state(GameManager.GameState.PLAYING)
	var op := OperationMode.new()
	if _tree != null:
		_tree.root.add_child(op)
	op.start_mode({"player_count": p_count, "save_on_finish": true})
	_mode = op
	return op


func test_weapon_tres_loading_and_controller() -> void:
	var wc := WeaponController.new()
	var pistol: WeaponDef = wc.get_weapon("pistol")
	var shotgun: WeaponDef = wc.get_weapon("shotgun")
	var smg: WeaponDef = wc.get_weapon("smg")
	var rail: WeaponDef = wc.get_weapon("rail")

	_assert_eq(pistol.display_name, "Flintlock Repeater", "Pistol display_name updated")
	_assert_eq(pistol.damage, 40, "Pistol damage = 40")
	_assert_eq(pistol.pellets, 1, "Pistol pellets = 1")
	_assert_eq(pistol.mag_size, 8, "Pistol mag = 8")
	_assert_approx(pistol.reload_time_s, 1.1, 0.001, "Pistol reload = 1.1s")

	_assert_eq(shotgun.display_name, "Dragon Blunderbuss", "Shotgun display_name updated")
	_assert_eq(shotgun.damage, 28, "Shotgun damage = 28")
	_assert_eq(shotgun.pellets, 5, "Shotgun pellets = 5")
	_assert_true(shotgun.staggers_shield, "Shotgun staggers shield")
	_assert_approx(shotgun.reload_time_s, 1.7, 0.001, "Shotgun reload = 1.7s")

	_assert_eq(smg.display_name, "Runic Crossbow", "SMG display_name updated")
	_assert_eq(smg.damage, 22, "SMG damage = 22")
	_assert_true(smg.full_auto, "SMG is full_auto")
	_assert_eq(smg.mag_size, 24, "SMG mag = 24")
	_assert_approx(smg.reload_time_s, 1.4, 0.001, "SMG reload = 1.4s")

	_assert_eq(rail.display_name, "Arcane Ballista", "Rail display_name updated")
	_assert_eq(rail.damage, 150, "Rail damage = 150")
	_assert_eq(rail.pierce_count, 3, "Rail pierce_count = 3")
	_assert_true(rail.pierces_shield, "Rail pierces shield")
	_assert_approx(rail.weakpoint_mult, 2.2, 0.001, "Rail weakpoint_mult = 2.2")
	_assert_approx(rail.reload_time_s, 2.1, 0.001, "Rail reload = 2.1s")

	wc.register_to_game_manager(GameManager)
	var gm_rail: Dictionary = GameManager.get_weapon_stats("rail")
	_assert_eq(int(gm_rail["pierce_count"]), 3, "GameManager synced Rail pierce_count")

	var rays: Array[Dictionary] = wc.generate_pellet_rays("shotgun", Vector2(0.5, 0.5))
	_assert_eq(rays.size(), 5, "Shotgun generates 5 pellet rays")


func test_aegis_heavy_shield_block_rail_pierce_and_stagger() -> void:
	var op: OperationMode = _create_mode(1)
	var aegis: EnemyBase = op.spawn_enemy("aegis_heavy", Vector3(0.0, 0.0, -6.0))
	_assert_eq(aegis.hp, 180, "AegisHeavy base HP = 180")
	_assert_true(aegis.shield_active, "AegisHeavy shield starts active")

	var origin := Vector3(0.0, 1.05, 2.5)
	var center_dir: Vector3 = (aegis.get_body_world_pos() - origin).normalized()

	var pistol_res: Dictionary = op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), origin, center_dir, null
	)
	_assert_true(bool(pistol_res["blocked_by_shield"]), "Pistol blocked by Aegis front shield")
	_assert_eq(aegis.hp, 180, "Aegis takes 0 damage when blocked")
	_assert_true(aegis.shield_active, "Shield stays active against pistol")

	var sg_res: Dictionary = op.handle_player_shot(
		"P1", "shotgun", Vector2(0.5, 0.5), origin, center_dir, null
	)
	_assert_true(bool(sg_res["blocked_by_shield"]), "Shotgun impact hits front shield")
	_assert_true(not aegis.shield_active, "Shotgun staggers Aegis shield down")
	_assert_approx(aegis.shield_stagger_remaining_s, 2.0, 0.01, "Shield stagger lasts 2.0s")

	# Wait 2.1s for shield recovery, then verify Rail Sniper pierces shield + hits 2.2x weakpoint
	op.tick_mode(2.1, 2.1)
	_assert_true(aegis.shield_active, "Shield restores after 2.0s stagger")

	var wp_pos: Vector3 = aegis.get_weakpoint_descriptors()[0]["world_pos"]
	var wp_dir: Vector3 = (wp_pos - origin).normalized()
	var rail_wp_res: Dictionary = op.handle_player_shot(
		"P1", "rail", Vector2(0.5, 0.5), origin, wp_dir, null
	)
	_assert_true(bool(rail_wp_res["is_crit"]), "Rail hits Aegis shoulder weakpoint")
	_assert_eq(int(rail_wp_res["raw_damage"]), 330, "Rail 2.2x weakpoint deals 330 damage")
	_assert_true(not aegis.alive, "330 damage kills 180 HP AegisHeavy")

	# Also test Rail piercing shield straight through body + EMP Core stagger
	var aegis2: EnemyBase = op.spawn_enemy("aegis_heavy", Vector3(3.0, 0.0, -8.0))
	var emp: EnemyBase = op.spawn_enemy("emp_core", Vector3(5.0, 1.5, -8.0))
	var dir2: Vector3 = (aegis2.get_body_world_pos() - Vector3(3.0, 1.05, 2.5)).normalized()
	var rail_body_res: Dictionary = op.handle_player_shot(
		"P1", "rail", Vector2(0.5, 0.5), Vector3(3.0, 1.05, 2.5), dir2, null
	)
	_assert_eq(int(rail_body_res["damage"]), 150, "Rail pierces shield to deal 150 body dmg")
	_assert_eq(aegis2.hp, 30, "Aegis2 HP reduced from 180 to 30")
	_assert_true(not aegis2.shield_active, "Rail also staggers shield")

	# Re-enable shield on aegis2 and detonate nearby EMP Core to verify EMP stun staggers shield
	aegis2.shield_stagger_remaining_s = 0.0
	aegis2.shield_active = true
	aegis2.hp = 180
	var emp_dir: Vector3 = (emp.get_body_world_pos() - Vector3(5.0, 1.5, 2.5)).normalized()
	op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), Vector3(5.0, 1.5, 2.5), emp_dir, null
	)
	_assert_true(not emp.alive, "EMP Core destroyed by 40 dmg pistol")
	_assert_true(not aegis2.shield_active, "EMP Core detonation staggers nearby Aegis shield")


func test_cover_striker_lock_on_interrupt_and_shield_damage() -> void:
	var op: OperationMode = _create_mode(1)
	var striker: CoverStriker = op.spawn_enemy(
		"cover_striker", Vector3(0.0, 0.0, -8.0)
	) as CoverStriker
	striker.start_peeking()
	_assert_true(striker.lock_on_active, "Lock-On Ring active when peeking")
	_assert_approx(striker.lock_on_remaining_s, 2.6, 0.01, "Lock-On duration = 2.6s")

	# Shoot with pistol (40 dmg >= 30 interrupt threshold) -> interrupts +50 score
	var origin := Vector3(0.0, 1.1, 2.5)
	var dir: Vector3 = (striker.get_body_world_pos() - origin).normalized()
	var res: Dictionary = op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), origin, dir, null
	)
	_assert_true(bool(res["hit"]), "Shot hits peeking CoverStriker")
	_assert_true(not striker.lock_on_active, "Lock-On Ring interrupted by >= 30 dmg")
	_assert_eq(GameManager.get_slot("P1").score, 50, "Interrupt grants +50 score")

	# Now let a second CoverStriker finish its 2.6s Lock-On Ring un-interrupted
	var striker2: CoverStriker = op.spawn_enemy(
		"cover_striker", Vector3(2.0, 0.0, -9.0)
	) as CoverStriker
	striker2.start_peeking()
	var shield_before: int = GameManager.team_shield
	op.tick_mode(2.65, 2.65)
	_assert_eq(GameManager.team_shield, shield_before - 15, "Un-interrupted Lock-On deals -15")


func test_emp_core_chain_and_decoy_bot_penalty() -> void:
	var op: OperationMode = _create_mode(1)
	var emp1: EmpCore = op.spawn_enemy("emp_core", Vector3(0.0, 1.5, -8.0)) as EmpCore
	var emp2: EmpCore = op.spawn_enemy("emp_core", Vector3(2.5, 1.5, -8.0)) as EmpCore
	var drone: ScoutDrone = op.spawn_enemy("scout_drone", Vector3(4.5, 1.5, -8.0)) as ScoutDrone

	var origin := Vector3(0.0, 1.5, 2.5)
	var dir: Vector3 = (emp1.get_body_world_pos() - origin).normalized()
	op.handle_player_shot("P1", "pistol", Vector2(0.5, 0.5), origin, dir, null)

	_assert_true(not emp1.alive, "EMP Core 1 destroyed")
	_assert_true(not emp2.alive, "EMP Core 2 chained within 4.0m")
	_assert_true(not drone.alive, "ScoutDrone within chain 4.0m killed by 120 AoE dmg")

	# Test DecoyBot penalty (-150 & combo reset)
	var p1: PlayerSlot = GameManager.get_slot("P1")
	_assert_true(p1.score >= 300, "Player accumulated score before decoy")
	_assert_true(p1.combo >= 1, "Player has active combo before decoy")
	var score_before: int = p1.score

	var decoy: DecoyBot = op.spawn_enemy("decoy_bot", Vector3(-1.0, 0.0, -5.0)) as DecoyBot
	var d_origin := Vector3(-1.0, 1.0, 2.5)
	var d_dir: Vector3 = (decoy.get_body_world_pos() - d_origin).normalized()
	op.handle_player_shot("P1", "pistol", Vector2(0.5, 0.5), d_origin, d_dir, null)

	_assert_true(not decoy.alive, "DecoyBot destroyed on hit")
	_assert_eq(p1.score, maxi(0, score_before - 150), "DecoyBot deducts 150 score")
	_assert_eq(p1.combo, 0, "DecoyBot resets personal combo to 0")


func test_wave_director_180s_simulation_1p_vs_4p() -> void:
	var dir_1p := WaveDirector.new(1)
	var dir_4p := WaveDirector.new(4)

	_assert_approx(dir_1p.get_hp_multiplier(), 1.0, 0.001, "1P HP scale = 1.0x")
	_assert_eq(dir_1p.get_max_concurrent(), 5, "1P max concurrent = 5")
	_assert_eq(dir_1p.get_team_shield_max(), 100, "1P team shield = 100")

	_assert_approx(dir_4p.get_hp_multiplier(), 2.8, 0.001, "4P HP scale = 2.8x")
	_assert_eq(dir_4p.get_max_concurrent(), 11, "4P max concurrent = 11")
	_assert_eq(dir_4p.get_team_shield_max(), 160, "4P team shield = 160")
	_assert_eq(dir_4p.scale_hp(100), 280, "4P scales 100 HP -> 280 HP")

	var waves_seen_1p: Array[int] = []
	var boss_spawned_1p: bool = false
	var crates_1p: int = 0
	var active_sim_1p: int = 0

	for step: int in range(1800):
		var events: Array[Dictionary] = dir_1p.tick(0.1, active_sim_1p)
		if not waves_seen_1p.has(dir_1p.current_wave_index):
			waves_seen_1p.append(dir_1p.current_wave_index)
		for ev: Dictionary in events:
			if str(ev.get("type")) == "crate":
				crates_1p += 1
			else:
				active_sim_1p += 1
				if str(ev.get("enemy_id")) == "valkyrie_mech":
					boss_spawned_1p = true
		# Simulate players clearing enemies over time so queue stays flowing
		if step % 35 == 0 and active_sim_1p > 0:
			active_sim_1p -= 1

	_assert_eq(waves_seen_1p, [1, 2, 3, 4], "1P simulation progresses Wave 1->2->3->4(Boss)")
	_assert_true(boss_spawned_1p, "ValkyrieMech spawned in 180s simulation")
	_assert_true(crates_1p >= 2, "Weapon crates spawned during waves")

	# Also verify 4P respects max_concurrent = 11 cap when enemies are never cleared
	var spawned_4p_stuck: int = 0
	for _s: int in range(1000):
		var evs: Array[Dictionary] = dir_4p.tick(0.1, spawned_4p_stuck)
		for ev: Dictionary in evs:
			if str(ev.get("type")) == "enemy" and str(ev.get("enemy_id")) != "valkyrie_mech":
				spawned_4p_stuck += 1
	_assert_eq(spawned_4p_stuck, 11, "4P non-boss enemies capped at concurrent=11")


func test_valkyrie_boss_phases_rockets_crossfire_and_overdrive() -> void:
	var op: OperationMode = _create_mode(2)
	var boss: ValkyrieMech = op.spawn_enemy(
		"valkyrie_mech", Vector3(0.0, 0.45, -24.5)
	) as ValkyrieMech
	# 2P HP scaling = 1.6x -> 1400 * 1.6 = 2240 HP
	_assert_eq(boss.max_hp, 2240, "2P ValkyrieMech HP = 2240 (1.6x)")
	_assert_eq(boss.phase, 1, "Boss starts in Phase 1")
	_assert_true(not boss.chest_exposed, "Chest core covered in Phase 1")

	# Crossfire test: P1 and P2 hit boss within 0.85s
	var origin := Vector3(0.0, 2.2, 2.5)
	op.tick_mode(0.2, 0.2)
	var boss_dir1: Vector3 = (boss.get_body_world_pos() - origin).normalized()
	var r1: Dictionary = op.handle_player_shot(
		"P1", "rail", Vector2(0.5, 0.5), origin, boss_dir1, null
	)
	_assert_true(not bool(r1["crossfire"]), "First player hit alone is not crossfire")
	op.tick_mode(0.4, 0.4)
	var boss_dir2: Vector3 = (boss.get_body_world_pos() - origin).normalized()
	var r2: Dictionary = op.handle_player_shot(
		"P2", "rail", Vector2(0.5, 0.5), origin, boss_dir2, null
	)
	_assert_true(bool(r2["crossfire"]), "P2 hit within 0.85s triggers CROSSFIRE!")
	_assert_true(GameManager.overdrive_pct >= 12.0, "Crossfire adds >= +12% Overdrive")

	# Bring Boss below 50% HP -> Phase 2 opens chest core (2.0x)
	var left_pod_pos: Vector3 = boss.get_weakpoint_descriptors()[0]["world_pos"]
	var pod_dir: Vector3 = (left_pod_pos - origin).normalized()
	for _i: int in range(4):
		op.handle_player_shot("P1", "rail", Vector2(0.5, 0.5), origin, pod_dir, null)
	_assert_eq(boss.phase, 2, "Boss transitions to Phase 2 below 50% HP")
	_assert_true(boss.chest_exposed, "Phase 2 exposes Chest Core")

	# Test Destructible Rocket intercept + Overdrive 0.4x slow-mo
	var rocket: DestructibleRocket = op.spawn_rocket(
		Vector3(0.0, 2.9, -18.0), Vector3(0.0, 2.0, 1.8), 10.0
	)
	GameManager.add_overdrive(100.0)
	var od_ok: bool = GameManager.handle_controller_action("P1", "OVERDRIVE_TRIGGER")
	_assert_true(od_ok, "Overdrive activated")
	_assert_approx(GameManager.combat_clock.world_time_scale, 0.4, 0.001, "World scale = 0.4x")

	var start_z: float = rocket.position.z
	var world_dt: float = GameManager.tick_simulation(1.0)
	op.tick_mode(1.0, world_dt)
	var moved_dist: float = rocket.position.z - start_z
	_assert_true(moved_dist < 4.5, "Overdrive 0.4x slows rocket travel distance (~4m vs 10m)")

	# Shoot rocket down mid-air (+80 score)
	var p1_score_before: int = GameManager.get_slot("P1").score
	var r_dir: Vector3 = (rocket.global_position - origin).normalized()
	var r_hit: Dictionary = op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), origin, r_dir, null
	)
	_assert_eq(int(r_hit["rockets_down"]), 1, "Rocket intercepted mid-air")
	_assert_eq(GameManager.get_slot("P1").score, p1_score_before + 80, "Rocket intercept = +80")

	# Rocket hitting camera deals -12 Team Shield
	var rocket2: DestructibleRocket = op.spawn_rocket(
		Vector3(0.0, 2.0, 1.0), Vector3(0.0, 2.0, 1.8), 10.0
	)
	var shield_pre: int = GameManager.team_shield
	rocket2.tick_rocket(0.5)
	_assert_eq(GameManager.team_shield, shield_pre - 12, "Rocket impact deals -12 Team Shield")

	# Finish off Boss via Chest Core weakpoint -> triggers victory & SaveStore persistence
	var chest_pos: Vector3 = boss.global_position + Vector3(0.0, 2.2, 1.35)
	var chest_dir: Vector3 = (chest_pos - origin).normalized()
	op.mode_finished.connect(_on_test_mode_finished)
	while boss.alive:
		op.handle_player_shot("P1", "rail", Vector2(0.5, 0.5), origin, chest_dir, null)
	op.tick_mode(0.05, 0.05)

	_assert_true(op.boss_defeated, "Boss defeated flag set")
	_assert_eq(_captured_finish.size(), 1, "mode_finished emitted once")
	if not _captured_finish.is_empty():
		_assert_true(bool(_captured_finish[0]["victory"]), "Operation victory = true")
	var board: Array[Dictionary] = SaveStore.get_operation_leaderboard()
	_assert_eq(board.size(), 1, "SaveStore recorded operation leaderboard entry")


func test_splitting_slime_splits_into_two_mini_slimes() -> void:
	var op: OperationMode = _create_mode(1)
	var slime: SplittingSlime = op.spawn_enemy(
		"splitting_slime", Vector3(0.0, 0.0, -9.0)
	) as SplittingSlime
	_assert_true(slime != null, "SplittingSlime spawns")
	_assert_eq(slime.hp, 60, "Large SplittingSlime base HP = 60")
	_assert_true(not slime.is_mini, "Spawned slime is not mini")

	var origin := Vector3(0.0, 0.65, 2.5)
	var dir: Vector3 = (slime.get_body_world_pos() - origin).normalized()
	# Shoot twice with Flintlock Repeater (40 + 40 >= 60 HP)
	op.handle_player_shot("P1", "pistol", Vector2(0.5, 0.5), origin, dir, null)
	_assert_true(slime.alive, "Large slime survives 40 dmg with 20 HP")
	var kill_res: Dictionary = op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), origin, dir, null
	)
	_assert_eq(int(kill_res["kills"]), 1, "2nd shot kills large slime")
	_assert_true(not slime.alive, "Large slime marked dead")

	var minis: Array[SplittingSlime] = []
	for e: EnemyBase in op.active_enemies:
		if e is SplittingSlime and e.alive:
			minis.append(e as SplittingSlime)
	_assert_eq(minis.size(), 2, "Killing large slime spawns 2 Mini Slimes")
	if minis.size() == 2:
		_assert_true(minis[0].is_mini and minis[1].is_mini, "Both spawned slimes are mini")
		_assert_eq(minis[0].hp, 30, "Mini slime HP = 30")
		_assert_eq(minis[1].hp, 30, "Mini slime 2 HP = 30")
		var m_dir: Vector3 = (minis[0].get_body_world_pos() - origin).normalized()
		var m_res: Dictionary = op.handle_player_shot(
			"P1", "pistol", Vector2(0.5, 0.5), origin, m_dir, null
		)
		_assert_eq(int(m_res["kills"]), 1, "40 dmg pistol kills 30 HP mini slime")
		_assert_eq(int(m_res["score_delta"]), 75, "Mini slime kill awards +75 score")
		var alive_minis: int = 0
		for e: EnemyBase in op.active_enemies:
			if e is SplittingSlime and e.alive:
				alive_minis += 1
		_assert_eq(alive_minis, 1, "Mini slime does not split again (1 mini left)")


func test_frost_crystal_trap_freezes_3_5s_and_doubles_damage() -> void:
	var op: OperationMode = _create_mode(1)
	var crystal: EmpCore = op.spawn_enemy(
		"frost_trap", Vector3(0.0, 1.35, -10.0)
	) as EmpCore
	var wasp: ScoutDrone = op.spawn_enemy("scout_drone", Vector3(3.2, 1.35, -10.0)) as ScoutDrone
	var brute: AegisHeavy = op.spawn_enemy("aegis_heavy", Vector3(-3.5, 0.0, -10.0)) as AegisHeavy

	_assert_eq(crystal.trap_kind, "frost", "Frost trap has trap_kind = frost")
	var start_z: float = brute.position.z

	var origin := Vector3(0.0, 1.35, 2.5)
	var c_dir: Vector3 = (crystal.get_body_world_pos() - origin).normalized()
	op.handle_player_shot("P1", "pistol", Vector2(0.5, 0.5), origin, c_dir, null)

	_assert_true(not crystal.alive, "Frost Crystal shattered on hit")
	_assert_true(wasp.is_frozen(), "Venom Wasp within 5.0m is frozen")
	_assert_true(brute.is_frozen(), "Skeleton Brute within 5.0m is frozen")
	_assert_approx(brute.frozen_timer, 3.5, 0.01, "Freeze lasts 3.5s")
	_assert_true(not brute.shield_active, "Freeze also staggers Skeleton Brute shield")

	# Verify 0.15x movement slow while frozen (1.0s at 1.35 m/s * 0.15 = ~0.20m vs 1.35m)
	op.tick_mode(1.0, 1.0)
	var moved_z: float = brute.position.z - start_z
	_assert_true(moved_z < 0.30, "Frozen Brute moves at 0.15x speed (<0.30m in 1.0s)")
	_assert_approx(brute.frozen_timer, 2.5, 0.02, "Freeze timer ticks down to 2.5s")

	# Verify 2x damage while frozen (Flintlock Repeater 40 dmg -> 80 dmg on Brute)
	var brute_hp_before: int = brute.hp
	var b_dir: Vector3 = (brute.get_body_world_pos() - origin).normalized()
	var hit_res: Dictionary = op.handle_player_shot(
		"P1", "pistol", Vector2(0.5, 0.5), origin, b_dir, null
	)
	_assert_eq(int(hit_res["damage"]), 80, "Frozen monster takes 2x damage (40 -> 80)")
	_assert_eq(brute.hp, brute_hp_before - 80, "Brute HP drops by 80")

	# Tick remaining 2.6s -> freeze expires
	op.tick_mode(2.6, 2.6)
	_assert_true(not brute.is_frozen(), "Freeze ends after 3.5s total")

