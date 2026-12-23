extends RefCounted
## Unit tests for Party Blitz mini-games, PodiumAwardResolver, BlitzCoordinator,
## PodiumStage, and RoundSummaryOverlay.

var _failures: Array[String] = []
var _tree: SceneTree = null
var _temp_save_path: String = "/tmp/pulse_strike_blitz_test_save.json"
var _nodes_to_free: Array[Node] = []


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
	_cleanup_temp_save()
	SaveStore.set_save_path(_temp_save_path, true)


func after_each() -> void:
	for node: Node in _nodes_to_free:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_nodes_to_free.clear()
	_cleanup_temp_save()


func _track_node(node: Node) -> Node:
	_nodes_to_free.append(node)
	return node


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s (expected=%s, actual=%s)" % [msg, str(expected), str(actual)])


func _cleanup_temp_save() -> void:
	if FileAccess.file_exists(_temp_save_path):
		DirAccess.remove_absolute(_temp_save_path)
	if FileAccess.file_exists(_temp_save_path + ".tmp"):
		DirAccess.remove_absolute(_temp_save_path + ".tmp")


func _aim_ray_at(target_pos: Vector3) -> Dictionary:
	var origin := Vector3(0.0, 2.2, 2.5)
	var dir: Vector3 = (target_pos - origin).normalized()
	return {"origin": origin, "dir": dir}


func _connect_virtual_player(dev_id: String, name_str: String) -> Dictionary:
	var peer_id: int = NetHost.register_virtual_peer(1000)
	var res: Dictionary = NetHost.process_incoming_envelope(peer_id, {
		"v": 3,
		"type": "HELLO",
		"ts": 1000,
		"seq": 1,
		"player_id": null,
		"payload": {
			"name": name_str,
			"device_id": dev_id,
			"reconnect_token": null,
			"room_code": GameManager.room_code,
		},
	}, 1000)
	NetHost.pop_virtual_outbound(peer_id)
	return {"peer_id": peer_id, "player_id": str(res.get("player_id", "P1"))}


