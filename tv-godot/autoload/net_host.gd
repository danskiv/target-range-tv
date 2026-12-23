extends Node
## Embedded WebSocket (:8095) + UDP Beacon (:8096) authoritative host for PROTOCOL-v3.

const DEFAULT_WS_PORT: int = 8095
const DEFAULT_BEACON_PORT: int = 8096
const HELLO_TIMEOUT_MS: int = 3000
const HEARTBEAT_TIMEOUT_MS: int = 5000
const GRACE_LOBBY_MS: int = 3000
const GRACE_PLAYING_MS: int = 15000
const HUD_MIN_INTERVAL_MS: int = 100

var ws_port: int = DEFAULT_WS_PORT
var beacon_port: int = DEFAULT_BEACON_PORT

var _tcp_server: TCPServer = TCPServer.new()
var _beacon: UdpBeacon = UdpBeacon.new()
var _hosting: bool = false
var _next_peer_id: int = 1
var _next_seq: int = 1
var _peers: Dictionary = {}
var _pending_hud_players: Dictionary = {}
var _last_hud_sent_ms: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_parse_cli_ports()
	if not GameManager.hud_dirty.is_connected(_on_hud_dirty):
		GameManager.hud_dirty.connect(_on_hud_dirty)
	if not GameManager.state_changed.is_connected(_on_state_changed):
		GameManager.state_changed.connect(_on_state_changed)
	start_host(ws_port, beacon_port)


func _process(delta: float) -> void:
	if not _hosting:
		return
	step_network(WsProtocol.now_ms(), delta)


func start_host(target_ws_port: int = -1, target_beacon_port: int = -1) -> Error:
	stop_host()
	if target_ws_port > 0:
		ws_port = target_ws_port
	if target_beacon_port > 0:
		beacon_port = target_beacon_port
	var err: Error = _tcp_server.listen(ws_port, "*")
	if err != OK:
		push_warning("NetHost: failed to bind WS TCP port %d (%s)" % [ws_port, error_string(err)])
		return err
	var beacon_err: Error = _beacon.start(beacon_port)
	if beacon_err != OK:
		push_warning("NetHost: UDP beacon failed on %d (%s)" % [beacon_port, error_string(beacon_err)])
	_hosting = true
	return OK


func stop_host() -> void:
	for pid: int in _peers.keys():
		var conn: Dictionary = _peers[pid]
		var ws: WebSocketPeer = conn.get("ws")
		if ws != null:
			ws.close(1001, "HOST_SHUTDOWN")
	_peers.clear()
	_pending_hud_players.clear()
	_last_hud_sent_ms.clear()
	if _tcp_server.is_listening():
		_tcp_server.stop()
	_beacon.stop()
	_hosting = false


func is_hosting() -> bool:
	return _hosting


func step_network(now_ms: int, delta: float = 0.0) -> void:
	_accept_new_tcp(now_ms)
	_poll_peers(now_ms)
	_check_timeouts(now_ms)
	_check_grace_expiries(now_ms)
	_flush_pending_hud(now_ms)
	if _beacon.is_running():
		_beacon.poll(delta, _build_beacon_info())


func register_virtual_peer(now_ms: int = -1) -> int:
	var ts: int = now_ms if now_ms >= 0 else WsProtocol.now_ms()
	var peer_id: int = _next_peer_id
	_next_peer_id += 1
	_peers[peer_id] = {
		"peer_id": peer_id,
		"virtual": true,
		"ws": null,
		"tcp": null,
		"connected_ms": ts,
		"last_rx_ms": ts,
		"hello_received": false,
		"player_id": "",
		"closed": false,
		"close_code": 0,
		"close_reason": "",
		"tx_queue": [],
	}
	return peer_id


func pop_virtual_outbound(peer_id: int) -> Array[Dictionary]:
	if not _peers.has(peer_id):
		return []
	var conn: Dictionary = _peers[peer_id]
	var out: Array[Dictionary] = []
	for item: Variant in conn.get("tx_queue", []):
		if typeof(item) == TYPE_DICTIONARY:
			out.append(item as Dictionary)
	conn["tx_queue"] = []
	return out


func get_peer_close_info(peer_id: int) -> Dictionary:
	if not _peers.has(peer_id):
		return {"closed": true, "code": 0, "reason": ""}
	var conn: Dictionary = _peers[peer_id]
	return {
		"closed": bool(conn.get("closed", false)),
		"code": int(conn.get("close_code", 0)),
		"reason": str(conn.get("close_reason", "")),
	}


