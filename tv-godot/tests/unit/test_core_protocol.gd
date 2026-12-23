extends RefCounted
## Unit tests for WsProtocol, UdpBeacon, and HitResolver.

var _failures: Array[String] = []
var _tree: SceneTree = null


func set_tree(tree: SceneTree) -> void:
	_tree = tree


func clear_failures() -> void:
	_failures.clear()


func get_failures() -> Array[String]:
	return _failures


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_eq(actual: Variant, expected: Variant, msg: String) -> void:
	if actual != expected:
		_failures.append("%s (expected=%s, actual=%s)" % [msg, str(expected), str(actual)])


func _assert_approx(actual: float, expected: float, eps: float, msg: String) -> void:
	if absf(actual - expected) > eps:
		_failures.append("%s (expected=%.4f, actual=%.4f)" % [msg, expected, actual])


func test_envelope_validation_and_version_mismatch() -> void:
	var raw: String = JSON.stringify({
		"v": 3,
		"type": "HELLO",
		"ts": 1734938900123,
		"seq": 1,
		"player_id": null,
		"payload": {"name": "Danas", "device_id": "dev-1"},
	})
	var res: Dictionary = WsProtocol.parse_and_validate(raw)
	_assert_true(bool(res["ok"]), "Valid v3 HELLO should pass")
	_assert_eq(res["envelope"]["seq"], 1, "seq should be int 1")

	var bad_ver: Dictionary = WsProtocol.validate_envelope({
		"v": 2,
		"type": "HELLO",
		"ts": 100,
		"seq": 1,
		"player_id": null,
		"payload": {},
	})
	_assert_true(not bool(bad_ver["ok"]), "v2 envelope must be rejected")
	_assert_eq(bad_ver["close_code"], WsProtocol.CLOSE_VERSION_MISMATCH, "Expected close code 4003")

	var null_payload: Dictionary = WsProtocol.validate_envelope({
		"v": 3,
		"type": "PING",
		"ts": 100,
		"seq": 2,
		"player_id": "P1",
		"payload": null,
	})
	_assert_true(not bool(null_payload["ok"]), "Null payload must be rejected")

	var bad_seq: Dictionary = WsProtocol.validate_envelope({
		"v": 3,
		"type": "AIM",
		"ts": 100,
		"seq": 0,
		"player_id": "P1",
		"payload": {"nx": 0.5, "ny": 0.5},
	})
	_assert_true(not bool(bad_seq["ok"]), "seq < 1 must be rejected")


func test_nan_and_inf_rejection_and_aim_clamping() -> void:
	var nan_env: Dictionary = WsProtocol.validate_envelope({
		"v": 3,
		"type": "AIM",
		"ts": 1000,
		"seq": 2,
		"player_id": "P1",
		"payload": {"nx": NAN, "ny": 0.5, "raw_q_valid": true},
	})
	_assert_true(not bool(nan_env["ok"]), "NaN inside envelope must be rejected")
	_assert_eq(nan_env["error"], "NON_FINITE_INPUT", "Expected NON_FINITE_INPUT")

	var inf_aim: Dictionary = WsProtocol.validate_aim_payload({
		"nx": 0.5,
		"ny": INF,
		"raw_q_valid": true,
	})
	_assert_true(not bool(inf_aim["ok"]), "Inf inside AIM payload must be rejected")

	var clamp_aim: Dictionary = WsProtocol.validate_aim_payload({
		"nx": -0.25,
		"ny": 1.75,
		"raw_q_valid": false,
	})
	_assert_true(bool(clamp_aim["ok"]), "Finite AIM should pass")
	_assert_approx(float(clamp_aim["nx"]), 0.0, 0.0001, "nx clamped to 0.0")
	_assert_approx(float(clamp_aim["ny"]), 1.0, 0.0001, "ny clamped to 1.0")
	_assert_eq(clamp_aim["raw_q_valid"], false, "raw_q_valid preserved")