func test_color_clash_own_opponent_gold_and_solo_glitch() -> void:
	var p1: Dictionary = _connect_virtual_player("dev-cc1", "Alpha")
	var p2: Dictionary = _connect_virtual_player("dev-cc2", "Bravo")
	var pid1: String = str(p1["player_id"])
	var pid2: String = str(p2["player_id"])

	var cc := MiniColorClash.new()
	_track_node(cc)
	cc.start_round([pid1, pid2], {"duration_sec": 25.0, "initial_targets": 0, "seed": 42})
	cc.clear_targets()

	var pos1 := Vector3(-2.0, 2.2, -14.0)
	cc.spawn_target("player", pid1, pos1, 5.0)
	var r1: Dictionary = _aim_ray_at(pos1)
	var h1: Dictionary = cc.handle_player_shot(
		pid1, "pistol", Vector2(0.4, 0.5), r1["origin"], r1["dir"], null
	)
	_assert_true(bool(h1["hit"]), "Own color hit succeeds")
	_assert_eq(int(h1["points"]), 100, "1st own color hit = +100")
	_assert_eq(cc.get_player_combo(pid1), 1, "Combo increments to 1")

	var pos2 := Vector3(0.0, 2.2, -14.0)
	cc.spawn_target("player", pid1, pos2, 5.0)
	var r2: Dictionary = _aim_ray_at(pos2)
	var h2: Dictionary = cc.handle_player_shot(
		pid1, "pistol", Vector2(0.5, 0.5), r2["origin"], r2["dir"], null
	)
	_assert_eq(int(h2["points"]), 125, "2nd consecutive own hit = +125 (+25 combo)")
	_assert_eq(cc.get_player_round_score(pid1), 225, "P1 round score = 225")

	# P1 shoots P2 color -> -50 shooter, +50 owner, combo reset
	var pos_opp := Vector3(2.0, 2.2, -14.0)
	cc.spawn_target("player", pid2, pos_opp, 5.0)
	var r_opp: Dictionary = _aim_ray_at(pos_opp)
	var h_opp: Dictionary = cc.handle_player_shot(
		pid1, "pistol", Vector2(0.6, 0.5), r_opp["origin"], r_opp["dir"], null
	)
	_assert_eq(int(h_opp["points"]), -50, "Opponent color hit gives shooter -50")
	_assert_eq(cc.get_player_combo(pid1), 0, "Opponent hit resets shooter combo")
	_assert_eq(cc.get_player_round_score(pid1), 175, "P1 round score reduced by 50 -> 175")
	_assert_eq(cc.get_player_round_score(pid2), 50, "P2 owner receives +50")

	# Gold neutral -> +250
	var pos_gold := Vector3(0.5, 3.0, -15.0)
	cc.spawn_target("gold", "", pos_gold, 5.0)
	var r_gold: Dictionary = _aim_ray_at(pos_gold)
	var h_gold: Dictionary = cc.handle_player_shot(
		pid1, "pistol", Vector2(0.5, 0.4), r_gold["origin"], r_gold["dir"], null
	)
	_assert_eq(int(h_gold["points"]), 250, "Gold target awards +250")
	_assert_eq(cc.get_player_round_score(pid1), 425, "P1 round score = 425")

	# Solo mode Red Glitch penalty (-100)
	cc.start_round([pid1], {"duration_sec": 25.0, "initial_targets": 0, "seed": 7})
	cc.spawn_target("player", pid1, pos1, 5.0)
	cc.handle_player_shot(pid1, "pistol", Vector2(0.4, 0.5), r1["origin"], r1["dir"], null)
	cc.spawn_target("player", pid1, pos2, 5.0)
	cc.handle_player_shot(pid1, "pistol", Vector2(0.5, 0.5), r2["origin"], r2["dir"], null)
	_assert_eq(cc.get_player_round_score(pid1), 225, "Solo pre-glitch score = 225")

	var pos_glitch := Vector3(-1.5, 2.5, -14.0)
	cc.spawn_target("glitch", "", pos_glitch, 5.0)
	var r_gl: Dictionary = _aim_ray_at(pos_glitch)
	var h_gl: Dictionary = cc.handle_player_shot(
		pid1, "pistol", Vector2(0.4, 0.5), r_gl["origin"], r_gl["dir"], null
	)
	_assert_eq(int(h_gl["points"]), -100, "Solo glitch target gives -100")
	_assert_eq(cc.get_player_combo(pid1), 0, "Glitch resets combo")
	_assert_eq(cc.get_player_round_score(pid1), 125, "Solo post-glitch score = 125")