func handle_raw_text(peer_id: int, raw_text: String, now_ms: int = -1) -> Dictionary:
	var ts: int = now_ms if now_ms >= 0 else WsProtocol.now_ms()
	var parsed: Dictionary = WsProtocol.parse_and_validate(raw_text)
	if not bool(parsed.get("ok", false)):
		var code: int = int(parsed.get("close_code", 0))
		if code == WsProtocol.CLOSE_VERSION_MISMATCH:
			_close_peer(peer_id, code, "VERSION_MISMATCH", ts)
		return parsed
	return process_incoming_envelope(peer_id, parsed["envelope"] as Dictionary, ts)


func process_incoming_envelope(
	peer_id: int,
	envelope: Dictionary,
	now_ms: int = -1
) -> Dictionary:
	if not _peers.has(peer_id):
		return {"ok": false, "error": "UNKNOWN_PEER"}
	var ts: int = now_ms if now_ms >= 0 else WsProtocol.now_ms()
	var val_res: Dictionary = WsProtocol.validate_envelope(envelope)
	if not bool(val_res.get("ok", false)):
		var code: int = int(val_res.get("close_code", 0))
		if code == WsProtocol.CLOSE_VERSION_MISMATCH:
			_close_peer(peer_id, code, "VERSION_MISMATCH", ts)
		return val_res

	var env: Dictionary = val_res["envelope"]
	var conn: Dictionary = _peers[peer_id]
	if bool(conn.get("closed", false)):
		return {"ok": false, "error": "PEER_CLOSED"}
	conn["last_rx_ms"] = ts

	var ev_type: String = str(env["type"])
	var res: Dictionary = {"ok": false, "error": "UNKNOWN"}
	if ev_type == "HELLO":
		res = _handle_hello(peer_id, env["payload"] as Dictionary, ts)
	elif not bool(conn.get("hello_received", false)):
		res = {"ok": false, "error": "HELLO_REQUIRED"}
	else:
		var slot: PlayerSlot = GameManager.get_slot(str(conn["player_id"]))
		if slot == null or slot.peer_id != peer_id:
			res = {"ok": false, "error": "STALE_PEER"}
		else:
			slot.last_seen_ms = ts
			res = _dispatch_player_event(peer_id, slot, ev_type, int(env["seq"]), env["payload"], ts)
	return res


func send_hud_sync(player_id: String, now_ms: int = -1) -> void:
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return
	var ts: int = now_ms if now_ms >= 0 else WsProtocol.now_ms()
	var payload: Dictionary = slot.to_hud_payload(GameManager.overdrive_pct, GameManager.team_shield)
	var env: Dictionary = WsProtocol.build_hud_sync(_alloc_seq(), player_id, payload, ts)
	_send_to_peer(slot.peer_id, env)
	_last_hud_sent_ms[player_id] = ts
	_pending_hud_players.erase(player_id)


func send_haptic(player_id: String, pattern: String) -> void:
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return
	if not bool(slot.settings.get("haptics_enabled", true)):
		return
	_send_to_peer(slot.peer_id, WsProtocol.build_haptic(_alloc_seq(), player_id, pattern))


func broadcast_state_sync() -> void:
	var env: Dictionary = WsProtocol.build_state_sync(
		_alloc_seq(),
		GameManager.get_state_name(),
		GameManager.selected_mode,
		GameManager.current_stage,
		GameManager.active_calib_player
	)
	for slot: PlayerSlot in GameManager.get_connected_slots():
		_send_to_peer(slot.peer_id, env)


func send_calib_prompt(player_id: String, step: int) -> void:
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return
	_send_to_peer(slot.peer_id, WsProtocol.build_calib_prompt(_alloc_seq(), player_id, step))


func send_calib_result(player_id: String, ok: bool, reason: String) -> void:
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		return
	_send_to_peer(slot.peer_id, WsProtocol.build_calib_result(_alloc_seq(), player_id, ok, reason))


func reset_for_tests() -> void:
	_peers.clear()
	_pending_hud_players.clear()
	_last_hud_sent_ms.clear()
	_next_peer_id = 1
	_next_seq = 1


