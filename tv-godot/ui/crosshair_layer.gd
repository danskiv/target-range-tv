class_name CrosshairLayer
extends CanvasLayer
## Dynamic 4-player fantasy reticles (weapon-shaped, bloom, hitmarker, reload arc)
## plus a pre-warmed pool of 32 floating damage/score Labels (Layer 50).

const PLAYER_IDS: Array[String] = ["P1", "P2", "P3", "P4"]
const PLAYER_COLORS: Dictionary = {
	"P1": Color(0.220, 0.741, 0.973, 1.0),
	"P2": Color(0.910, 0.475, 0.976, 1.0),
	"P3": Color(0.290, 0.871, 0.502, 1.0),
	"P4": Color(0.961, 0.620, 0.043, 1.0),
}
const FLOAT_POOL_SIZE: int = 32

var _reticles: Dictionary = {}
var _camera_override: Camera3D = null
var _float_pool: Array[Dictionary] = []

@onready var root_ctrl: Control = $Root
@onready var reticle_canvas: Control = $Root/ReticleCanvas
@onready var float_container: Control = $Root/FloatingLabels


func _ready() -> void:
	layer = 50
	_init_reticles()
	_init_floating_pool()
	if reticle_canvas != null and not reticle_canvas.draw.is_connected(_on_reticle_draw):
		reticle_canvas.draw.connect(_on_reticle_draw)


func _process(delta: float) -> void:
	var real_dt: float = clampf(delta, 0.0, 0.1)
	_sync_from_game_manager()

	for pid: String in PLAYER_IDS:
		var st: Dictionary = _reticles[pid]
		st["bloom"] = maxf(0.0, float(st["bloom"]) - real_dt * 5.2)
		st["hit_timer"] = maxf(0.0, float(st["hit_timer"]) - real_dt)

	_update_floating_pool(real_dt)
	if reticle_canvas != null and visible:
		reticle_canvas.queue_redraw()


func set_camera(cam: Camera3D) -> void:
	_camera_override = cam


func set_player_state(
	player_id: String,
	connected: bool,
	aim_norm: Vector2,
	weapon_id: String = "pistol",
	reloading: bool = false,
	reload_progress: float = 0.0
) -> void:
	if not _reticles.has(player_id):
		return
	var st: Dictionary = _reticles[player_id]
	st["connected"] = connected
	st["aim_norm"] = aim_norm.clamp(Vector2.ZERO, Vector2.ONE)
	st["weapon"] = weapon_id
	st["reloading"] = reloading
	st["reload_progress"] = clampf(reload_progress, 0.0, 1.0)


func trigger_shot(player_id: String, weapon_id: String = "") -> void:
	if not _reticles.has(player_id):
		return
	var st: Dictionary = _reticles[player_id]
	if not weapon_id.is_empty():
		st["weapon"] = weapon_id
	var kick: float = 0.65
	match str(st["weapon"]):
		"shotgun":
			kick = 1.0
		"rail":
			kick = 0.95
		"smg":
			kick = 0.42
	st["bloom"] = minf(1.0, float(st["bloom"]) + kick)


func trigger_hitmarker(player_id: String, is_crit: bool = false) -> void:
	if not _reticles.has(player_id):
		return
	var st: Dictionary = _reticles[player_id]
	st["hit_timer"] = 0.16 if is_crit else 0.12
	st["hit_crit"] = is_crit


func spawn_floating_text(
	world_pos: Vector3,
	text: String,
	color: Color = Color.WHITE,
	is_crit: bool = false
) -> void:
	if _float_pool.is_empty():
		return
	var chosen_idx: int = -1
	var oldest_age: float = -1.0
	var oldest_idx: int = 0
	for i: int in range(_float_pool.size()):
		var entry: Dictionary = _float_pool[i]
		if not bool(entry["active"]):
			chosen_idx = i
			break
		if float(entry["age"]) > oldest_age:
			oldest_age = float(entry["age"])
			oldest_idx = i
	if chosen_idx < 0:
		chosen_idx = oldest_idx

	var slot: Dictionary = _float_pool[chosen_idx]
	var lbl: Label = slot["label"] as Label
	slot["active"] = true
	slot["world_pos"] = world_pos + Vector3(0.0, 0.35, 0.0)
	slot["age"] = 0.0
	slot["duration"] = 0.85 if is_crit else 0.68
	slot["vel_y"] = 1.35 if is_crit else 0.95
	slot["color"] = color
	lbl.text = text
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_font_size_override("font_size", 26 if is_crit else 20)
	lbl.modulate = Color(1.0, 1.0, 1.0, 1.0)
	lbl.visible = true
	_position_floating_label(slot)


func _init_reticles() -> void:
	for pid: String in PLAYER_IDS:
		_reticles[pid] = {
			"connected": false,
			"aim_norm": Vector2(0.5, 0.5),
			"weapon": "pistol",
			"bloom": 0.0,
			"hit_timer": 0.0,
			"hit_crit": false,
			"reloading": false,
			"reload_progress": 0.0,
		}