func test_quick_draw_false_start_lock_and_reaction_scoring() -> void:
	var p1: Dictionary = _connect_virtual_player("dev-qd1", "QuickOne")
	var p2: Dictionary = _connect_virtual_player("dev-qd2", "QuickTwo")
	var pid1: String = str(p1["player_id"])
	var pid2: String = str(p2["player_id"])
	var peer1: int = int(p1["peer_id"])

	var qd := MiniQuickDraw.new()
	_track_node(qd)
	qd.start_round([pid1, pid2], {
		"duration_sec": 25.0,
		"hold_min_sec": 1.6,
		"hold_max_sec": 1.6,
		"seed": 11,
	})
	_assert_eq(qd.get_phase_name(), "HOLD_FIRE", "Starts in HOLD_FIRE phase")

	# P1 shoots early -> False Start (1.5s lock, -100, haptic "hazard")
	var fs_res: Dictionary = qd.handle_player_shot(
		pid1, "pistol", Vector2(0.5, 0.5), Vector3(0.0, 2.2, 2.5), Vector3.FORWARD, null
	)
	_assert_true(bool(fs_res.get("false_start", false)), "Early shot triggers false_start")
	_assert_true(bool(fs_res.get("locked", false)), "False start triggers weapon lock")
	_assert_eq(int(fs_res.get("points", 0)), -100, "False start penalty is -100")
	_assert_true(absf(qd.get_lock_remaining(pid1) - 1.5) < 0.01, "Lock duration is 1.5s")

	var p1_out: Array[Dictionary] = NetHost.pop_virtual_outbound(peer1)
	var got_hazard: bool = false
	for msg: Dictionary in p1_out:
		if str(msg.get("type", "")) == "HAPTIC" and str(msg["payload"].get("pattern", "")) == "hazard":
			got_hazard = true
	_assert_true(got_hazard, "False start sends hazard haptic to player")

	# Shooting during lock is ignored
	qd.tick(0.5)
	var locked_shot: Dictionary = qd.handle_player_shot(
		pid1, "pistol", Vector2(0.5, 0.5), Vector3(0.0, 2.2, 2.5), Vector3.FORWARD, null
	)
	_assert_true(bool(locked_shot.get("locked", false)), "Locked player cannot shoot")

	# Advance past 1.6s hold (already ticked 0.5s; tick 1.15s more -> DRAW! & P1 lock expires at 1.5s)
	qd.tick(1.15)
	_assert_eq(qd.get_phase_name(), "DRAW", "Transitions to DRAW after hold_fire")
	var tgt: Dictionary = qd.get_active_target()
	_assert_true(not tgt.is_empty(), "Hologram target spawns on DRAW!")
	var ray: Dictionary = _aim_ray_at(tgt["pos"])

	# P2 hits first at +180ms
	qd.tick(0.18)
	var hit1: Dictionary = qd.handle_player_shot(
		pid2, "pistol", Vector2(0.5, 0.5), ray["origin"], ray["dir"], null
	)
	_assert_true(bool(hit1.get("hit", false)), "P2 hits holo target")
	_assert_eq(int(hit1.get("place", 0)), 1, "P2 is #1 fastest")
	_assert_eq(int(hit1.get("points", 0)), 400, "#1 gets +400")
	_assert_eq(qd.get_best_reaction_ms(pid2), 180, "P2 reaction time recorded as 180ms")

	# P1 hits second at +320ms
	qd.tick(0.14)
	var hit2: Dictionary = qd.handle_player_shot(
		pid1, "pistol", Vector2(0.5, 0.5), ray["origin"], ray["dir"], null
	)
	_assert_true(bool(hit2.get("hit", false)), "Unlocked P1 hits holo target #2")
	_assert_eq(int(hit2.get("place", 0)), 2, "P1 is #2")
	_assert_eq(int(hit2.get("points", 0)), 200, "#2 gets +200")
	_assert_eq(qd.get_best_reaction_ms(pid1), 320, "P1 reaction time recorded as 320ms")


func test_missile_rain_standard_golden_rail_and_streak_reset() -> void:
	var p1: Dictionary = _connect_virtual_player("dev-mr1", "Interceptor")
	var pid1: String = str(p1["player_id"])

	var mr := MiniMissileRain.new()
	_track_node(mr)
	mr.start_round([pid1], {"duration_sec": 25.0, "initial_missiles": 0, "seed": 22})

	# Standard missile -> +100
	var std_pos := Vector3(-2.0, 5.0, -16.0)
	mr.spawn_missile(false, std_pos, 2.0)
	var r_std: Dictionary = _aim_ray_at(std_pos)
	var h_std: Dictionary = mr.handle_player_shot(
		pid1, "pistol", Vector2(0.4, 0.3), r_std["origin"], r_std["dir"], null
	)
	_assert_true(bool(h_std["hit"]), "Standard missile hit")
	_assert_eq(int(h_std["destroyed_count"]), 1, "Standard missile destroyed in 1 hit")
	_assert_eq(int(h_std["points"]), 100, "Standard missile awards +100")
	_assert_eq(mr.get_defense_streak(), 1, "Defense streak = 1")

	# Golden Warhead with pistol -> requires 2 hits (+300 + 15 streak bonus = 315)
	var gold_pos := Vector3(1.5, 5.5, -18.0)
	mr.spawn_missile(true, gold_pos, 2.0)
	var r_gold: Dictionary = _aim_ray_at(gold_pos)
	var h_g1: Dictionary = mr.handle_player_shot(
		pid1, "pistol", Vector2(0.6, 0.3), r_gold["origin"], r_gold["dir"], null
	)
	_assert_true(bool(h_g1["hit"]), "Golden Warhead hit #1 registered")
	_assert_eq(int(h_g1["destroyed_count"]), 0, "Golden Warhead survives 1 pistol hit")
	_assert_eq(int(h_g1["points"]), 0, "No destruction points on 1st hit")

	var h_g2: Dictionary = mr.handle_player_shot(
		pid1, "pistol", Vector2(0.6, 0.3), r_gold["origin"], r_gold["dir"], null
	)
	_assert_eq(int(h_g2["destroyed_count"]), 1, "Golden Warhead destroyed on 2nd pistol hit")
	_assert_eq(int(h_g2["points"]), 315, "Golden Warhead = +300 + 15 streak bonus")
	_assert_eq(mr.get_defense_streak(), 2, "Defense streak = 2")

	# Golden Warhead with rail -> 1-hit instant destroy (+300 + 30 streak bonus = 330)
	var rail_pos := Vector3(0.0, 6.0, -17.0)
	mr.spawn_missile(true, rail_pos, 2.0)
	var r_rail: Dictionary = _aim_ray_at(rail_pos)
	var h_rail: Dictionary = mr.handle_player_shot(
		pid1, "rail", Vector2(0.5, 0.2), r_rail["origin"], r_rail["dir"], null
	)
	_assert_eq(int(h_rail["destroyed_count"]), 1, "Rail destroys Golden Warhead in 1 hit")
	_assert_eq(int(h_rail["points"]), 330, "Rail Golden Warhead = +300 + 30 streak bonus")
	_assert_eq(mr.get_missiles_destroyed(pid1), 3, "Tracks 3 missiles destroyed for P1")

	# Falling missile hits deck -> resets defense_streak to 0
	mr.spawn_missile(false, Vector3(0.0, 0.8, -16.0), 3.0)
	mr.tick(0.3)
	_assert_eq(mr.get_missiles_missed(), 1, "Missile impact counted as missed")
	_assert_eq(mr.get_defense_streak(), 0, "Deck impact resets defense streak to 0")


