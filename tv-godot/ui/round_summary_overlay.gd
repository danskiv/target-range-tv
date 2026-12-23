class_name RoundSummaryOverlay
extends CanvasLayer
## Responsive 1280x720 MONSTER BASTION Round Summary & Leaderboard Overlay (Layer 60).
## Supports Siege Defense (Victory/Defeat, Bastion Score, Accuracy %, Overlord Slain)
## and Goblin Carnival (Hero Podium Standings + Fantasy Titles + Top-5 Leaderboard).

signal play_again_requested
signal return_lobby_requested

const COLOR_ARCANE: Color = Color("#38BDF8")
const COLOR_CRIMSON: Color = Color("#DC2626")
const COLOR_GOLD: Color = Color("#F59E0B")
const COLOR_EMERALD: Color = Color("#4ADE80")
const COLOR_RED: Color = Color("#F87171")

const FANTASY_TITLES: Dictionary = {
	"APEX MARKSMAN": "BASTION CHAMPION",
	"DEADEYE": "EAGLE-EYE ARCHER",
	"TRIGGER HAPPY": "IRON VOLLEY",
	"SPEED DEMON": "QUICKSILVER DUELIST",
	"MISSILE BUSTER": "WARD BREAKER",
	"PACIFIST": "PEACEFUL SQUIRE",
}

const FALLBACK_PLAY_AGAIN_NORM := Rect2(0.22, 0.82, 0.27, 0.11)
const FALLBACK_RETURN_LOBBY_NORM := Rect2(0.51, 0.82, 0.27, 0.11)

var _focused_action: String = "play_again"
var _last_mode: String = "operation"

@onready var root_ctrl: Control = $Root
@onready var header_title: Label = $Root/MainFrame/VBox/HeaderPanel/VBox/TitleLabel
@onready var header_sub: Label = $Root/MainFrame/VBox/HeaderPanel/VBox/SubLabel
@onready var stat1_val: Label = $Root/MainFrame/VBox/StatsBar/Stat1/VBox/Value
@onready var stat1_key: Label = $Root/MainFrame/VBox/StatsBar/Stat1/VBox/Key
@onready var stat2_val: Label = $Root/MainFrame/VBox/StatsBar/Stat2/VBox/Value
@onready var stat2_key: Label = $Root/MainFrame/VBox/StatsBar/Stat2/VBox/Key
@onready var stat3_val: Label = $Root/MainFrame/VBox/StatsBar/Stat3/VBox/Value
@onready var stat3_key: Label = $Root/MainFrame/VBox/StatsBar/Stat3/VBox/Key
@onready var left_title: Label = $Root/MainFrame/VBox/Columns/LeftPanel/VBox/Title
@onready var left_rows: VBoxContainer = $Root/MainFrame/VBox/Columns/LeftPanel/VBox/Rows
@onready var right_title: Label = $Root/MainFrame/VBox/Columns/RightPanel/VBox/Title
@onready var right_rows: VBoxContainer = $Root/MainFrame/VBox/Columns/RightPanel/VBox/Rows
@onready var btn_play_again: Button = $Root/FooterBar/BtnPlayAgain
@onready var btn_return_lobby: Button = $Root/FooterBar/BtnReturnLobby


func _ready() -> void:
	layer = 60
	visible = false
	if btn_play_again != null and not btn_play_again.pressed.is_connected(_on_play_again_pressed):
		btn_play_again.pressed.connect(_on_play_again_pressed)
	if (
		btn_return_lobby != null
		and not btn_return_lobby.pressed.is_connected(_on_return_lobby_pressed)
	):
		btn_return_lobby.pressed.connect(_on_return_lobby_pressed)
	_apply_focus_visuals()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_up"):
		set_focused_action("play_again")
		_play_sfx("sfx_ui_hover", "res://assets/audio/sfx_ui_hover.ogg")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right") or event.is_action_pressed("ui_down"):
		set_focused_action("return_lobby")
		_play_sfx("sfx_ui_hover", "res://assets/audio/sfx_ui_hover.ogg")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		activate_focused()
		get_viewport().set_input_as_handled()


func show_results(results: Dictionary) -> void:
	var mode_str: String = str(results.get("mode", "operation"))
	if mode_str == "party_blitz":
		show_blitz_results(results)
	else:
		show_operation_results(results)


