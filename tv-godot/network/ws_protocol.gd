class_name WsProtocol
extends RefCounted
## Strict PROTOCOL-v3 envelope parser, validator, NaN/Inf guard, and TV->HP builders.

const PROTOCOL_VERSION: int = 3
const CLOSE_ROOM_FULL: int = 4001
const CLOSE_SESSION_REPLACED: int = 4002
const CLOSE_VERSION_MISMATCH: int = 4003
const CLOSE_HEARTBEAT_TIMEOUT: int = 4004

const PLAYER_IDS: Array[String] = ["P1", "P2", "P3", "P4"]
const VALID_WEAPONS: Array[String] = ["pistol", "shotgun", "smg", "rail"]
const INCOMING_EVENTS: Array[String] = [
	"HELLO",
	"AIM",
	"FIRE_START",
	"FIRE_STOP",
	"RELOAD",
	"WEAPON_SELECT",
	"OVERDRIVE_TRIGGER",
	"CALIB_START",
	"CALIB_CAPTURE",
	"CALIB_CANCEL",
	"RECENTER",
	"SETTINGS_UPDATE",
	"PING",
]

const CALIB_POINTS: Array[Dictionary] = [
	{"step": 0, "nx": 0.50, "ny": 0.50, "label": "CENTER"},
	{"step": 1, "nx": 0.05, "ny": 0.05, "label": "TOP_LEFT"},
	{"step": 2, "nx": 0.95, "ny": 0.05, "label": "TOP_RIGHT"},
	{"step": 3, "nx": 0.05, "ny": 0.95, "label": "BOTTOM_LEFT"},
	{"step": 4, "nx": 0.95, "ny": 0.95, "label": "BOTTOM_RIGHT"},
]


static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


static func has_non_finite(value: Variant) -> bool:
	var t: int = typeof(value)
	if t == TYPE_FLOAT:
		var f: float = value
		return is_nan(f) or is_inf(f)
	if t == TYPE_VECTOR2:
		return not (value as Vector2).is_finite()
	if t == TYPE_VECTOR3:
		return not (value as Vector3).is_finite()
	if t == TYPE_ARRAY:
		for item: Variant in value:
			if has_non_finite(item):
				return true
	if t == TYPE_DICTIONARY:
		var d: Dictionary = value
		for k: Variant in d.keys():
			if has_non_finite(k) or has_non_finite(d[k]):
				return true
	return false


static func parse_and_validate(raw_text: String) -> Dictionary:
	var json := JSON.new()
	var err: Error = json.parse(raw_text)
	if err != OK:
		return {
			"ok": false,
			"error": "INVALID_JSON",
			"close_code": 0,
			"envelope": {},
		}
	if typeof(json.data) != TYPE_DICTIONARY:
		return {
			"ok": false,
			"error": "ENVELOPE_NOT_OBJECT",
			"close_code": 0,
			"envelope": {},
		}
	return validate_envelope(json.data as Dictionary)


static func validate_envelope(data: Dictionary) -> Dictionary:
	var err_res: Dictionary = _check_envelope_fields(data)
	if not err_res.is_empty():
		return err_res
	return {
		"ok": true,
		"error": "",
		"close_code": 0,
		"envelope": {
			"v": PROTOCOL_VERSION,
			"type": str(data["type"]),
			"ts": int(data["ts"]),
			"seq": int(data["seq"]),
			"player_id": data["player_id"],
			"payload": data["payload"],
		},
	}


static func _check_envelope_fields(data: Dictionary) -> Dictionary:
	var err_res: Dictionary = {}
	for req: String in ["v", "type", "ts", "seq", "player_id", "payload"]:
		if not data.has(req):
			return _err("MISSING_FIELD_" + req.to_upper(), 0)
	if has_non_finite(data):
		err_res = _err("NON_FINITE_INPUT", 0)
	elif not _is_int_like(data["v"]) or int(data["v"]) != PROTOCOL_VERSION:
		err_res = _err("VERSION_MISMATCH", CLOSE_VERSION_MISMATCH)
	elif typeof(data["type"]) != TYPE_STRING or str(data["type"]).is_empty():
		err_res = _err("INVALID_TYPE", 0)
	elif not _is_int_like(data["ts"]) or int(data["ts"]) < 0:
		err_res = _err("INVALID_TS", 0)
	elif not _is_int_like(data["seq"]) or int(data["seq"]) < 1:
		err_res = _err("INVALID_SEQ", 0)
	elif data["player_id"] != null and (
		typeof(data["player_id"]) != TYPE_STRING or not PLAYER_IDS.has(str(data["player_id"]))
	):
		err_res = _err("INVALID_PLAYER_ID", 0)
	elif typeof(data["payload"]) != TYPE_DICTIONARY:
		err_res = _err("INVALID_PAYLOAD", 0)
	return err_res


