class_name Lobby3D
extends Node3D
## Shoot-to-Select & TV D-pad 3D Fantasy Lobby with Connection Info & Procedural QR.

signal operation_selected(player_id: String)
signal party_blitz_selected(player_id: String)
signal armory_cycled(player_id: String, weapon_id: String)
signal calibration_requested(player_id: String)
signal difficulty_changed(difficulty: String)

const WEAPON_ORDER: Array[String] = ["pistol", "shotgun", "smg", "rail"]
const WEAPON_LABELS: Dictionary = {
	"pistol": "FLINTLOCK",
	"shotgun": "BLUNDERBUSS",
	"smg": "CROSSBOW",
	"rail": "BALLISTA",
}
const PLAYER_COLORS: Dictionary = {
	"P1": Color(0.220, 0.741, 0.973, 1.0),
	"P2": Color(0.910, 0.475, 0.976, 1.0),
	"P3": Color(0.290, 0.871, 0.502, 1.0),
	"P4": Color(0.961, 0.620, 0.043, 1.0),
}

var _cards: Array[LobbyCard] = []
var _focused_idx: int = 0
var _difficulty: String = "NORMAL"
var _last_qr_uri: String = ""
var _pilot_weapons: Dictionary = {
	"P1": "pistol",
	"P2": "pistol",
	"P3": "pistol",
	"P4": "pistol",
}

@onready var arena: CyberHangarStage1 = $CyberHangarStage1
@onready var cards_root: Node3D = $PanelsArc
@onready var lobby_ui: CanvasLayer = $LobbyCanvas
@onready var qr_rect: TextureRect = (
	$LobbyCanvas/Root/BottomBar/ConnPanel/HBox/QrBox/QrTexture
)
@onready var room_code_label: Label = (
	$LobbyCanvas/Root/BottomBar/ConnPanel/HBox/InfoCol/RoomCodeValue
)
@onready var ip_label: Label = $LobbyCanvas/Root/BottomBar/ConnPanel/HBox/InfoCol/IpValue
@onready var uri_label: Label = $LobbyCanvas/Root/BottomBar/ConnPanel/HBox/InfoCol/UriValue
@onready var hint_label: Label = $LobbyCanvas/Root/BottomBar/HintPanel/HintText
@onready var pilot_badges: Array[PanelContainer] = [
	$LobbyCanvas/Root/BottomBar/PilotsPanel/VBox/Badges/P1Badge,
	$LobbyCanvas/Root/BottomBar/PilotsPanel/VBox/Badges/P2Badge,
	$LobbyCanvas/Root/BottomBar/PilotsPanel/VBox/Badges/P3Badge,
	$LobbyCanvas/Root/BottomBar/PilotsPanel/VBox/Badges/P4Badge,
]


func _ready() -> void:
	_setup_cards()
	_set_focus_index(0)
	_sync_from_autoloads()