func _init_floating_pool() -> void:
	_float_pool.clear()
	if float_container == null:
		return
	for i: int in range(FLOAT_POOL_SIZE):
		var lbl := Label.new()
		lbl.name = "FloatLabel_%d" % i
		lbl.visible = false
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_color_override("font_outline_color", Color(0.118, 0.082, 0.165, 1.0))
		lbl.add_theme_constant_override("outline_size", 7)
		lbl.add_theme_font_size_override("font_size", 20)
		float_container.add_child(lbl)
		_float_pool.append({
			"active": false,
			"label": lbl,
			"world_pos": Vector3.ZERO,
			"age": 0.0,
			"duration": 0.68,
			"vel_y": 0.95,
			"color": Color.WHITE,
		})


func _update_floating_pool(real_dt: float) -> void:
	for slot: Dictionary in _float_pool:
		if not bool(slot["active"]):
			continue
		var age: float = float(slot["age"]) + real_dt
		var dur: float = float(slot["duration"])
		var lbl: Label = slot["label"] as Label
		if age >= dur:
			slot["active"] = false
			lbl.visible = false
			continue
		slot["age"] = age
		var pos3d: Vector3 = slot["world_pos"] as Vector3
		pos3d.y += float(slot["vel_y"]) * real_dt
		slot["world_pos"] = pos3d
		var alpha: float = 1.0 - clampf((age / dur - 0.45) / 0.55, 0.0, 1.0)
		lbl.modulate = Color(1.0, 1.0, 1.0, alpha)
		_position_floating_label(slot)


func _position_floating_label(slot: Dictionary) -> void:
	var lbl: Label = slot["label"] as Label
	var cam: Camera3D = _resolve_active_camera()
	if cam == null or not cam.is_inside_tree():
		lbl.visible = false
		return
	var pos3d: Vector3 = slot["world_pos"] as Vector3
	if cam.is_position_behind(pos3d):
		lbl.visible = false
		return
	var screen_pos: Vector2 = cam.unproject_position(pos3d)
	var min_sz: Vector2 = lbl.get_combined_minimum_size()
	lbl.size = min_sz
	lbl.position = screen_pos - min_sz * 0.5
	lbl.visible = true


func _resolve_active_camera() -> Camera3D:
	if _camera_override != null and is_instance_valid(_camera_override):
		return _camera_override
	var vp: Viewport = get_viewport()
	if vp != null:
		return vp.get_camera_3d()
	return null


func _on_reticle_draw() -> void:
	if reticle_canvas == null:
		return
	var vp_size: Vector2 = reticle_canvas.size
	var font: Font = ThemeDB.fallback_font
	var dark_ring := Color(0.118, 0.082, 0.165, 0.85)
	for pid: String in PLAYER_IDS:
		var st: Dictionary = _reticles[pid]
		if not bool(st["connected"]):
			continue
		var norm: Vector2 = st["aim_norm"] as Vector2
		var pos: Vector2 = Vector2(norm.x * vp_size.x, norm.y * vp_size.y)
		var col: Color = PLAYER_COLORS[pid]
		var weapon: String = str(st["weapon"])
		var bloom: float = float(st["bloom"])
		_draw_weapon_reticle(pos, col, dark_ring, weapon, bloom)

		if bool(st["reloading"]):
			var prog: float = float(st["reload_progress"])
			reticle_canvas.draw_arc(
				pos, 26.0, -PI * 0.5, -PI * 0.5 + TAU * prog, 24, Color(0.99, 0.94, 0.84), 3.0, true
			)

		var hit_t: float = float(st["hit_timer"])
		if hit_t > 0.0:
			var is_crit: bool = bool(st["hit_crit"])
			var h_col: Color = Color(0.961, 0.620, 0.043, 1.0) if is_crit else Color.WHITE
			var d_in: float = 6.0
			var d_out: float = 16.0 if is_crit else 12.0
			var w: float = 3.0 if is_crit else 2.2
			reticle_canvas.draw_line(
				pos + Vector2(-d_out, -d_out), pos + Vector2(-d_in, -d_in), h_col, w, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(d_in, -d_in), pos + Vector2(d_out, -d_out), h_col, w, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(-d_out, d_out), pos + Vector2(-d_in, d_in), h_col, w, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(d_in, d_in), pos + Vector2(d_out, d_out), h_col, w, true
			)

		if font != null:
			reticle_canvas.draw_string(
				font, pos + Vector2(19.0, -13.0), pid, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, dark_ring
			)
			reticle_canvas.draw_string(
				font, pos + Vector2(18.0, -14.0), pid, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col
			)


