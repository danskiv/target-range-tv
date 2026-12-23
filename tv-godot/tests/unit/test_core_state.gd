extends RefCounted
## Unit tests for CombatClock, ObjectPool, GameManager, NetHost, SaveStore, AudioDirector.

var _failures: Array[String] = []
var _tree: SceneTree = null
var _temp_save_path: String = "/tmp/pulse_strike_test_save.json"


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


func after_each() -> void:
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


func _cleanup_temp_save() -> void:
	if FileAccess.file_exists(_temp_save_path):
		DirAccess.remove_absolute(_temp_save_path)
	if FileAccess.file_exists(_temp_save_path + ".tmp"):
		DirAccess.remove_absolute(_temp_save_path + ".tmp")


func _hello_env(seq: int, name_str: String, dev_id: String, token: Variant = null) -> Dictionary:
	return {
		"v": 3,
		"type": "HELLO",
		"ts": 1000,
		"seq": seq,
		"player_id": null,
		"payload": {
			"name": name_str,
			"device_id": dev_id,
			"reconnect_token": token,
			"room_code": GameManager.room_code,
		},
	}


func test_combat_clock_overdrive_and_reset() -> void:
	var clock := CombatClock.new()
	_assert_approx(clock.tick(0.5), 0.5, 0.0001, "Normal clock is 1.0x")

	clock.start_overdrive(5.0, 0.4)
	_assert_true(clock.is_overdrive_active(), "Overdrive should be active")
	_assert_approx(clock.world_time_scale, 0.4, 0.0001, "Overdrive scale is 0.4x")
	_assert_approx(clock.tick(2.5), 1.0, 0.0001, "2.5s real at 0.4x = 1.0s world")
	_assert_approx(clock.overdrive_remaining, 2.5, 0.0001, "Remaining overdrive = 2.5s")

	var split_dt: float = clock.tick(3.0)
	_assert_approx(split_dt, 1.5, 0.0001, "2.5s*0.4 + 0.5s*1.0 = 1.5s")
	_assert_true(not clock.is_overdrive_active(), "Overdrive expires after 5.0s")
	_assert_approx(clock.world_time_scale, 1.0, 0.0001, "Scale returns to 1.0x")

	clock.start_overdrive(5.0, 0.4)
	clock.reset()
	_assert_true(not clock.is_overdrive_active(), "Reset clears overdrive")


func test_object_pool_prewarm_acquire_release() -> void:
	var holder := Node.new()
	var pool := ObjectPool.new()
	var alloc_count: Array[int] = [0]
	var factory := func() -> Node:
		alloc_count[0] += 1
		return Node2D.new()

	pool.setup(holder, factory, 3)
	_assert_eq(alloc_count[0], 3, "Pre-warms exact capacity")
	_assert_eq(pool.active_count(), 0, "Initially 0 active")
	_assert_eq(holder.get_child_count(), 3, "Children attached to parent")

	var n1: Node = pool.acquire()
	var n2: Node = pool.acquire()
	var n3: Node = pool.acquire()
	var n4: Node = pool.acquire()
	_assert_true(n1 != null and n2 != null and n3 != null, "Acquires 3 nodes")
	_assert_eq(n4, null, "Non-recycling pool returns null at capacity")
	_assert_eq(alloc_count[0], 3, "Zero extra allocation after setup")
	_assert_eq(pool.active_count(), 3, "Active count is 3")

	pool.release(n2)
	_assert_eq(pool.active_count(), 2, "Release decrements active_count")
	pool.release_all()
	_assert_eq(pool.active_count(), 0, "release_all returns all to pool")
	pool.clear()
	holder.free()