func show_operation_results(results: Dictionary) -> void:
	_last_mode = "operation"
	var victory: bool = bool(results.get("victory", false))
	var team_score: int = maxi(0, int(results.get("team_score", results.get("score", 0))))
	var acc_pct: int = clampi(int(results.get("accuracy_pct", 0)), 0, 100)
	var boss_defeated: bool = bool(results.get("boss_defeated", false))

	if header_title != null:
		header_title.text = (
			"SIEGE DEFENSE COMPLETE — VICTORY"
			if victory
			else "SIEGE DEFENSE FAILED — DEFEAT"
		)
		header_title.add_theme_color_override("font_color", COLOR_EMERALD if victory else COLOR_RED)
	if header_sub != null:
		header_sub.text = (
			"STAGE %d · MONSTER BASTION COURTYARD DEBRIEF"
			% maxi(1, int(results.get("stage", 1)))
		)

	_set_stat_cards(
		"BASTION SCORE", "%d" % team_score, COLOR_GOLD,
		"ACCURACY", "%d%%" % acc_pct, COLOR_ARCANE,
		"OVERLORD SLAIN", "YES" if boss_defeated else "NO", COLOR_EMERALD if boss_defeated else COLOR_RED
	)

	if left_title != null:
		left_title.text = "HERO BREAKDOWN"
	_clear_rows(left_rows)

	var players_raw: Variant = results.get("players", [])
	if players_raw is Array and not (players_raw as Array).is_empty():
		for item: Variant in players_raw:
			if item is Dictionary:
				var p: Dictionary = item
				var pid: String = str(p.get("player_id", "P1"))
				var p_score: int = int(p.get("score", 0))
				var p_acc: int = clampi(int(p.get("accuracy_pct", 0)), 0, 100)
				var p_crits: int = int(p.get("crit_hits", 0))
				var p_combo: int = int(p.get("max_combo", 0))
				var line: String = "%s   %d pts   %d%% acc   %d crits   x%d max" % [
					pid, p_score, p_acc, p_crits, p_combo
				]
				_add_row(left_rows, line, Color(str(PlayerSlot.PALETTE.get(pid, "#38BDF8"))))
	else:
		_add_row(left_rows, "NO HERO CHRONICLES RECORDED", Color(0.84, 0.76, 0.66, 1.0))

	if right_title != null:
		right_title.text = "TOP 5 SIEGE DEFENSE LEADERBOARD"
	_populate_leaderboard(_get_leaderboard(false), false)

	set_focused_action("play_again")
	visible = true


func show_blitz_results(results: Dictionary) -> void:
	_last_mode = "party_blitz"
	var standings: Array = results.get("standings", [])
	var winner_id: String = str(results.get("winner_id", "P1"))
	var winner_score: int = maxi(0, int(results.get("winner_score", 0)))
	var winner_acc: int = clampi(int(results.get("winner_accuracy_pct", 0)), 0, 100)

	if header_title != null:
		header_title.text = "GOBLIN CARNIVAL — PODIUM CEREMONY"
		header_title.add_theme_color_override("font_color", COLOR_GOLD)
	if header_sub != null:
		header_sub.text = "CHAMPION: %s  ·  MONSTER BASTION CARNIVAL TRIALS" % winner_id

	_set_stat_cards(
		"CHAMPION", winner_id, Color(str(PlayerSlot.PALETTE.get(winner_id, "#F59E0B"))),
		"WINNING SCORE", "%d" % winner_score, COLOR_GOLD,
		"WINNER ACCURACY", "%d%%" % winner_acc, COLOR_ARCANE
	)

	if left_title != null:
		left_title.text = "HERO PODIUM & GUILD HONORS"
	_clear_rows(left_rows)

	if not standings.is_empty():
		for item: Variant in standings:
			if item is Dictionary:
				var p: Dictionary = item
				var rank: int = int(p.get("rank", 1))
				var pid: String = str(p.get("player_id", "P1"))
				var p_score: int = int(p.get("score", 0))
				var p_acc: int = clampi(int(p.get("accuracy_pct", 0)), 0, 100)
				var raw_title: String = str(p.get("title", "APEX MARKSMAN"))
				var title: String = str(FANTASY_TITLES.get(raw_title, raw_title))
				var react_ms: int = int(p.get("best_reaction_ms", 0))
				var react_str: String = (" · %dms" % react_ms) if react_ms > 0 else ""
				var line: String = "#%d %s  |  %d pts (%d%%%s)  [%s]" % [
					rank, pid, p_score, p_acc, react_str, title
				]
				var col: Color = (
					COLOR_GOLD
					if rank == 1
					else Color(str(PlayerSlot.PALETTE.get(pid, "#38BDF8")))
				)
				_add_row(left_rows, line, col)
	else:
		_add_row(left_rows, "NO STANDINGS RECORDED", Color(0.84, 0.76, 0.66, 1.0))

	if right_title != null:
		right_title.text = "TOP 5 GOBLIN CARNIVAL LEADERBOARD"
	_populate_leaderboard(_get_leaderboard(true), true)

	set_focused_action("play_again")
	visible = true