func _dispatch_player_event(
	peer_id: int,
	slot: PlayerSlot,
	ev_type: String,
	seq: int,
	payload: Dictionary,
	now_ms: int
) -> Dictionary:
	var pid: String = slot.player_id
	var out: Dictionary = {"ok": true}
	match ev_type:
		"AIM":
			out = _handle_aim_event(slot, seq, payload)
		"FIRE_START":
			var fired: bool = GameManager.handle_fire_start(pid, int(payload.get("shot_seq", 0)))
			if fired:
				var w: Dictionary = GameManager.get_weapon_stats(slot.weapon_id)
				send_haptic(pid, str(w.get("haptic", "fire_pistol")))
			elif slot.ammo <= 0:
				send_haptic(pid, "empty")
			out = {"ok": true, "fired": fired}
		"FIRE_STOP":
			GameManager.handle_fire_stop(pid, int(payload.get("shot_seq", 0)))
		"RELOAD", "RECENTER", "SETTINGS_UPDATE":
			GameManager.handle_controller_action(pid, ev_type, payload)
		"WEAPON_SELECT":
			var ok_w: bool = GameManager.handle_controller_action(pid, ev_type, payload)
			if ok_w:
				send_hud_sync(pid, now_ms)
			out = {"ok": ok_w}
		"OVERDRIVE_TRIGGER":
			var ok_od: bool = GameManager.handle_controller_action(pid, ev_type, payload)
			if ok_od:
				for conn_slot: PlayerSlot in GameManager.get_connected_slots():
					send_haptic(conn_slot.player_id, "overdrive")
			out = {"ok": ok_od}
		"CALIB_START":
			out = _handle_calib_start(pid)
		"CALIB_CAPTURE":
			out = _handle_calib_capture(pid, payload)
		"CALIB_CANCEL":
			GameManager.cancel_calibration(pid, str(payload.get("reason", "user_abort")))
			broadcast_state_sync()
		"PING":
			var pong: Dictionary = WsProtocol.build_pong(
				_alloc_seq(),
				pid,
				int(payload.get("client_ts", 0)),
				now_ms
			)
			_send_to_peer(peer_id, pong)
		_:
			out = {"ok": false, "error": "UNKNOWN_EVENT"}
	return out


func _handle_aim_event(slot: PlayerSlot, seq: int, payload: Dictionary) -> Dictionary:
	if seq <= slot.last_aim_seq:
		return {"ok": false, "error": "OUT_OF_ORDER_AIM"}
	var aim_res: Dictionary = WsProtocol.validate_aim_payload(payload)
	if not bool(aim_res.get("ok", false)):
		return aim_res
	slot.last_aim_seq = seq
	GameManager.handle_aim(
		slot.player_id,
		Vector2(float(aim_res["nx"]), float(aim_res["ny"])),
		bool(aim_res["raw_q_valid"])
	)
	return {"ok": true}


func _handle_calib_start(pid: String) -> Dictionary:
	var res: Dictionary = GameManager.request_calibration_start(pid)
	if bool(res.get("ok", false)):
		broadcast_state_sync()
		send_calib_prompt(pid, 0)
	else:
		send_calib_result(pid, false, str(res.get("reason", "INVALID_STATE")))
	return res


func _handle_calib_capture(pid: String, payload: Dictionary) -> Dictionary:
	var cap: Dictionary = GameManager.handle_calibration_capture(pid, payload)
	if bool(cap.get("finished", false)):
		send_calib_result(pid, bool(cap.get("ok", false)), str(cap.get("reason", "OK")))
		broadcast_state_sync()
	elif bool(cap.get("ok", false)):
		send_calib_prompt(pid, int(cap.get("next_step", 0)))
	else:
		send_calib_result(pid, false, str(cap.get("reason", "STEP_MISMATCH")))
	return cap