func test_no_autostart_and_calibration_single_lock_anti_race() -> void:
	var p1_peer: int = NetHost.register_virtual_peer(1000)
	var p2_peer: int = NetHost.register_virtual_peer(1000)
	NetHost.process_incoming_envelope(p1_peer, _hello_env(1, "Alpha", "dev-a"), 1000)
	NetHost.process_incoming_envelope(p2_peer, _hello_env(1, "Bravo", "dev-b"), 1000)

	_assert_eq(
		GameManager.state,
		GameManager.GameState.LOBBY,
		"Player join must never auto-start match"
	)
	_assert_eq(GameManager.get_connected_count(), 2, "2 players connected")

	NetHost.pop_virtual_outbound(p1_peer)
	NetHost.pop_virtual_outbound(p2_peer)

	NetHost.process_incoming_envelope(p1_peer, {
		"v": 3, "type": "CALIB_START", "ts": 1100, "seq": 2, "player_id": "P1", "payload": {}
	}, 1100)
	_assert_eq(GameManager.state, GameManager.GameState.CALIBRATING, "Entered CALIBRATING")
	_assert_eq(GameManager.active_calib_player, "P1", "P1 holds calibration lock")
	_assert_true(not GameManager.start_countdown(), "Countdown blocked while calibrating")

	NetHost.process_incoming_envelope(p2_peer, {
		"v": 3, "type": "CALIB_START", "ts": 1150, "seq": 2, "player_id": "P2", "payload": {}
	}, 1150)
	var p2_out: Array[Dictionary] = NetHost.pop_virtual_outbound(p2_peer)
	_assert_true(not p2_out.is_empty(), "P2 receives CALIB_RESULT rejection")
	if not p2_out.is_empty():
		_assert_eq(
			p2_out[-1]["payload"]["reason"],
			"CALIB_BUSY_OTHER_PLAYER",
			"P2 blocked by single calibration lock"
		)

	for step: int in range(5):
		var payload: Dictionary = {"step": step}
		if step == 4:
			payload["fit_ok"] = true
			payload["residual"] = 0.012
		NetHost.process_incoming_envelope(p1_peer, {
			"v": 3, "type": "CALIB_CAPTURE", "ts": 1200 + step, "seq": 3 + step,
			"player_id": "P1", "payload": payload,
		}, 1200 + step)

	_assert_eq(GameManager.state, GameManager.GameState.LOBBY, "Returned to LOBBY after step 4")
	_assert_eq(GameManager.active_calib_player, null, "Calibration lock released")
	_assert_true(GameManager.start_countdown(), "Countdown allowed after calibration")


func test_calibration_disconnect_releases_lock() -> void:
	var p1_peer: int = NetHost.register_virtual_peer(1000)
	NetHost.process_incoming_envelope(p1_peer, _hello_env(1, "Alpha", "dev-a"), 1000)
	NetHost.process_incoming_envelope(p1_peer, {
		"v": 3, "type": "CALIB_START", "ts": 1100, "seq": 2, "player_id": "P1", "payload": {}
	}, 1100)
	_assert_eq(GameManager.state, GameManager.GameState.CALIBRATING, "Calibrating active")
	NetHost.step_network(6500, 0.016)
	_assert_eq(GameManager.active_calib_player, null, "Disconnect releases calibration lock")
	_assert_eq(GameManager.state, GameManager.GameState.LOBBY, "Disconnect returns TV to LOBBY")


func test_slot_reclaim_eviction_room_full_and_aim_seq() -> void:
	var peers: Array[int] = []
	var tokens: Array[String] = []
	for i: int in range(4):
		var pid: int = NetHost.register_virtual_peer(2000)
		peers.append(pid)
		NetHost.process_incoming_envelope(pid, _hello_env(1, "P%d" % i, "dev-%d" % i), 2000)
		var msgs: Array[Dictionary] = NetHost.pop_virtual_outbound(pid)
		_assert_true(not msgs.is_empty(), "Outbound must not be empty")
		if not msgs.is_empty():
			_assert_eq(msgs[0]["type"], "WELCOME", "First outbound must be WELCOME")
			tokens.append(str(msgs[0]["payload"]["reconnect_token"]))
		else:
			tokens.append("")

	var fifth: int = NetHost.register_virtual_peer(2010)
	NetHost.process_incoming_envelope(fifth, _hello_env(1, "Extra", "dev-5"), 2010)
	var fifth_close: Dictionary = NetHost.get_peer_close_info(fifth)
	_assert_true(bool(fifth_close["closed"]), "5th player closed")
	_assert_eq(fifth_close["code"], WsProtocol.CLOSE_ROOM_FULL, "5th player closed with 4001")

	var p1_slot: PlayerSlot = GameManager.get_slot("P1")
	p1_slot.score = 750
	p1_slot.combo = 5
	p1_slot.weapon_id = "rail"
	p1_slot.ammo = 2
	p1_slot.max_ammo = 3
	var epoch_before: int = p1_slot.session_epoch

	var p1_dup: int = NetHost.register_virtual_peer(2100)
	NetHost.process_incoming_envelope(
		p1_dup,
		_hello_env(1, "AlphaReclaim", "dev-0", tokens[0]),
		2100
	)
	var old_close: Dictionary = NetHost.get_peer_close_info(peers[0])
	_assert_eq(old_close["code"], WsProtocol.CLOSE_SESSION_REPLACED, "Old peer evicted with 4002")
	_assert_eq(p1_slot.score, 750, "Reclaim preserves score")
	_assert_eq(p1_slot.weapon_id, "rail", "Reclaim preserves weapon")
	_assert_eq(p1_slot.ammo, 2, "Reclaim preserves ammo")
	_assert_eq(p1_slot.session_epoch, epoch_before + 1, "Eviction/reclaim increments session_epoch")

	NetHost.process_incoming_envelope(p1_dup, {
		"v": 3, "type": "AIM", "ts": 2200, "seq": 10, "player_id": "P1",
		"payload": {"nx": 0.8, "ny": 0.2, "raw_q_valid": true},
	}, 2200)
	NetHost.process_incoming_envelope(p1_dup, {
		"v": 3, "type": "AIM", "ts": 2201, "seq": 9, "player_id": "P1",
		"payload": {"nx": 0.1, "ny": 0.9, "raw_q_valid": true},
	}, 2201)
	_assert_approx(p1_slot.aim_norm.x, 0.8, 0.0001, "Out-of-order AIM must be dropped")