func test_podium_award_resolver_titles_and_tiebreak() -> void:
	# Scenario A: 4P exercising APEX MARKSMAN, DEADEYE, SPEED DEMON, MISSILE BUSTER
	var res_a: Dictionary = PodiumAwardResolver.resolve([
		{
			"player_id": "P1", "name": "Ace", "score": 2100,
			"shots_fired": 30, "shots_hit": 18, "best_reaction_ms": 290, "missiles_destroyed": 3,
		},
		{
			"player_id": "P2", "name": "Hawk", "score": 1600,
			"shots_fired": 12, "shots_hit": 10, "best_reaction_ms": 340, "missiles_destroyed": 2,
		},
		{
			"player_id": "P3", "name": "Flash", "score": 1400,
			"shots_fired": 15, "shots_hit": 8, "best_reaction_ms": 175, "missiles_destroyed": 1,
		},
		{
			"player_id": "P4", "name": "Flak", "score": 1100,
			"shots_fired": 20, "shots_hit": 9, "best_reaction_ms": 420, "missiles_destroyed": 7,
		},
	])
	var st_a: Array = res_a["standings"]
	_assert_eq(st_a[0]["title"], PodiumAwardResolver.TITLE_APEX_MARKSMAN, "Rank 1 = APEX MARKSMAN")
	_assert_eq(st_a[1]["title"], PodiumAwardResolver.TITLE_DEADEYE, "83% with 12 shots = DEADEYE")
	_assert_eq(st_a[2]["title"], PodiumAwardResolver.TITLE_SPEED_DEMON, "175ms = SPEED DEMON")
	_assert_eq(
		st_a[3]["title"],
		PodiumAwardResolver.TITLE_MISSILE_BUSTER,
		"7 missiles = MISSILE BUSTER"
	)
	_assert_eq(typeof(st_a[0]["score"]), TYPE_INT, "Score is pure int")
	_assert_eq(typeof(st_a[1]["accuracy_pct"]), TYPE_INT, "Accuracy is pure int")

	# Scenario B: TRIGGER HAPPY, PACIFIST, and DEADEYE min-10-shots guard
	var res_b: Dictionary = PodiumAwardResolver.resolve([
		{
			"player_id": "P1", "score": 1500,
			"shots_fired": 10, "shots_hit": 7, "best_reaction_ms": 250, "missiles_destroyed": 2,
		},
		{
			# 100% accuracy but only 5 shots (< 10) -> NOT DEADEYE! Wins TRIGGER HAPPY? No, P2 has 45 shots!
			"player_id": "P2", "score": 900,
			"shots_fired": 45, "shots_hit": 10, "best_reaction_ms": 0, "missiles_destroyed": 0,
		},
		{
			"player_id": "P3", "score": 600,
			"shots_fired": 5, "shots_hit": 5, "best_reaction_ms": 0, "missiles_destroyed": 0,
		},
		{
			"player_id": "P4", "score": 0,
			"shots_fired": 4, "shots_hit": 0, "best_reaction_ms": 0, "missiles_destroyed": 0,
		},
	])
	var tw_b: Dictionary = res_b["title_winners"]
	_assert_eq(tw_b[PodiumAwardResolver.TITLE_DEADEYE], "", "<10 shots cannot win DEADEYE")
	_assert_eq(tw_b[PodiumAwardResolver.TITLE_TRIGGER_HAPPY], "P2", "45 shots wins TRIGGER HAPPY")
	_assert_eq(tw_b[PodiumAwardResolver.TITLE_PACIFIST], "P4", "0 hits wins PACIFIST")
	var st_b: Array = res_b["standings"]
	_assert_eq(st_b[1]["title"], PodiumAwardResolver.TITLE_TRIGGER_HAPPY, "P2 awarded TRIGGER HAPPY")
	_assert_eq(st_b[3]["title"], PodiumAwardResolver.TITLE_PACIFIST, "P4 awarded PACIFIST")

	# Scenario C: Deterministic tie-break: score -> accuracy -> reaction ms -> player_id
	var res_tie: Dictionary = PodiumAwardResolver.resolve([
		{
			"player_id": "P4", "score": 1000,
			"shots_fired": 10, "shots_hit": 5, "best_reaction_ms": 200, "missiles_destroyed": 0,
		},
		{
			"player_id": "P3", "score": 1000,
			"shots_fired": 10, "shots_hit": 8, "best_reaction_ms": 300, "missiles_destroyed": 0,
		},
		{
			"player_id": "P2", "score": 1000,
			"shots_fired": 10, "shots_hit": 8, "best_reaction_ms": 220, "missiles_destroyed": 0,
		},
		{
			"player_id": "P1", "score": 1000,
			"shots_fired": 10, "shots_hit": 8, "best_reaction_ms": 220, "missiles_destroyed": 0,
		},
	])
	var st_tie: Array = res_tie["standings"]
	_assert_eq(st_tie[0]["player_id"], "P1", "Tie-break: same score/acc/ms -> P1 before P2")
	_assert_eq(st_tie[1]["player_id"], "P2", "Tie-break: P2 second")
	_assert_eq(st_tie[2]["player_id"], "P3", "Tie-break: 300ms third")
	_assert_eq(st_tie[3]["player_id"], "P4", "Tie-break: lower accuracy 50% fourth")


