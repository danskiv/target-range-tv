class_name CalibrationOverlay
extends CanvasLayer
## Full-screen 5-point Z-order calibration overlay (Layer 100).
##
## Uses exact normalized coordinates:
## 0: (0.50,0.50), 1: (0.05,0.05), 2: (0.95,0.05), 3: (0.05,0.95), 4: (0.95,0.95)
## with edge-aware label positioning so corner labels never clip off-screen.

signal calibration_step_changed(step: int)

const CALIB_POINTS: Array[Dictionary] = [
	{"step": 0, "nx": 0.50, "ny": 0.50, "label": "CENTER"},
	{"step": 1, "nx": 0.05, "ny": 0.05, "label": "TOP LEFT"},
	{"step": 2, "nx": 0.95, "ny": 0.05, "label": "TOP RIGHT"},
	{"step": 3, "nx": 0.05, "ny": 0.95, "label": "BOTTOM LEFT"},
	{"step": 4, "nx": 0.95, "ny": 0.95, "label": "BOTTOM RIGHT"},
]

var _active_player: String = "P1"
var _current_step: int = 0
var _pulse_time: float = 0.0
var _result_timer: float = 0.0

@onready var root_ctrl: Control = $Root
@onready var draw_canvas: Control = $Root/TargetCanvas
@onready var header_box: PanelContainer = $Root/HeaderPanel
@onready var header_label: Label = $Root/HeaderPanel/VBox/TitleLabel
@onready var sub_label: Label = $Root/HeaderPanel/VBox/SubLabel
@onready var point_label: Label = $Root/PointLabel
@onready var result_label: Label = $Root/ResultLabel


func _ready() -> void:
	layer = 100
	visible = false
	if draw_canvas != null and not draw_canvas.draw.is_connected(_on_canvas_draw):
		draw_canvas.draw.connect(_on_canvas_draw)


func _process(delta: float) -> void:
	_sync_with_game_manager()
	if not visible:
		return
	_pulse_time += delta
	if _result_timer > 0.0:
		_result_timer = maxf(0.0, _result_timer - delta)
		if _result_timer <= 0.0 and result_label != null:
			result_label.visible = false
	_update_layout()
	if draw_canvas != null:
		draw_canvas.queue_redraw()


func start_calibration(player_id: String, step: int = 0) -> void:
	_active_player = player_id
	_current_step = clampi(step, 0, CALIB_POINTS.size() - 1)
	_pulse_time = 0.0
	if result_label != null:
		result_label.visible = false
	visible = true
	_update_header_text()
	_update_layout()
	calibration_step_changed.emit(_current_step)


func set_step(step: int) -> void:
	_current_step = clampi(step, 0, CALIB_POINTS.size() - 1)
	_update_header_text()
	_update_layout()
	calibration_step_changed.emit(_current_step)


func show_result(ok: bool, reason: String) -> void:
	if result_label == null:
		return
	result_label.visible = true
	_result_timer = 1.6
	if ok:
		result_label.text = "CALIBRATION LOCKED (%s)" % _active_player
		result_label.add_theme_color_override("font_color", Color(0.290, 0.871, 0.502, 1.0))
	else:
		result_label.text = "CALIBRATION FAILED: %s" % reason
		result_label.add_theme_color_override("font_color", Color(0.973, 0.443, 0.443, 1.0))


func stop_calibration() -> void:
	visible = false


func get_current_target_norm() -> Vector2:
	var pt: Dictionary = CALIB_POINTS[_current_step]
	return Vector2(float(pt["nx"]), float(pt["ny"]))


func _update_header_text() -> void:
	var pt: Dictionary = CALIB_POINTS[_current_step]
	if header_label != null:
		header_label.text = "5-POINT CALIBRATION  ·  PILOT %s" % _active_player
	if sub_label != null:
		sub_label.text = "POINT AT THE PULSING YELLOW TARGET & PULL TRIGGER (%d/5 %s)" % [
			_current_step + 1,
			str(pt["label"]),
		]
	if point_label != null:
		point_label.text = "%d/5  %s" % [_current_step + 1, str(pt["label"])]