func test_heartbeat_timeout_failsafe_fire_stop_and_grace_window() -> void:
	var p1_peer: int = NetHost.register_virtual_peer(3000)
	NetHost.process_incoming_envelope(p1_peer, _hello_env(1, "Gunner", "dev-g"), 3000)
	NetHost.process_incoming_envelope(p1_peer, {
		"v": 3, "type": "WEAPON_SELECT", "ts": 3010, "seq": 2,
		"player_id": "P1", "payload": {"weapon": "smg"},
	}, 3010)
	NetHost.process_incoming_envelope(p1_peer, {
		"v": 3, "type": "FIRE_START", "ts": 3020, "seq": 3,
		"player_id": "P1", "payload": {"shot_seq": 1},
	}, 3020)
	var slot: PlayerSlot = GameManager.get_slot("P1")
	_assert_true(slot != null, "P1 slot exists")
	if slot == null:
		return
	_assert_true(slot.is_firing, "SMG firing active after FIRE_START")
	_assert_eq(slot.ammo, 23, "SMG fired 1 round")

	GameManager.tick_simulation(0.10)
	_assert_eq(slot.ammo, 22, "SMG auto-fired 2nd round on host")

	NetHost.step_network(8100, 0.016)
	var close_info: Dictionary = NetHost.get_peer_close_info(p1_peer)
	_assert_eq(close_info["code"], WsProtocol.CLOSE_HEARTBEAT_TIMEOUT, "Timeout closes with 4004")
	_assert_true(not slot.is_firing, "Fail-safe FIRE_STOP stops SMG firing on disconnect")
	_assert_eq(
		slot.slot_state,
		PlayerSlot.SlotState.DISCONNECTED_GRACE,
		"Slot enters DISCONNECTED_GRACE"
	)

	NetHost.step_network(12000, 0.016)
	_assert_eq(slot.slot_state, PlayerSlot.SlotState.FREE, "Slot frees after 3s lobby grace")