func test_blitz_coordinator_full_cycle_and_save_store() -> void:
	_connect_virtual_player("dev-bc1", "Alpha")
	_connect_virtual_player("dev-bc2", "Bravo")

	var coord := BlitzCoordinator.new()
	_track_node(coord)
	var finished_results: Array[Dictionary] = []
	coord.mode_finished.connect(func(res: Dictionary) -> void:
		finished_results.append(res)
	)

	coord.start_mode({
		"intro_duration_s": 0.2,
		"round_duration_s": 0.6,
		"intermission_duration_s": 0.2,
		"quick_draw_config": {"hold_min_sec": 0.1, "hold_max_sec": 0.1},
	})
	_assert_eq(coord.get_phase_name(), "INTRO", "Starts in Round 1 INTRO")

	# Step through Round 1 (Color Clash)
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "PLAYING", "Entered Round 1 PLAYING")
	var cc: MiniColorClash = coord.get_active_mini_game() as MiniColorClash
	_assert_true(cc != null, "Active mini-game is MiniColorClash")
	if cc != null:
		var pos_p1 := Vector3(0.0, 2.5, -14.0)
		cc.spawn_target("player", "P1", pos_p1, 4.0)
		var r1: Dictionary = _aim_ray_at(pos_p1)
		coord.handle_player_shot("P1", "pistol", Vector2(0.5, 0.5), r1["origin"], r1["dir"], null)
	coord.tick_mode(0.65, 0.65)
	_assert_eq(coord.get_phase_name(), "INTERMISSION", "Entered Round 1 INTERMISSION")
	_assert_eq(
		GameManager.state,
		GameManager.GameState.BLITZ_INTERMISSION,
		"GameManager in BLITZ_INTERMISSION"
	)

	# Step through Round 2 (Quick Draw)
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "INTRO", "Entered Round 2 INTRO")
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "PLAYING", "Entered Round 2 PLAYING")
	coord.tick_mode(0.15, 0.15)
	var qd: MiniQuickDraw = coord.get_active_mini_game() as MiniQuickDraw
	_assert_true(qd != null, "Active mini-game is MiniQuickDraw")
	if qd != null and not qd.get_active_target().is_empty():
		var tgt: Dictionary = qd.get_active_target()
		var rq: Dictionary = _aim_ray_at(tgt["pos"])
		coord.tick_mode(0.12, 0.12)
		coord.handle_player_shot("P2", "pistol", Vector2(0.5, 0.5), rq["origin"], rq["dir"], null)
	coord.tick_mode(0.45, 0.45)
	_assert_eq(coord.get_phase_name(), "INTERMISSION", "Entered Round 2 INTERMISSION")

	# Step through Round 3 (Missile Rain)
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "INTRO", "Entered Round 3 INTRO")
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "PLAYING", "Entered Round 3 PLAYING")
	var mr: MiniMissileRain = coord.get_active_mini_game() as MiniMissileRain
	_assert_true(mr != null, "Active mini-game is MiniMissileRain")
	if mr != null:
		var m_pos := Vector3(0.0, 5.0, -16.0)
		mr.spawn_missile(true, m_pos, 1.5)
		var rm: Dictionary = _aim_ray_at(m_pos)
		coord.handle_player_shot("P1", "rail", Vector2(0.5, 0.3), rm["origin"], rm["dir"], null)
	coord.tick_mode(0.65, 0.65)
	_assert_eq(coord.get_phase_name(), "INTERMISSION", "Entered Round 3 INTERMISSION")

	# Finish Round 3 Intermission -> mode_finished + SaveStore
	coord.tick_mode(0.25, 0.25)
	_assert_eq(coord.get_phase_name(), "FINISHED", "BlitzCoordinator finished")
	_assert_eq(finished_results.size(), 1, "mode_finished emitted once")
	_assert_eq(GameManager.state, GameManager.GameState.RESULTS, "GameManager transitioned to RESULTS")

	var board: Array[Dictionary] = SaveStore.get_blitz_leaderboard()
	_assert_eq(board.size(), 1, "Blitz result saved to SaveStore leaderboard")
	if not board.is_empty():
		_assert_true(int(board[0]["score"]) > 0, "Saved winner score > 0")
	var stats: Dictionary = SaveStore.get_lifetime_stats()
	_assert_eq(int(stats["games_played"]), 1, "Lifetime games_played incremented")