func _update_layout() -> void:
	if root_ctrl == null:
		return
	var vp_size: Vector2 = root_ctrl.size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		vp_size = get_viewport().get_visible_rect().size
	var pt: Dictionary = CALIB_POINTS[_current_step]
	var norm: Vector2 = Vector2(float(pt["nx"]), float(pt["ny"]))
	var target_px: Vector2 = Vector2(vp_size.x * norm.x, vp_size.y * norm.y)

	# Keep header clear of CENTER target (0.50, 0.50) and TOP corners.
	if header_box != null:
		header_box.position.x = (vp_size.x - header_box.size.x) * 0.5
		header_box.position.y = 22.0 if _current_step != 0 else 44.0

	if point_label != null:
		var lbl_size: Vector2 = point_label.get_combined_minimum_size()
		point_label.size = lbl_size
		var margin: float = 14.0
		var offset_r: float = 34.0
		var lx: float = target_px.x - lbl_size.x * 0.5
		var ly: float = target_px.y + offset_r

		if norm.x < 0.25:
			lx = target_px.x + offset_r
		elif norm.x > 0.75:
			lx = target_px.x - offset_r - lbl_size.x

		if norm.y < 0.25:
			ly = target_px.y + offset_r * 0.65
		elif norm.y > 0.75:
			ly = target_px.y - offset_r * 0.65 - lbl_size.y

		lx = clampf(lx, margin, maxf(margin, vp_size.x - lbl_size.x - margin))
		ly = clampf(ly, margin, maxf(margin, vp_size.y - lbl_size.y - margin))
		point_label.position = Vector2(lx, ly)


func _on_canvas_draw() -> void:
	if draw_canvas == null:
		return
	var vp_size: Vector2 = draw_canvas.size
	var pt: Dictionary = CALIB_POINTS[_current_step]
	var center: Vector2 = Vector2(vp_size.x * float(pt["nx"]), vp_size.y * float(pt["ny"]))

	var pulse: float = 0.5 + 0.5 * sin(_pulse_time * 7.0)
	var outer_r: float = lerpf(24.0, 32.0, pulse)
	var inner_r: float = 10.0
	var yellow: Color = Color(0.984, 0.749, 0.141, 1.0)
	var glow_yellow: Color = Color(0.984, 0.749, 0.141, lerpf(0.25, 0.55, pulse))

	# Outer pulse halo
	draw_canvas.draw_arc(center, outer_r + 6.0, 0.0, TAU, 36, glow_yellow, 3.0, true)
	# Main yellow ring
	draw_canvas.draw_arc(center, outer_r, 0.0, TAU, 36, yellow, 3.5, true)
	# Inner ring + crosshair ticks
	draw_canvas.draw_arc(center, inner_r, 0.0, TAU, 24, Color.WHITE, 2.0, true)
	draw_canvas.draw_circle(center, 4.5, yellow)

	var tick_in: float = outer_r - 6.0
	var tick_out: float = outer_r + 12.0
	draw_canvas.draw_line(
		center + Vector2(-tick_out, 0.0), center + Vector2(-tick_in, 0.0), yellow, 2.5, true
	)
	draw_canvas.draw_line(
		center + Vector2(tick_in, 0.0), center + Vector2(tick_out, 0.0), yellow, 2.5, true
	)
	draw_canvas.draw_line(
		center + Vector2(0.0, -tick_out), center + Vector2(0.0, -tick_in), yellow, 2.5, true
	)
	draw_canvas.draw_line(
		center + Vector2(0.0, tick_in), center + Vector2(0.0, tick_out), yellow, 2.5, true
	)


func _sync_with_game_manager() -> void:
	var gm: Node = get_node_or_null("/root/GameManager")
	if gm == null:
		return
	var state_v: Variant = gm.get("state")
	if not (state_v is String):
		return
	var state_str: String = str(state_v)
	if state_str == "CALIBRATING":
		var pid_v: Variant = gm.get("active_calib_player")
		var step_v: Variant = gm.get("calib_step")
		var pid: String = str(pid_v) if pid_v is String and not str(pid_v).is_empty() else "P1"
		var step_i: int = int(step_v) if step_v is int else _current_step
		if not visible or _active_player != pid or _current_step != step_i:
			_active_player = pid
			_current_step = clampi(step_i, 0, CALIB_POINTS.size() - 1)
			visible = true
			_update_header_text()
	elif visible and _result_timer <= 0.0:
		visible = false