func hide_summary() -> void:
	visible = false


func handle_shot(norm_pos: Vector2) -> String:
	if not visible:
		return ""
	var clamped := Vector2(clampf(norm_pos.x, 0.0, 1.0), clampf(norm_pos.y, 0.0, 1.0))
	var play_rect: Rect2 = get_button_norm_rect("play_again")
	var lobby_rect: Rect2 = get_button_norm_rect("return_lobby")

	if play_rect.grow(0.015).has_point(clamped):
		set_focused_action("play_again")
		_on_play_again_pressed()
		return "play_again"
	if lobby_rect.grow(0.015).has_point(clamped):
		set_focused_action("return_lobby")
		_on_return_lobby_pressed()
		return "return_lobby"
	return ""


func get_button_norm_rect(action: String) -> Rect2:
	var btn: Button = btn_play_again if action == "play_again" else btn_return_lobby
	var fallback: Rect2 = (
		FALLBACK_PLAY_AGAIN_NORM if action == "play_again" else FALLBACK_RETURN_LOBBY_NORM
	)
	if btn == null:
		return fallback
	var vp_size: Vector2 = _get_vp_size()
	var g_rect: Rect2 = btn.get_global_rect()
	var unlaid_out: bool = (
		g_rect.size.x <= 2.0
		or g_rect.size.y <= 2.0
		or (action == "return_lobby" and btn.position.x <= 1.0)
	)
	if unlaid_out or vp_size.x <= 2.0 or vp_size.y <= 2.0:
		return fallback
	return Rect2(
		g_rect.position.x / vp_size.x,
		g_rect.position.y / vp_size.y,
		g_rect.size.x / vp_size.x,
		g_rect.size.y / vp_size.y
	)


func set_focused_action(action: String) -> void:
	_focused_action = "return_lobby" if action == "return_lobby" else "play_again"
	_apply_focus_visuals()


func get_focused_action() -> String:
	return _focused_action


func activate_focused() -> String:
	if _focused_action == "return_lobby":
		_on_return_lobby_pressed()
		return "return_lobby"
	_on_play_again_pressed()
	return "play_again"


func get_displayed_snapshot() -> Dictionary:
	var s1: String = "%s:%s" % [
		stat1_key.text if stat1_key != null else "",
		stat1_val.text if stat1_val != null else "",
	]
	var s2: String = "%s:%s" % [
		stat2_key.text if stat2_key != null else "",
		stat2_val.text if stat2_val != null else "",
	]
	var s3: String = "%s:%s" % [
		stat3_key.text if stat3_key != null else "",
		stat3_val.text if stat3_val != null else "",
	]
	return {
		"visible": visible,
		"mode": _last_mode,
		"header": header_title.text if header_title != null else "",
		"stat1": s1,
		"stat2": s2,
		"stat3": s3,
		"left_rows": _collect_row_texts(left_rows),
		"right_rows": _collect_row_texts(right_rows),
	}


func _on_play_again_pressed() -> void:
	_play_sfx("sfx_ui_select", "res://assets/audio/sfx_ui_select.ogg")
	play_again_requested.emit()


func _on_return_lobby_pressed() -> void:
	_play_sfx("sfx_ui_select", "res://assets/audio/sfx_ui_select.ogg")
	return_lobby_requested.emit()