func _handle_hello(peer_id: int, payload: Dictionary, now_ms: int) -> Dictionary:
	var p_name: String = str(payload.get("name", "Player")).substr(0, 24)
	var dev_id: String = str(payload.get("device_id", ""))
	var token_in: Variant = payload.get("reconnect_token", null)
	var req_token: String = "" if token_in == null else str(token_in)

	var target_slot: PlayerSlot = null
	var is_reclaim: bool = false

	if not req_token.is_empty() and not dev_id.is_empty():
		for s: PlayerSlot in GameManager.slots:
			var same_dev: bool = s.device_id == dev_id and s.reconnect_token == req_token
			if s.slot_state != PlayerSlot.SlotState.FREE and same_dev:
				target_slot = s
				is_reclaim = true
				break

	if target_slot == null and not dev_id.is_empty():
		for s: PlayerSlot in GameManager.slots:
			if s.slot_state != PlayerSlot.SlotState.FREE and s.device_id == dev_id:
				target_slot = s
				break

	if target_slot == null:
		for s: PlayerSlot in GameManager.slots:
			if s.slot_state == PlayerSlot.SlotState.FREE:
				target_slot = s
				break

	if target_slot == null:
		_close_peer(peer_id, WsProtocol.CLOSE_ROOM_FULL, "ROOM_FULL", now_ms)
		return {"ok": false, "error": "ROOM_FULL"}

	var is_conn: bool = target_slot.slot_state == PlayerSlot.SlotState.CONNECTED
	if is_conn and target_slot.peer_id != peer_id and target_slot.peer_id > 0:
		_close_peer(target_slot.peer_id, WsProtocol.CLOSE_SESSION_REPLACED, "SESSION_REPLACED", now_ms)

	if not is_reclaim:
		var prev_epoch: int = target_slot.session_epoch
		target_slot.reset_slot()
		target_slot.session_epoch = prev_epoch
		target_slot.reconnect_token = _generate_token()

	target_slot.slot_state = PlayerSlot.SlotState.CONNECTED
	target_slot.peer_id = peer_id
	target_slot.device_id = dev_id if not dev_id.is_empty() else "anon_%d" % peer_id
	target_slot.name = p_name if not p_name.is_empty() else target_slot.player_id
	target_slot.session_epoch += 1
	target_slot.last_seen_ms = now_ms
	target_slot.grace_deadline_ms = 0
	target_slot.last_aim_seq = 0
	target_slot.is_firing = false

	var conn: Dictionary = _peers[peer_id]
	conn["hello_received"] = true
	conn["player_id"] = target_slot.player_id
	conn["last_rx_ms"] = now_ms

	var welcome: Dictionary = WsProtocol.build_welcome(
		_alloc_seq(),
		target_slot.player_id,
		target_slot.color_hex,
		target_slot.reconnect_token,
		GameManager.room_code,
		GameManager.get_state_name(),
		now_ms
	)
	_send_to_peer(peer_id, welcome)

	var state_env: Dictionary = WsProtocol.build_state_sync(
		_alloc_seq(),
		GameManager.get_state_name(),
		GameManager.selected_mode,
		GameManager.current_stage,
		GameManager.active_calib_player,
		now_ms
	)
	_send_to_peer(peer_id, state_env)
	send_hud_sync(target_slot.player_id, now_ms)
	GameManager.player_connected.emit(target_slot.player_id, is_reclaim)
	GameManager.hud_dirty.emit(target_slot.player_id)
	return {"ok": true, "player_id": target_slot.player_id, "reclaim": is_reclaim}


func _accept_new_tcp(now_ms: int) -> void:
	while _tcp_server.is_listening() and _tcp_server.is_connection_available():
		var tcp: StreamPeerTCP = _tcp_server.take_connection()
		if tcp == null:
			continue
		tcp.set_no_delay(true)
		var ws := WebSocketPeer.new()
		if ws.accept_stream(tcp) != OK:
			continue
		var peer_id: int = _next_peer_id
		_next_peer_id += 1
		_peers[peer_id] = {
			"peer_id": peer_id,
			"virtual": false,
			"ws": ws,
			"tcp": tcp,
			"connected_ms": now_ms,
			"last_rx_ms": now_ms,
			"hello_received": false,
			"player_id": "",
			"closed": false,
			"close_code": 0,
			"close_reason": "",
			"tx_queue": [],
		}


func _poll_peers(now_ms: int) -> void:
	var to_remove: Array[int] = []
	for peer_id: int in _peers.keys():
		var conn: Dictionary = _peers[peer_id]
		if bool(conn.get("virtual", false)):
			continue
		var ws: WebSocketPeer = conn.get("ws")
		if ws == null:
			to_remove.append(peer_id)
			continue
		ws.poll()
		var st: int = ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			while ws.get_available_packet_count() > 0:
				var pkt: PackedByteArray = ws.get_packet()
				if ws.was_string_packet():
					handle_raw_text(peer_id, pkt.get_string_from_utf8(), now_ms)
		elif st == WebSocketPeer.STATE_CLOSED:
			_on_peer_disconnected(peer_id, now_ms)
			to_remove.append(peer_id)
	for pid: int in to_remove:
		_peers.erase(pid)


func _check_timeouts(now_ms: int) -> void:
	var timed_out_hello: Array[int] = []
	var timed_out_hb: Array[int] = []
	for peer_id: int in _peers.keys():
		var conn: Dictionary = _peers[peer_id]
		if bool(conn.get("closed", false)):
			continue
		if not bool(conn.get("hello_received", false)):
			if now_ms - int(conn["connected_ms"]) > HELLO_TIMEOUT_MS:
				timed_out_hello.append(peer_id)
		elif now_ms - int(conn["last_rx_ms"]) > HEARTBEAT_TIMEOUT_MS:
			timed_out_hb.append(peer_id)

	for pid: int in timed_out_hello:
		_close_peer(pid, 4000, "HELLO_TIMEOUT", now_ms)
	for pid: int in timed_out_hb:
		_close_peer(pid, WsProtocol.CLOSE_HEARTBEAT_TIMEOUT, "HEARTBEAT_TIMEOUT", now_ms)