func test_calib_points_z_order_and_all_tv_builders() -> void:
	_assert_eq(WsProtocol.CALIB_POINTS.size(), 5, "Must have 5 calibration points")
	var expected: Array = [
		[0, 0.50, 0.50, "CENTER"],
		[1, 0.05, 0.05, "TOP_LEFT"],
		[2, 0.95, 0.05, "TOP_RIGHT"],
		[3, 0.05, 0.95, "BOTTOM_LEFT"],
		[4, 0.95, 0.95, "BOTTOM_RIGHT"],
	]
	for i: int in range(5):
		var pt: Dictionary = WsProtocol.CALIB_POINTS[i]
		_assert_eq(pt["step"], expected[i][0], "Calib step mismatch")
		_assert_approx(float(pt["nx"]), float(expected[i][1]), 0.0001, "Calib nx mismatch")
		_assert_approx(float(pt["ny"]), float(expected[i][2]), 0.0001, "Calib ny mismatch")
		_assert_eq(pt["label"], expected[i][3], "Calib label mismatch")

	var welcome: Dictionary = WsProtocol.build_welcome(1, "P1", "#22D3EE", "tok", "PS42", "LOBBY", 500)
	_assert_eq(welcome["v"], 3, "WELCOME v")
	_assert_eq(welcome["type"], "WELCOME", "WELCOME type")
	_assert_eq(welcome["player_id"], "P1", "WELCOME player_id")
	_assert_eq(welcome["payload"]["calib_points"].size(), 5, "WELCOME calib_points")

	var state_sync: Dictionary = WsProtocol.build_state_sync(2, "PLAYING", "operation", 1, null, 501)
	_assert_eq(state_sync["player_id"], null, "STATE_SYNC player_id must be null")
	_assert_eq(state_sync["payload"]["state"], "PLAYING", "STATE_SYNC state")

	var hud: Dictionary = WsProtocol.build_hud_sync(3, "P2", {"ammo": 4, "score": 200}, 502)
	_assert_eq(hud["type"], "HUD_SYNC", "HUD_SYNC type")
	_assert_eq(hud["player_id"], "P2", "HUD_SYNC player_id")

	var prompt: Dictionary = WsProtocol.build_calib_prompt(4, "P1", 2, 503)
	_assert_eq(prompt["payload"]["label"], "TOP_RIGHT", "CALIB_PROMPT step 2")
	_assert_approx(float(prompt["payload"]["target_nx"]), 0.95, 0.0001, "CALIB_PROMPT nx")

	var calib_res: Dictionary = WsProtocol.build_calib_result(5, "P1", true, "OK", 504)
	_assert_eq(calib_res["payload"]["ok"], true, "CALIB_RESULT ok")

	var haptic: Dictionary = WsProtocol.build_haptic(6, "P1", "fire_rail", 505)
	_assert_eq(haptic["payload"]["pattern"], "fire_rail", "HAPTIC pattern")

	var pong: Dictionary = WsProtocol.build_pong(7, "P1", 490, 506)
	_assert_eq(pong["payload"]["client_ts"], 490, "PONG client_ts")
	_assert_eq(pong["payload"]["server_ts"], 506, "PONG server_ts")


func test_udp_beacon_lan_selection_and_discover_reply() -> void:
	var fake_ifaces: Array = [
		{"name": "lo", "addresses": ["127.0.0.1", "::1"]},
		{"name": "tun0", "addresses": ["10.8.0.2"]},
		{"name": "wg0", "addresses": ["10.10.10.1"]},
		{"name": "eth1", "addresses": ["169.254.12.34"]},
		{"name": "wlan0", "addresses": ["fe80::1", "192.168.1.50"]},
	]
	var selected: String = UdpBeacon.select_lan_ipv4(fake_ifaces)
	_assert_eq(selected, "192.168.1.50", "Must select wlan0 LAN IPv4 and exclude lo/VPN/link-local")

	var beacon := UdpBeacon.new()
	var port: int = 18096
	var err: Error = beacon.start(port)
	_assert_eq(err, OK, "UdpBeacon should listen on test port")

	var client := PacketPeerUDP.new()
	client.set_dest_address("127.0.0.1", port)
	client.put_packet("PULSE_DISCOVER".to_utf8_buffer())

	var info: Dictionary = {
		"room_code": "TST1",
		"host_name": "TEST-TV",
		"tv_ip": "192.168.1.50",
		"ws_port": 18095,
		"players_count": 2,
		"room_state": "LOBBY",
	}
	var reply_dict: Dictionary = {}
	for _attempt: int in range(10):
		beacon.poll(0.05, info)
		if client.get_available_packet_count() > 0:
			var raw: String = client.get_packet().get_string_from_utf8()
			var parsed: Variant = JSON.parse_string(raw)
			if typeof(parsed) == TYPE_DICTIONARY:
				reply_dict = parsed
				break
	client.close()
	beacon.stop()

	_assert_eq(reply_dict.get("magic", ""), "PULSE_STRIKE_BEACON", "Beacon magic mismatch")
	_assert_eq(int(reply_dict.get("v", 0)), 3, "Beacon protocol v3")
	_assert_eq(reply_dict.get("room_code", ""), "TST1", "Beacon room_code")
	_assert_eq(int(reply_dict.get("players_count", -1)), 2, "Beacon players_count")