func _draw_weapon_reticle(
	pos: Vector2,
	col: Color,
	shadow_col: Color,
	weapon: String,
	bloom: float
) -> void:
	var spread: float = bloom * 10.0
	match weapon:
		"shotgun":
			# Blunderbuss scatter ring
			var r: float = 18.0 + spread * 1.2
			reticle_canvas.draw_arc(pos, r, 0.0, TAU, 24, shadow_col, 4.0, true)
			reticle_canvas.draw_arc(pos, r, 0.0, TAU, 24, col, 2.2, true)
			for dir: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
				var d: Vector2 = dir.normalized()
				reticle_canvas.draw_line(pos + d * (r - 3.0), pos + d * (r + 5.0), col, 2.4, true)
			reticle_canvas.draw_circle(pos, 2.6, col)
		"smg":
			# Crossbow diamond sight
			var r: float = 11.5 + spread
			reticle_canvas.draw_line(pos + Vector2(0, -r), pos + Vector2(r, 0), col, 2.2, true)
			reticle_canvas.draw_line(pos + Vector2(r, 0), pos + Vector2(0, r), col, 2.2, true)
			reticle_canvas.draw_line(pos + Vector2(0, r), pos + Vector2(-r, 0), col, 2.2, true)
			reticle_canvas.draw_line(pos + Vector2(-r, 0), pos + Vector2(0, -r), col, 2.2, true)
			reticle_canvas.draw_circle(pos, 2.4, Color(1.0, 0.96, 0.85, 1.0))
		"rail":
			# Arcane Ballista scope
			var r: float = 13.0 + spread * 0.6
			reticle_canvas.draw_arc(pos, r, 0.0, TAU, 28, shadow_col, 3.8, true)
			reticle_canvas.draw_arc(pos, r, 0.0, TAU, 28, col, 2.0, true)
			reticle_canvas.draw_line(pos + Vector2(-r - 12.0, 0), pos + Vector2(-4.0, 0), col, 2.0, true)
			reticle_canvas.draw_line(pos + Vector2(4.0, 0), pos + Vector2(r + 12.0, 0), col, 2.0, true)
			reticle_canvas.draw_line(pos + Vector2(0, -r - 12.0), pos + Vector2(0, -4.0), col, 2.0, true)
			reticle_canvas.draw_line(pos + Vector2(0, 4.0), pos + Vector2(0, r + 12.0), col, 2.0, true)
			reticle_canvas.draw_circle(pos, 2.6, Color(1.0, 0.96, 0.85, 1.0))
		_:
			# Flintlock default iron-sight crosshair
			var r_in: float = 7.0 + spread
			var r_out: float = 16.0 + spread
			reticle_canvas.draw_line(
				pos + Vector2(-r_out, 0), pos + Vector2(-r_in, 0), shadow_col, 4.0, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(r_in, 0), pos + Vector2(r_out, 0), shadow_col, 4.0, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(0, -r_out), pos + Vector2(0, -r_in), shadow_col, 4.0, true
			)
			reticle_canvas.draw_line(
				pos + Vector2(0, r_in), pos + Vector2(0, r_out), shadow_col, 4.0, true
			)
			reticle_canvas.draw_line(pos + Vector2(-r_out, 0), pos + Vector2(-r_in, 0), col, 2.4, true)
			reticle_canvas.draw_line(pos + Vector2(r_in, 0), pos + Vector2(r_out, 0), col, 2.4, true)
			reticle_canvas.draw_line(pos + Vector2(0, -r_out), pos + Vector2(0, -r_in), col, 2.4, true)
			reticle_canvas.draw_line(pos + Vector2(0, r_in), pos + Vector2(0, r_out), col, 2.4, true)
			reticle_canvas.draw_circle(pos, 2.6, Color(1.0, 0.96, 0.85, 1.0))


func _sync_from_game_manager() -> void:
	var gm: Node = get_node_or_null("/root/GameManager")
	if gm == null:
		return
	var state_v: Variant = gm.get("state")
	if state_v is String and str(state_v) == "CALIBRATING":
		visible = false
		return
	visible = true

	var players_v: Variant = gm.get("players")
	if not (players_v is Dictionary):
		return
	var players: Dictionary = players_v as Dictionary
	for pid: String in PLAYER_IDS:
		var slot: Variant = players.get(pid, null)
		if slot == null:
			_reticles[pid]["connected"] = false
			continue
		var conn: bool = bool(slot.get("connected"))
		var aim_v: Variant = slot.get("aim_norm")
		var aim: Vector2 = aim_v if aim_v is Vector2 else Vector2(0.5, 0.5)
		var weapon_v: Variant = slot.get("weapon")
		var weapon: String = str(weapon_v) if weapon_v is String else "pistol"
		var reloading: bool = bool(slot.get("reloading"))
		var r_prog_v: Variant = slot.get("reload_progress")
		var r_prog: float = float(r_prog_v) if (r_prog_v is float or r_prog_v is int) else 0.0
		set_player_state(pid, conn, aim, weapon, reloading, r_prog)