func _check_grace_expiries(now_ms: int) -> void:
	for slot: PlayerSlot in GameManager.slots:
		if slot.slot_state == PlayerSlot.SlotState.DISCONNECTED_GRACE:
			if now_ms >= slot.grace_deadline_ms:
				if str(GameManager.active_calib_player) == slot.player_id:
					GameManager.cancel_calibration(slot.player_id, "ABORTED_BY_HOST")
					broadcast_state_sync()
				var pid: String = slot.player_id
				slot.reset_slot()
				GameManager.player_disconnected.emit(pid, false)


func _flush_pending_hud(now_ms: int) -> void:
	if _pending_hud_players.is_empty():
		return
	var ready_pids: Array[String] = []
	for pid: String in _pending_hud_players.keys():
		var last_ms: int = int(_last_hud_sent_ms.get(pid, 0))
		if now_ms - last_ms >= HUD_MIN_INTERVAL_MS:
			ready_pids.append(pid)
	for pid: String in ready_pids:
		send_hud_sync(pid, now_ms)


func _close_peer(peer_id: int, code: int, reason: String, now_ms: int) -> void:
	if not _peers.has(peer_id):
		return
	var conn: Dictionary = _peers[peer_id]
	if bool(conn.get("closed", false)):
		return
	conn["closed"] = true
	conn["close_code"] = code
	conn["close_reason"] = reason
	var ws: WebSocketPeer = conn.get("ws")
	if ws != null:
		ws.close(code, reason)
	_on_peer_disconnected(peer_id, now_ms)


func _on_peer_disconnected(peer_id: int, now_ms: int) -> void:
	if not _peers.has(peer_id):
		return
	var conn: Dictionary = _peers[peer_id]
	var pid: String = str(conn.get("player_id", ""))
	if pid.is_empty():
		return
	var slot: PlayerSlot = GameManager.get_slot(pid)
	if slot == null or slot.peer_id != peer_id:
		return
	GameManager.handle_fire_stop(pid, 0)
	slot.is_firing = false
	if str(GameManager.active_calib_player) == pid:
		GameManager.cancel_calibration(pid, "ABORTED_BY_HOST")
		broadcast_state_sync()
	if int(conn.get("close_code", 0)) == WsProtocol.CLOSE_SESSION_REPLACED:
		return
	var in_match: bool = (
		GameManager.state == GameManager.GameState.PLAYING
		or GameManager.state == GameManager.GameState.COUNTDOWN
		or GameManager.state == GameManager.GameState.BLITZ_INTERMISSION
	)
	var grace_ms: int = GRACE_PLAYING_MS if in_match else GRACE_LOBBY_MS
	slot.slot_state = PlayerSlot.SlotState.DISCONNECTED_GRACE
	slot.grace_deadline_ms = now_ms + grace_ms
	slot.peer_id = -1
	GameManager.player_disconnected.emit(pid, true)


func _send_to_peer(peer_id: int, envelope: Dictionary) -> void:
	if not _peers.has(peer_id):
		return
	var conn: Dictionary = _peers[peer_id]
	if bool(conn.get("closed", false)):
		return
	if bool(conn.get("virtual", false)):
		var q: Array = conn["tx_queue"]
		q.append(envelope)
		return
	var ws: WebSocketPeer = conn.get("ws")
	if ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(WsProtocol.encode(envelope))


func _build_beacon_info() -> Dictionary:
	return {
		"room_code": GameManager.room_code,
		"host_name": "PULSE-TV",
		"ws_port": ws_port,
		"players_count": GameManager.get_connected_count(),
		"room_state": GameManager.get_state_name(),
	}


func _alloc_seq() -> int:
	var s: int = _next_seq
	_next_seq += 1
	return s


func _generate_token() -> String:
	var chars: String = "abcdefghijklmnopqrstuvwxyz0123456789"
	var out: String = ""
	for _i: int in range(16):
		out += chars[_rng.randi_range(0, chars.length() - 1)]
	return out


func _parse_cli_ports() -> void:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg.begins_with("--ws-port="):
			var val: String = arg.substr("--ws-port=".length())
			if val.is_valid_int():
				ws_port = int(val)
		elif arg.begins_with("--beacon-port="):
			var val: String = arg.substr("--beacon-port=".length())
			if val.is_valid_int():
				beacon_port = int(val)


func _on_hud_dirty(player_id: String) -> void:
	_pending_hud_players[player_id] = true


func _on_state_changed(_old_state: int, _new_state: int) -> void:
	broadcast_state_sync()