func test_podium_stage_and_round_summary_overlay() -> void:
	# 1. PodiumStage
	var podium_scene: PackedScene = load("res://scenes/arena/podium_stage.tscn") as PackedScene
	_assert_true(podium_scene != null, "podium_stage.tscn loads")
	if podium_scene != null:
		var podium: PodiumStage = podium_scene.instantiate() as PodiumStage
		_track_node(podium)
		if _tree != null and _tree.root != null:
			_tree.root.add_child(podium)
		var resolved: Dictionary = PodiumAwardResolver.resolve([
			{"player_id": "P1", "name": "Ace", "score": 1800, "shots_fired": 20, "shots_hit": 16},
			{"player_id": "P2", "name": "Hawk", "score": 1200, "shots_fired": 12, "shots_hit": 10},
			{"player_id": "P3", "name": "Volt", "score": 900, "shots_fired": 15, "shots_hit": 6},
			{"player_id": "P4", "name": "Zen", "score": 100, "shots_fired": 5, "shots_hit": 0},
		])
		var standings: Array[Dictionary] = []
		for item: Variant in resolved["standings"]:
			standings.append(item as Dictionary)
		podium.present_podium(standings)
		_assert_true(podium.is_animating(), "Podium starts rising animation")
		podium.advance_animation(1.3)
		_assert_true(not podium.is_animating(), "Podium animation finishes after 1.3s")
		_assert_true(
			podium.get_pedestal_height(0) > podium.get_pedestal_height(1)
			and podium.get_pedestal_height(1) > podium.get_pedestal_height(2)
			and podium.get_pedestal_height(2) > podium.get_pedestal_height(3),
			"Pedestal heights strictly ordered #1 > #2 > #3 > #4"
		)
		var t1: Dictionary = podium.get_pedestal_texts(0)
		_assert_true(str(t1["info"]).contains("1800 PTS"), "Pedestal #1 displays score")
		_assert_true(str(t1["title"]).contains("APEX MARKSMAN"), "Pedestal #1 displays title")

	# 2. RoundSummaryOverlay (Operation + Party Blitz + D-pad + Crosshair shot)
	SaveStore.record_operation_result(4200, 1, 84, 2, true)
	SaveStore.record_blitz_result(2400, "P2", 79, 3)

	var sum_scene: PackedScene = load("res://ui/round_summary_overlay.tscn") as PackedScene
	_assert_true(sum_scene != null, "round_summary_overlay.tscn loads")
	if sum_scene != null:
		var overlay: RoundSummaryOverlay = sum_scene.instantiate() as RoundSummaryOverlay
		_track_node(overlay)
		if _tree != null and _tree.root != null:
			_tree.root.add_child(overlay)

		var play_calls: Array[int] = [0]
		var lobby_calls: Array[int] = [0]
		overlay.play_again_requested.connect(func() -> void: play_calls[0] += 1)
		overlay.return_lobby_requested.connect(func() -> void: lobby_calls[0] += 1)

		overlay.show_operation_results({
			"mode": "operation",
			"victory": true,
			"stage": 1,
			"team_score": 4200,
			"accuracy_pct": 84,
			"boss_defeated": true,
			"players": [
				{"player_id": "P1", "score": 2500, "accuracy_pct": 88, "crit_hits": 9, "max_combo": 14},
				{"player_id": "P2", "score": 1700, "accuracy_pct": 79, "crit_hits": 5, "max_combo": 8},
			],
		})
		var op_snap: Dictionary = overlay.get_displayed_snapshot()
		_assert_true(bool(op_snap["visible"]), "Overlay visible after show_operation_results")
		_assert_true(str(op_snap["header"]).contains("VICTORY"), "Operation Victory header shown")
		_assert_eq((op_snap["left_rows"] as Array).size(), 2, "2 pilot rows shown")
		_assert_eq((op_snap["right_rows"] as Array).size(), 1, "Top-5 Op leaderboard populated")

		overlay.show_blitz_results({
			"mode": "party_blitz",
			"winner_id": "P2",
			"winner_score": 2400,
			"winner_accuracy_pct": 79,
			"standings": [
				{
					"rank": 1, "player_id": "P2", "score": 2400, "accuracy_pct": 79,
					"title": "APEX MARKSMAN", "best_reaction_ms": 210,
				},
				{
					"rank": 2, "player_id": "P1", "score": 1900, "accuracy_pct": 85,
					"title": "DEADEYE", "best_reaction_ms": 250,
				},
			],
		})
		var bl_snap: Dictionary = overlay.get_displayed_snapshot()
		_assert_true(str(bl_snap["header"]).contains("PODIUM"), "Blitz Podium header shown")
		_assert_eq((bl_snap["right_rows"] as Array).size(), 1, "Top-5 Blitz leaderboard populated")

		# Crosshair shot on PLAY AGAIN and RETURN TO LOBBY
		var shot_play: String = overlay.handle_shot(Vector2(0.35, 0.87))
		_assert_eq(shot_play, "play_again", "Crosshair shot triggers PLAY AGAIN")
		_assert_eq(play_calls[0], 1, "play_again_requested emitted once")

		var shot_lobby: String = overlay.handle_shot(Vector2(0.65, 0.87))
		_assert_eq(shot_lobby, "return_lobby", "Crosshair shot triggers RETURN TO LOBBY")
		_assert_eq(lobby_calls[0], 1, "return_lobby_requested emitted once")

		# D-pad focus switching & activation
		overlay.set_focused_action("play_again")
		_assert_eq(overlay.activate_focused(), "play_again", "D-pad accept triggers focused button")
		_assert_eq(play_calls[0], 2, "play_again_requested emitted via D-pad")