func _set_stat_cards(
	k1: String, v1: String, c1: Color,
	k2: String, v2: String, c2: Color,
	k3: String, v3: String, c3: Color
) -> void:
	if stat1_key != null:
		stat1_key.text = k1
	if stat1_val != null:
		stat1_val.text = v1
		stat1_val.add_theme_color_override("font_color", c1)
	if stat2_key != null:
		stat2_key.text = k2
	if stat2_val != null:
		stat2_val.text = v2
		stat2_val.add_theme_color_override("font_color", c2)
	if stat3_key != null:
		stat3_key.text = k3
	if stat3_val != null:
		stat3_val.text = v3
		stat3_val.add_theme_color_override("font_color", c3)


func _populate_leaderboard(entries: Array[Dictionary], is_blitz: bool) -> void:
	_clear_rows(right_rows)
	var limit: int = mini(entries.size(), 5)
	if limit == 0:
		_add_row(right_rows, "NO RECORDS YET", Color(0.84, 0.76, 0.66, 1.0))
		return
	for i: int in range(limit):
		var e: Dictionary = entries[i]
		var score: int = int(e.get("score", 0))
		var acc: int = clampi(int(e.get("accuracy_pct", 0)), 0, 100)
		var players: int = int(e.get("players", 1))
		var line: String = ""
		if is_blitz:
			var winner: String = str(e.get("winner", "P1"))
			line = "#%d  %d pts  ·  %s  (%d%%, %dP)" % [i + 1, score, winner, acc, players]
		else:
			var stage: int = int(e.get("stage", 1))
			line = "#%d  %d pts  ·  STG %d  (%d%%, %dP)" % [i + 1, score, stage, acc, players]
		var col: Color = COLOR_GOLD if i == 0 else Color(0.96, 0.90, 0.80, 1.0)
		_add_row(right_rows, line, col)


func _clear_rows(container: VBoxContainer) -> void:
	if container == null:
		return
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()


func _add_row(container: VBoxContainer, text: String, color: Color) -> void:
	if container == null:
		return
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 16)
	lbl.add_theme_color_override("font_color", color)
	lbl.clip_text = true
	container.add_child(lbl)


func _collect_row_texts(container: VBoxContainer) -> Array[String]:
	var out: Array[String] = []
	if container == null:
		return out
	for child: Node in container.get_children():
		if child is Label:
			out.append((child as Label).text)
	return out


func _apply_focus_visuals() -> void:
	if btn_play_again != null:
		var is_play: bool = (_focused_action == "play_again")
		btn_play_again.text = "▶ PLAY AGAIN" if is_play else "PLAY AGAIN"
		btn_play_again.modulate = COLOR_GOLD if is_play else Color(0.84, 0.76, 0.66, 0.88)
	if btn_return_lobby != null:
		var is_lobby: bool = (_focused_action == "return_lobby")
		btn_return_lobby.text = "▶ RETURN TO LOBBY" if is_lobby else "RETURN TO LOBBY"
		btn_return_lobby.modulate = COLOR_GOLD if is_lobby else Color(0.84, 0.76, 0.66, 0.88)


func _get_vp_size() -> Vector2:
	if root_ctrl != null and root_ctrl.size.x > 1.0 and root_ctrl.size.y > 1.0:
		return root_ctrl.size
	var vp: Viewport = get_viewport()
	if vp != null:
		var sz: Vector2 = vp.get_visible_rect().size
		if sz.x > 1.0 and sz.y > 1.0:
			return sz
	return Vector2(1280.0, 720.0)


func _get_leaderboard(is_blitz: bool) -> Array[Dictionary]:
	var store: Node = get_node_or_null("/root/SaveStore")
	if store == null:
		return []
	var method: String = "get_blitz_leaderboard" if is_blitz else "get_operation_leaderboard"
	if not store.has_method(method):
		return []
	var raw: Variant = store.call(method)
	var out: Array[Dictionary] = []
	if raw is Array:
		for item: Variant in raw:
			if item is Dictionary:
				out.append(item as Dictionary)
	return out


func _play_sfx(sfx_id: String, path: String) -> void:
	var ad: Node = get_node_or_null("/root/AudioDirector")
	if ad != null and ad.has_method("play_sfx"):
		ad.call("play_sfx", sfx_id, path)