func test_hit_resolver_weakpoint_shield_pierce_and_cover() -> void:
	_assert_eq(HitResolver.compute_hit_damage(40, true, 1.5), 60, "Pistol crit = 60")
	_assert_eq(HitResolver.compute_hit_damage(150, true, 2.2), 330, "Rail crit = 330")

	var pistol: Dictionary = {"damage": 40, "weakpoint_mult": 1.5, "pierce_count": 1}
	var shotgun: Dictionary = {
		"damage": 28,
		"weakpoint_mult": 1.25,
		"pierce_count": 1,
		"staggers_shield": true,
	}
	var rail: Dictionary = {
		"damage": 150,
		"weakpoint_mult": 2.2,
		"pierce_count": 3,
		"pierces_shield": true,
		"staggers_shield": true,
	}

	var shield_cands: Array[Dictionary] = [
		{"id": "sh1", "entity_id": "aegis1", "kind": "shield", "shield_active": true, "distance": 5.0},
		{"id": "bd1", "entity_id": "aegis1", "kind": "body", "distance": 5.4},
	]
	var res_pistol: Dictionary = HitResolver.resolve_hit_chain(shield_cands, pistol)
	_assert_true(bool(res_pistol["blocked_by_shield"]), "Pistol must be blocked by Aegis shield")
	_assert_eq(res_pistol["hits"].size(), 0, "Pistol blocked deals 0 hits")

	var res_shotgun: Dictionary = HitResolver.resolve_hit_chain(shield_cands, shotgun)
	_assert_true(bool(res_shotgun["blocked_by_shield"]), "Shotgun blocked by active shield")
	_assert_eq(res_shotgun["staggered_shields"].size(), 1, "Shotgun staggers Aegis shield")

	var multi_cands: Array[Dictionary] = [
		{"id": "sh1", "entity_id": "aegis1", "kind": "shield", "shield_active": true, "distance": 4.0},
		{"id": "wp1", "entity_id": "aegis1", "kind": "weakpoint", "distance": 4.5},
		{"id": "dr1", "entity_id": "drone1", "kind": "body", "distance": 7.0},
		{"id": "dr2", "entity_id": "drone2", "kind": "body", "distance": 9.0},
		{"id": "dr3", "entity_id": "drone3", "kind": "body", "distance": 11.0},
	]
	var res_rail: Dictionary = HitResolver.resolve_hit_chain(multi_cands, rail)
	_assert_true(not bool(res_rail["blocked_by_shield"]), "Rail pierces Aegis shield")
	_assert_eq(res_rail["hits"].size(), 3, "Rail pierces up to 3 enemies")
	_assert_eq(res_rail["total_damage"], 330 + 150 + 150, "Rail total pierce damage = 630")

	var cover_cands: Array[Dictionary] = [
		{"id": "pillar", "kind": "cover", "distance": 3.0},
		{"id": "striker", "entity_id": "st1", "kind": "weakpoint", "distance": 6.0},
	]
	var res_cover: Dictionary = HitResolver.resolve_hit_chain(cover_cands, rail)
	_assert_true(bool(res_cover["blocked_by_cover"]), "Cover must occlude targets behind it")
	_assert_eq(res_cover["hits"].size(), 0, "No hits through cover")

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var pellets: Array[Vector2] = HitResolver.compute_pellet_aims(
		Vector2(0.5, 0.5),
		5,
		6.5,
		60.0,
		16.0 / 9.0,
		rng
	)
	_assert_eq(pellets.size(), 5, "Shotgun must generate 5 pellet aims")
	var ss_res: Dictionary = HitResolver.resolve_screen_space_targets(
		Vector2(0.5, 0.5),
		Vector2(1280.0, 720.0),
		[{"id": "t1", "screen_pos": Vector2(650.0, 360.0), "radius_px": 20.0, "distance": 5.0}],
		{"damage": 40, "hit_radius_px": 18.0}
	)
	_assert_eq(ss_res["hits"].size(), 1, "Screen-space hit within combined radius")