static func validate_aim_payload(payload: Dictionary) -> Dictionary:
	if not payload.has("nx") or not payload.has("ny"):
		return {"ok": false, "error": "MISSING_AIM_COORDS"}
	var nx_v: Variant = payload["nx"]
	var ny_v: Variant = payload["ny"]
	if not _is_number(nx_v) or not _is_number(ny_v):
		return {"ok": false, "error": "INVALID_AIM_TYPE"}
	var nx: float = float(nx_v)
	var ny: float = float(ny_v)
	if is_nan(nx) or is_inf(nx) or is_nan(ny) or is_inf(ny):
		return {"ok": false, "error": "NON_FINITE_INPUT"}
	var raw_q_valid: bool = bool(payload.get("raw_q_valid", true))
	return {
		"ok": true,
		"nx": clampf(nx, 0.0, 1.0),
		"ny": clampf(ny, 0.0, 1.0),
		"raw_q_valid": raw_q_valid,
	}


static func build_envelope(
	ev_type: String,
	seq: int,
	player_id: Variant,
	payload: Dictionary,
	ts: int = -1
) -> Dictionary:
	var resolved_ts: int = ts if ts >= 0 else now_ms()
	return {
		"v": PROTOCOL_VERSION,
		"type": ev_type,
		"ts": resolved_ts,
		"seq": maxi(1, seq),
		"player_id": player_id,
		"payload": payload,
	}


static func build_welcome(
	seq: int,
	player_id: String,
	color_hex: String,
	reconnect_token: String,
	room_code: String,
	room_state: String,
	ts: int = -1
) -> Dictionary:
	return build_envelope("WELCOME", seq, player_id, {
		"player_id": player_id,
		"color_hex": color_hex,
		"reconnect_token": reconnect_token,
		"room_code": room_code,
		"room_state": room_state,
		"calib_points": CALIB_POINTS.duplicate(true),
	}, ts)


static func build_state_sync(
	seq: int,
	state: String,
	mode: String,
	stage: int,
	active_calib_player: Variant = null,
	ts: int = -1
) -> Dictionary:
	return build_envelope("STATE_SYNC", seq, null, {
		"state": state,
		"mode": mode,
		"stage": stage,
		"active_calib_player": active_calib_player,
	}, ts)


static func build_hud_sync(
	seq: int,
	player_id: String,
	hud_payload: Dictionary,
	ts: int = -1
) -> Dictionary:
	return build_envelope("HUD_SYNC", seq, player_id, hud_payload, ts)


static func build_calib_prompt(
	seq: int,
	player_id: String,
	step: int,
	ts: int = -1
) -> Dictionary:
	var idx: int = clampi(step, 0, CALIB_POINTS.size() - 1)
	var pt: Dictionary = CALIB_POINTS[idx]
	return build_envelope("CALIB_PROMPT", seq, player_id, {
		"step": int(pt["step"]),
		"target_nx": float(pt["nx"]),
		"target_ny": float(pt["ny"]),
		"label": str(pt["label"]),
	}, ts)


static func build_calib_result(
	seq: int,
	player_id: String,
	ok: bool,
	reason: String,
	ts: int = -1
) -> Dictionary:
	return build_envelope("CALIB_RESULT", seq, player_id, {
		"ok": ok,
		"reason": reason,
	}, ts)


static func build_haptic(
	seq: int,
	player_id: String,
	pattern: String,
	ts: int = -1
) -> Dictionary:
	return build_envelope("HAPTIC", seq, player_id, {
		"pattern": pattern,
	}, ts)


static func build_pong(
	seq: int,
	player_id: Variant,
	client_ts: int,
	ts: int = -1
) -> Dictionary:
	var resolved_ts: int = ts if ts >= 0 else now_ms()
	return build_envelope("PONG", seq, player_id, {
		"client_ts": client_ts,
		"server_ts": resolved_ts,
	}, resolved_ts)


static func encode(envelope: Dictionary) -> String:
	return JSON.stringify(envelope)


static func _err(reason: String, code: int) -> Dictionary:
	return {
		"ok": false,
		"error": reason,
		"close_code": code,
		"envelope": {},
	}


static func _is_number(val: Variant) -> bool:
	var t: int = typeof(val)
	return t == TYPE_INT or t == TYPE_FLOAT


static func _is_int_like(val: Variant) -> bool:
	var t: int = typeof(val)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var f: float = val
		return not is_nan(f) and not is_inf(f) and is_equal_approx(f, floor(f))
	return false