func test_overdrive_trigger_and_save_store_atomic_roundtrip() -> void:
	var p1_peer: int = NetHost.register_virtual_peer(4000)
	NetHost.process_incoming_envelope(p1_peer, _hello_env(1, "Ace", "dev-ace"), 4000)
	_assert_true(GameManager.start_countdown(), "Countdown starts")
	GameManager.set_state(GameManager.GameState.PLAYING)
	_assert_eq(GameManager.team_shield, 100, "1P Team Shield = 100")

	GameManager.add_overdrive(100.0)
	NetHost.process_incoming_envelope(p1_peer, {
		"v": 3, "type": "OVERDRIVE_TRIGGER", "ts": 4100, "seq": 2,
		"player_id": "P1", "payload": {},
	}, 4100)
	_assert_true(GameManager.combat_clock.is_overdrive_active(), "Overdrive activated")
	_assert_approx(GameManager.combat_clock.world_time_scale, 0.4, 0.0001, "0.4x world scale")

	SaveStore.set_save_path(_temp_save_path, true)
	SaveStore.record_operation_result(1250, 1, 88, 2, true)
	SaveStore.record_player_shots(50, 44, 12)
	_assert_true(FileAccess.file_exists(_temp_save_path), "Save file written")
	_assert_true(not FileAccess.file_exists(_temp_save_path + ".tmp"), "Temp file renamed away")

	SaveStore.set_save_path(_temp_save_path, true)
	var op_board: Array[Dictionary] = SaveStore.get_operation_leaderboard()
	var stats: Dictionary = SaveStore.get_lifetime_stats()
	_assert_eq(op_board.size(), 1, "Reloaded 1 operation score")
	_assert_eq(op_board[0]["score"], 1250, "Score integer preserved")
	_assert_eq(typeof(op_board[0]["score"]), TYPE_INT, "Score is pure int")
	_assert_eq(stats["bosses_defeated"], 1, "Bosses defeated = 1")
	_assert_eq(stats["total_crit_hits"], 12, "Total crit hits = 12")


func test_audio_director_dummy_safe_queue_and_ttl_drop() -> void:
	_assert_eq(AudioDirector.sfx_pool_size(), 16, "16 SFX players pooled")
	_assert_eq(AudioDirector.music_stem_count(), 2, "2 music stems")
	_assert_true(
		AudioDirector.play_sfx("missing_clip", "res://assets/audio/nonexistent.ogg"),
		"Missing audio file does not error"
	)

	AudioDirector.queue_announcer("first_line", "", 3000, 1.0, 1000)
	AudioDirector.queue_announcer("expired_line", "", 500, 1.0, 1000)
	AudioDirector.queue_announcer("valid_line", "", 5000, 1.0, 1000)

	_assert_true(AudioDirector.is_announcer_busy(), "First clip playing")
	_assert_eq(AudioDirector.played_announcer_ids, ["first_line"], "First clip started")

	AudioDirector.advance_announcer_timer(1.1, 2100)
	_assert_eq(AudioDirector.dropped_announcer_count, 1, "Expired clip dropped by TTL")
	_assert_eq(
		AudioDirector.played_announcer_ids,
		["first_line", "valid_line"],
		"FIFO queue played non-expired line next"
	)


func test_real_websocket_loopback_handshake() -> void:
	var test_ws_port: int = 18095
	var test_beacon_port: int = 18097
	var err: Error = NetHost.start_host(test_ws_port, test_beacon_port)
	_assert_eq(err, OK, "NetHost starts on test WS port")

	var client := WebSocketPeer.new()
	var conn_err: Error = client.connect_to_url("ws://127.0.0.1:%d/ws/ctrl" % test_ws_port)
	_assert_eq(conn_err, OK, "WebSocket client connects to loopback")

	var opened: bool = false
	for _i: int in range(30):
		NetHost.step_network(WsProtocol.now_ms(), 0.016)
		client.poll()
		if client.get_ready_state() == WebSocketPeer.STATE_OPEN:
			opened = true
			break
		OS.delay_msec(10)
	_assert_true(opened, "Loopback WebSocket reached STATE_OPEN")

	client.send_text(JSON.stringify(_hello_env(1, "Loopback", "dev-ws")))
	var rx_types: Array[String] = []
	for _i: int in range(30):
		NetHost.step_network(WsProtocol.now_ms(), 0.016)
		client.poll()
		while client.get_available_packet_count() > 0:
			var text: String = client.get_packet().get_string_from_utf8()
			var parsed: Variant = JSON.parse_string(text)
			if typeof(parsed) == TYPE_DICTIONARY:
				rx_types.append(str((parsed as Dictionary).get("type", "")))
		if rx_types.size() >= 3:
			break
		OS.delay_msec(10)

	client.close(1000, "DONE")
	NetHost.stop_host()

	_assert_true(rx_types.has("WELCOME"), "Received WELCOME over real WS")
	_assert_true(rx_types.has("STATE_SYNC"), "Received STATE_SYNC over real WS")
	_assert_true(rx_types.has("HUD_SYNC"), "Received HUD_SYNC over real WS")