func _process(_delta: float) -> void:
	_sync_from_autoloads()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not lobby_ui.visible:
		return
	if event.is_action_pressed("ui_left"):
		_move_focus(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right"):
		_move_focus(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		_move_focus(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		_move_focus(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		if _focused_idx >= 0 and _focused_idx < _cards.size():
			_play_sfx("ui_select")
			_cards[_focused_idx].trigger_hit("P1")
		get_viewport().set_input_as_handled()


func set_lobby_visible(show_lobby: bool) -> void:
	visible = show_lobby
	if lobby_ui != null:
		lobby_ui.visible = show_lobby


func get_camera_rig() -> CameraRig:
	if arena != null:
		return arena.get_camera_rig()
	return null


func shoot_at_norm(player_id: String, norm_pos: Vector2) -> String:
	var rig: CameraRig = get_camera_rig()
	if rig == null:
		return ""
	var ray: Dictionary = rig.project_aim_ray(norm_pos)
	var origin: Vector3 = ray.get("origin", Vector3.ZERO)
	var dir: Vector3 = ray.get("direction", Vector3.FORWARD)
	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		origin, origin + dir * 40.0, 4
	)
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var hit: Dictionary = space_state.intersect_ray(query)
	if hit.is_empty():
		return ""
	var collider: Object = hit.get("collider", null)
	if collider is LobbyCard:
		var card: LobbyCard = collider as LobbyCard
		var idx: int = _cards.find(card)
		if idx >= 0:
			_set_focus_index(idx)
		_play_sfx("ui_select")
		card.trigger_hit(player_id)
		return card.card_id
	return ""


func set_connection_info(ip_addr: String, ws_port: int, room_code: String) -> void:
	if room_code_label != null:
		room_code_label.text = "ROOM: %s" % room_code
	if ip_label != null:
		ip_label.text = "HOST: %s:%d" % [ip_addr, ws_port]
	var qr_uri: String = "pulsestrike://%s:%d?room=%s" % [ip_addr, ws_port, room_code]
	if uri_label != null:
		uri_label.text = qr_uri
	if qr_rect != null and qr_uri != _last_qr_uri:
		_last_qr_uri = qr_uri
		qr_rect.texture = _build_qr_texture(qr_uri)


func set_pilot_badges(players: Dictionary) -> void:
	var pids: Array[String] = ["P1", "P2", "P3", "P4"]
	for i: int in range(4):
		var pid: String = pids[i]
		var badge: PanelContainer = pilot_badges[i]
		if badge == null:
			continue
		var lbl: Label = badge.get_node_or_null("Label") as Label
		var slot: Variant = players.get(pid, null)
		var connected: bool = false
		var weapon_id: String = str(_pilot_weapons.get(pid, "pistol"))
		var pilot_name: String = "OPEN"
		if slot != null:
			var conn_v: Variant = slot.get("connected")
			connected = conn_v is bool and conn_v
			var name_v: Variant = slot.get("name")
			if connected and name_v is String and not str(name_v).is_empty():
				pilot_name = str(name_v)
			elif connected:
				pilot_name = "READY"
			var weap_v: Variant = slot.get("weapon")
			if weap_v is String and WEAPON_LABELS.has(weap_v):
				weapon_id = str(weap_v)
				_pilot_weapons[pid] = weapon_id
		var col: Color = PLAYER_COLORS[pid]
		badge.modulate = Color.WHITE if connected else Color(0.68, 0.62, 0.65, 0.62)
		if lbl != null:
			if connected:
				var w_lbl: String = str(WEAPON_LABELS.get(weapon_id, weapon_id.to_upper()))
				lbl.text = "%s · %s [%s]" % [pid, pilot_name.to_upper(), w_lbl]
				lbl.add_theme_color_override("font_color", col)
			else:
				lbl.text = "%s · WAITING" % pid
				lbl.add_theme_color_override("font_color", Color(0.75, 0.68, 0.62, 0.85))


func _setup_cards() -> void:
	_cards.clear()
	var specs: Array[Dictionary] = [
		{
			"node": "CardOperation",
			"id": "operation",
			"title": "SIEGE DEFENSE",
			"sub": "1-4P Bastion Co-op\nDefend the Sunset Gate",
			"status": "SHOOT TO DEFEND",
			"color": Color(0.220, 0.741, 0.973, 1.0),
		},
		{
			"node": "CardPartyBlitz",
			"id": "party_blitz",
			"title": "GOBLIN CARNIVAL",
			"sub": "3x25s Arcade Trials\nSolo & 2-4P Versus",
			"status": "SHOOT TO ENTER",
			"color": Color(0.863, 0.149, 0.149, 1.0),
		},
		{
			"node": "CardArmory",
			"id": "armory",
			"title": "ARMORY",
			"sub": "Cycle Fantasy Arms\nFlint/Blunder/Xbow/Ballista",
			"status": WEAPON_LABELS["pistol"],
			"color": Color(0.290, 0.871, 0.502, 1.0),
		},
		{
			"node": "CardCalibrate",
			"id": "calibrate",
			"title": "CALIBRATE 5-PT",
			"sub": "Affine Gyro Lock\nTrue Corner Precision",
			"status": "SHOOT TO ALIGN",
			"color": Color(0.961, 0.620, 0.043, 1.0),
		},
		{
			"node": "CardDifficulty",
			"id": "difficulty",
			"title": "DIFFICULTY",
			"sub": "Toggle Horde Scaling\nNormal / Hard",
			"status": _difficulty,
			"color": Color(0.973, 0.443, 0.443, 1.0),
		},
	]
	for spec: Dictionary in specs:
		var card: LobbyCard = cards_root.get_node_or_null(str(spec["node"])) as LobbyCard
		if card == null:
			continue
		card.configure(
			str(spec["id"]),
			str(spec["title"]),
			str(spec["sub"]),
			str(spec["status"]),
			spec["color"] as Color
		)
		if not card.card_shot.is_connected(_on_card_shot):
			card.card_shot.connect(_on_card_shot)
		_cards.append(card)


func _move_focus(delta_idx: int) -> void:
	if _cards.is_empty():
		return
	var next_idx: int = posmod(_focused_idx + delta_idx, _cards.size())
	_set_focus_index(next_idx)
	_play_sfx("ui_hover")


func _set_focus_index(idx: int) -> void:
	_focused_idx = clampi(idx, 0, maxi(0, _cards.size() - 1))
	for i: int in range(_cards.size()):
		_cards[i].set_dpad_focused(i == _focused_idx)


func _on_card_shot(card_id: String, player_id: String) -> void:
	var gm: Node = get_node_or_null("/root/GameManager")
	match card_id:
		"operation":
			operation_selected.emit(player_id)
			if gm != null:
				if gm.has_method("start_operation"):
					gm.call("start_operation", 1)
				elif gm.has_method("request_start_mode"):
					gm.call("request_start_mode", "operation")
		"party_blitz":
			party_blitz_selected.emit(player_id)
			if gm != null:
				if gm.has_method("start_party_blitz"):
					gm.call("start_party_blitz")
				elif gm.has_method("request_start_mode"):
					gm.call("request_start_mode", "party_blitz")
		"armory":
			var pid: String = player_id if PLAYER_COLORS.has(player_id) else "P1"
			var cur: String = str(_pilot_weapons.get(pid, "pistol"))
			var idx: int = WEAPON_ORDER.find(cur)
			var next_w: String = WEAPON_ORDER[(idx + 1) % WEAPON_ORDER.size()]
			_pilot_weapons[pid] = next_w
			_update_card_status("armory", "%s: %s" % [pid, WEAPON_LABELS[next_w]])
			armory_cycled.emit(pid, next_w)
			if gm != null:
				if gm.has_method("select_weapon"):
					gm.call("select_weapon", pid, next_w)
				elif gm.has_method("set_player_weapon"):
					gm.call("set_player_weapon", pid, next_w)
		"calibrate":
			calibration_requested.emit(player_id)
			if gm != null:
				if gm.has_method("start_calibration"):
					gm.call("start_calibration", player_id)
				elif gm.has_method("request_calibration"):
					gm.call("request_calibration", player_id)
		"difficulty":
			_difficulty = "HARD" if _difficulty == "NORMAL" else "NORMAL"
			_update_card_status("difficulty", _difficulty)
			difficulty_changed.emit(_difficulty)
			if gm != null and gm.has_method("set_difficulty"):
				gm.call("set_difficulty", _difficulty)


func _update_card_status(card_id: String, text: String) -> void:
	for card: LobbyCard in _cards:
		if card.card_id == card_id:
			card.set_status(text)
			return


func _sync_from_autoloads() -> void:
	var nh: Node = get_node_or_null("/root/NetHost")
	var gm: Node = get_node_or_null("/root/GameManager")

	var ip_str: String = "127.0.0.1"
	var port_num: int = 8095
	var room_str: String = "PS42"

	if nh != null:
		if nh.has_method("get_local_ip"):
			ip_str = str(nh.call("get_local_ip"))
		elif nh.get("local_ip") is String:
			ip_str = str(nh.get("local_ip"))
		if nh.get("ws_port") is int:
			port_num = int(nh.get("ws_port"))
		if nh.has_method("get_room_code"):
			room_str = str(nh.call("get_room_code"))
		elif nh.get("room_code") is String:
			room_str = str(nh.get("room_code"))

	if gm != null:
		if gm.get("room_code") is String and not str(gm.get("room_code")).is_empty():
			room_str = str(gm.get("room_code"))
		var diff_v: Variant = gm.get("difficulty")
		if diff_v is String and not str(diff_v).is_empty():
			if _difficulty != str(diff_v):
				_difficulty = str(diff_v)
				_update_card_status("difficulty", _difficulty)
		var players_v: Variant = gm.get("players")
		if players_v is Dictionary:
			set_pilot_badges(players_v as Dictionary)

	set_connection_info(ip_str, port_num, room_str)
	if hint_label != null:
		hint_label.text = "AIM PHONE & SHOOT BANNER\nTV D-PAD: LEFT/RIGHT + OK"


func _play_sfx(sfx_name: String) -> void:
	var ad: Node = get_node_or_null("/root/AudioDirector")
	if ad != null and ad.has_method("play_sfx"):
		ad.call("play_sfx", sfx_name)


# --- Pure GDScript QR Code Encoder (Model 2, Byte Mode, ECC Level L) ---

static func _build_qr_texture(text: String) -> ImageTexture:
	var data: PackedByteArray = text.to_utf8_buffer()
	var version: int = 3
	var data_cw: int = 55
	var ecc_cw: int = 15
	if data.size() <= 32:
		version = 2
		data_cw = 34
		ecc_cw = 10
	elif data.size() <= 53:
		version = 3
		data_cw = 55
		ecc_cw = 15
	else:
		version = 4
		data_cw = 80
		ecc_cw = 20

	var size: int = 17 + version * 4
	var grid: PackedInt32Array = PackedInt32Array()
	var reserved: PackedByteArray = PackedByteArray()
	grid.resize(size * size)
	reserved.resize(size * size)
	for i: int in range(size * size):
		grid[i] = 0
		reserved[i] = 0

	_qr_place_finder(grid, reserved, size, 0, 0)
	_qr_place_finder(grid, reserved, size, size - 7, 0)
	_qr_place_finder(grid, reserved, size, 0, size - 7)
	_qr_place_alignment(grid, reserved, size, size - 7)
	_qr_place_timing_and_dark(grid, reserved, size)
	_qr_reserve_format(reserved, size)

	var codewords: PackedByteArray = _qr_encode_bytes(data, data_cw)
	var ecc: PackedByteArray = _qr_rs_ecc(codewords, ecc_cw)
	var all_bits: Array[int] = []
	for b: int in codewords:
		for bit_i: int in range(7, -1, -1):
			all_bits.append((b >> bit_i) & 1)
	for b: int in ecc:
		for bit_i: int in range(7, -1, -1):
			all_bits.append((b >> bit_i) & 1)

	_qr_place_data(grid, reserved, size, all_bits)
	# Mask 0: (row + col) % 2 == 0
	for r: int in range(size):
		for c: int in range(size):
			var idx: int = r * size + c
			if reserved[idx] == 0 and ((r + c) % 2 == 0):
				grid[idx] = 1 - grid[idx]

	_qr_write_format_info(grid, size, 0)

	var quiet: int = 2
	var img_dim: int = size + quiet * 2
	var img: Image = Image.create(img_dim, img_dim, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	var dark_col := Color(0.118, 0.082, 0.165, 1.0)
	for r: int in range(size):
		for c: int in range(size):
			if grid[r * size + c] == 1:
				img.set_pixel(c + quiet, r + quiet, dark_col)
	return ImageTexture.create_from_image(img)


static func _qr_set_mod(
	grid: PackedInt32Array,
	reserved: PackedByteArray,
	size: int,
	r: int,
	c: int,
	val: int
) -> void:
	if r < 0 or r >= size or c < 0 or c >= size:
		return
	var idx: int = r * size + c
	grid[idx] = val
	reserved[idx] = 1


static func _qr_place_finder(
	grid: PackedInt32Array,
	reserved: PackedByteArray,
	size: int,
	top: int,
	left: int
) -> void:
	for dr: int in range(-1, 8):
		for dc: int in range(-1, 8):
			var r: int = top + dr
			var c: int = left + dc
			if r < 0 or r >= size or c < 0 or c >= size:
				continue
			var in_outer: bool = dr >= 0 and dr <= 6 and dc >= 0 and dc <= 6
			var val: int = 0
			if in_outer:
				if dr == 0 or dr == 6 or dc == 0 or dc == 6:
					val = 1
				elif dr >= 2 and dr <= 4 and dc >= 2 and dc <= 4:
					val = 1
			_qr_set_mod(grid, reserved, size, r, c, val)


static func _qr_place_alignment(
	grid: PackedInt32Array,
	reserved: PackedByteArray,
	size: int,
	center: int
) -> void:
	for dr: int in range(-2, 3):
		for dc: int in range(-2, 3):
			var val: int = 1 if (absi(dr) == 2 or absi(dc) == 2 or (dr == 0 and dc == 0)) else 0
			_qr_set_mod(grid, reserved, size, center + dr, center + dc, val)


static func _qr_place_timing_and_dark(
	grid: PackedInt32Array,
	reserved: PackedByteArray,
	size: int
) -> void:
	for i: int in range(8, size - 8):
		var val: int = 1 if (i % 2 == 0) else 0
		_qr_set_mod(grid, reserved, size, 6, i, val)
		_qr_set_mod(grid, reserved, size, i, 6, val)
	_qr_set_mod(grid, reserved, size, size - 8, 8, 1)


static func _qr_reserve_format(reserved: PackedByteArray, size: int) -> void:
	for i: int in range(9):
		if i != 6:
			reserved[8 * size + i] = 1
			reserved[i * size + 8] = 1
	for i: int in range(8):
		reserved[8 * size + (size - 1 - i)] = 1
	for i: int in range(7):
		reserved[(size - 1 - i) * size + 8] = 1


static func _qr_encode_bytes(data: PackedByteArray, data_cw: int) -> PackedByteArray:
	var bits: Array[int] = []
	bits.append_array([0, 1, 0, 0])
	var length: int = mini(data.size(), data_cw - 2)
	for i: int in range(7, -1, -1):
		bits.append((length >> i) & 1)
	for i: int in range(length):
		var b: int = data[i]
		for bit_i: int in range(7, -1, -1):
			bits.append((b >> bit_i) & 1)
	var max_bits: int = data_cw * 8
	for _t: int in range(4):
		if bits.size() < max_bits:
			bits.append(0)
	while bits.size() % 8 != 0 and bits.size() < max_bits:
		bits.append(0)

	var out: PackedByteArray = PackedByteArray()
	var idx: int = 0
	while idx < bits.size():
		var byte_val: int = 0
		for j: int in range(8):
			byte_val = (byte_val << 1) | bits[idx + j]
		out.append(byte_val)
		idx += 8
	var pad_toggle: int = 0
	while out.size() < data_cw:
		out.append(0xEC if pad_toggle == 0 else 0x11)
		pad_toggle = 1 - pad_toggle
	return out


static func _qr_gf_mul(a: int, b: int) -> int:
	var res: int = 0
	var x: int = a
	var y: int = b
	while y > 0:
		if (y & 1) != 0:
			res ^= x
		x <<= 1
		if (x & 0x100) != 0:
			x ^= 0x11D
		y >>= 1
	return res


static func _qr_rs_ecc(data: PackedByteArray, ecc_cw: int) -> PackedByteArray:
	var gen: Array[int] = [1]
	var alpha_pow: int = 1
	for _i: int in range(ecc_cw):
		var next_gen: Array[int] = []
		next_gen.resize(gen.size() + 1)
		for k: int in range(next_gen.size()):
			next_gen[k] = 0
		for j: int in range(gen.size()):
			next_gen[j] ^= gen[j]
			next_gen[j + 1] ^= _qr_gf_mul(gen[j], alpha_pow)
		gen = next_gen
		alpha_pow = _qr_gf_mul(alpha_pow, 2)

	var rem: Array[int] = []
	rem.resize(ecc_cw)
	for i: int in range(ecc_cw):
		rem[i] = 0
	for b: int in data:
		var factor: int = b ^ rem[0]
		for j: int in range(ecc_cw - 1):
			rem[j] = rem[j + 1]
		rem[ecc_cw - 1] = 0
		for j: int in range(ecc_cw):
			rem[j] ^= _qr_gf_mul(gen[j + 1], factor)

	var out: PackedByteArray = PackedByteArray()
	for v: int in rem:
		out.append(v)
	return out


static func _qr_place_data(
	grid: PackedInt32Array,
	reserved: PackedByteArray,
	size: int,
	bits: Array[int]
) -> void:
	var bit_idx: int = 0
	var col: int = size - 1
	var dir_up: bool = true
	while col > 0:
		if col == 6:
			col -= 1
		for step: int in range(size):
			var r: int = (size - 1 - step) if dir_up else step
			for offset: int in range(2):
				var c: int = col - offset
				var idx: int = r * size + c
				if reserved[idx] == 0:
					var bit: int = bits[bit_idx] if bit_idx < bits.size() else 0
					grid[idx] = bit
					bit_idx += 1
		col -= 2
		dir_up = not dir_up


static func _qr_write_format_info(grid: PackedInt32Array, size: int, mask: int) -> void:
	var fmt_data: int = (0b01 << 3) | (mask & 0b111)
	var rem: int = fmt_data << 10
	for i: int in range(14, 9, -1):
		if ((rem >> i) & 1) != 0:
			rem ^= (0b10100110111 << (i - 10))
	var fmt: int = ((fmt_data << 10) | rem) ^ 0x5412

	var coords1: Array[Vector2i] = [
		Vector2i(8, 0), Vector2i(8, 1), Vector2i(8, 2), Vector2i(8, 3),
		Vector2i(8, 4), Vector2i(8, 5), Vector2i(8, 7), Vector2i(8, 8),
		Vector2i(7, 8), Vector2i(5, 8), Vector2i(4, 8), Vector2i(3, 8),
		Vector2i(2, 8), Vector2i(1, 8), Vector2i(0, 8),
	]
	for i: int in range(15):
		var bit: int = (fmt >> (14 - i)) & 1
		var p1: Vector2i = coords1[i]
		grid[p1.x * size + p1.y] = bit
		if i < 7:
			grid[(size - 1 - i) * size + 8] = bit
		else:
			grid[8 * size + (size - 15 + i)] = bit
