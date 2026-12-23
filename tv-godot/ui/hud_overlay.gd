class_name HudOverlay
extends CanvasLayer
## Warm Fantasy Stone & Gold Tactical HUD (Layer 40):
## Top Gate HP / Time Freeze / Wave bar, bottom P1-P4 hero cards,
## center banner, and compact laptop control hint.

const PLAYER_IDS: Array[String] = ["P1", "P2", "P3", "P4"]
const PLAYER_COLORS: Dictionary = {
	"P1": Color(0.220, 0.741, 0.973, 1.0),
	"P2": Color(0.910, 0.475, 0.976, 1.0),
	"P3": Color(0.290, 0.871, 0.502, 1.0),
	"P4": Color(0.961, 0.620, 0.043, 1.0),
}
const WEAPON_DISPLAY_NAMES: Dictionary = {
	"pistol": "FLINTLOCK",
	"shotgun": "BLUNDERBUSS",
	"smg": "CROSSBOW",
	"rail": "BALLISTA",
}

var _banner_timer: float = 0.0
var _banner_duration: float = 1.6
var _manual_visibility: bool = false
var _use_manual: bool = false

@onready var mode_label: Label = $Root/TopCenter/VBox/HeaderRow/ModeBanner
@onready var timer_label: Label = $Root/TopCenter/VBox/HeaderRow/TimerValue
@onready var shield_bar: ProgressBar = $Root/TopCenter/VBox/BarsRow/ShieldBox/ShieldBar
@onready var shield_label: Label = $Root/TopCenter/VBox/BarsRow/ShieldBox/ShieldHeader/ShieldValue
@onready var overdrive_bar: ProgressBar = $Root/TopCenter/VBox/BarsRow/OverdriveBox/OverdriveBar
@onready var overdrive_label: Label = $Root/TopCenter/VBox/BarsRow/OverdriveBox/OdHeader/OdValue
@onready var banner_panel: PanelContainer = $Root/BannerPanel
@onready var banner_label: Label = $Root/BannerPanel/BannerLabel
@onready var pilot_cards: Array[PanelContainer] = [
	$Root/BottomStrip/P1Card,
	$Root/BottomStrip/P2Card,
	$Root/BottomStrip/P3Card,
	$Root/BottomStrip/P4Card,
]


func _ready() -> void:
	layer = 40
	visible = false
	if banner_panel != null:
		banner_panel.visible = false


func _process(delta: float) -> void:
	_sync_from_game_manager()
	if _banner_timer > 0.0 and banner_panel != null:
		_banner_timer = maxf(0.0, _banner_timer - delta)
		if _banner_timer <= 0.0:
			banner_panel.visible = false
		else:
			var fade: float = clampf(_banner_timer / minf(0.35, _banner_duration), 0.0, 1.0)
			banner_panel.modulate = Color(1.0, 1.0, 1.0, fade)


func set_hud_visible(show_hud: bool) -> void:
	_use_manual = true
	_manual_visibility = show_hud
	visible = show_hud


func set_match_info(mode_banner: String, time_remaining_sec: float) -> void:
	if mode_label != null:
		mode_label.text = _format_fantasy_banner(mode_banner)
	if timer_label != null:
		var total: int = maxi(0, int(ceil(time_remaining_sec)))
		@warning_ignore("integer_division")
		var mins: int = total / 60
		var secs: int = total % 60
		timer_label.text = "%02d:%02d" % [mins, secs]


func set_team_shield(current_shield: int, max_shield: int) -> void:
	var safe_max: int = maxi(1, max_shield)
	var clamped: int = clampi(current_shield, 0, safe_max)
	if shield_bar != null:
		shield_bar.max_value = safe_max
		shield_bar.value = clamped
	if shield_label != null:
		shield_label.text = "%d / %d" % [clamped, safe_max]


func set_overdrive(pct: float, active: bool = false) -> void:
	var clamped: float = clampf(pct, 0.0, 100.0)
	if overdrive_bar != null:
		overdrive_bar.max_value = 100.0
		overdrive_bar.value = clamped
	if overdrive_label != null:
		if active:
			overdrive_label.text = "FROZEN!"
			overdrive_label.add_theme_color_override("font_color", Color(0.961, 0.620, 0.043, 1.0))
		elif clamped >= 100.0:
			overdrive_label.text = "READY (100%)"
			overdrive_label.add_theme_color_override("font_color", Color(0.220, 0.741, 0.973, 1.0))
		else:
			overdrive_label.text = "%d%%" % int(round(clamped))
			overdrive_label.add_theme_color_override("font_color", Color(0.96, 0.90, 0.80, 1.0))


func set_player_hud(player_id: String, data: Dictionary) -> void:
	var idx: int = PLAYER_IDS.find(player_id)
	if idx < 0 or idx >= pilot_cards.size():
		return
	var card: PanelContainer = pilot_cards[idx]
	if card == null:
		return

	var connected: bool = bool(data.get("connected", false))
	card.visible = connected
	if not connected:
		return

	var col: Color = PLAYER_COLORS[player_id]
	var top_lbl: Label = card.get_node_or_null("VBox/TopRow/PilotWeapon") as Label
	var score_lbl: Label = card.get_node_or_null("VBox/TopRow/ScoreCombo") as Label
	var ammo_lbl: Label = card.get_node_or_null("VBox/AmmoRow/AmmoText") as Label
	var pips_lbl: Label = card.get_node_or_null("VBox/AmmoRow/AmmoPips") as Label

	var raw_weapon: String = str(data.get("weapon", "pistol")).to_lower()
	var weapon: String = str(WEAPON_DISPLAY_NAMES.get(raw_weapon, raw_weapon.to_upper()))
	var score: int = int(data.get("score", 0))
	var combo: int = int(data.get("combo", 0))
	var ammo: int = int(data.get("ammo", 0))
	var max_ammo: int = maxi(1, int(data.get("max_ammo", 8)))
	var reloading: bool = bool(data.get("reloading", false))

	if top_lbl != null:
		top_lbl.text = "%s · %s" % [player_id, weapon]
		top_lbl.add_theme_color_override("font_color", col)
	if score_lbl != null:
		score_lbl.text = "%d pts%s" % [score, ("  x%d" % combo) if combo > 1 else ""]
	if ammo_lbl != null:
		ammo_lbl.text = "RELOADING" if reloading else "%d/%d" % [ammo, max_ammo]
		ammo_lbl.add_theme_color_override(
			"font_color",
			Color(0.961, 0.620, 0.043, 1.0) if reloading else Color(0.992, 0.941, 0.859, 1.0)
		)
	if pips_lbl != null:
		pips_lbl.text = _build_ammo_pips(ammo, max_ammo)
		pips_lbl.add_theme_color_override("font_color", col)


func show_banner(
	text: String,
	color: Color = Color(0.961, 0.620, 0.043, 1.0),
	duration: float = 1.6
) -> void:
	if banner_panel == null or banner_label == null:
		return
	var clean_text: String = _format_fantasy_banner(text)
	if clean_text.contains("OVERDRIVE"):
		clean_text = clean_text.replace("OVERDRIVE", "TIME FREEZE")
	banner_label.text = clean_text
	banner_label.add_theme_color_override("font_color", color)
	_banner_duration = maxf(0.2, duration)
	_banner_timer = _banner_duration
	banner_panel.modulate = Color(1.0, 1.0, 1.0, 1.0)
	banner_panel.visible = true


static func _format_fantasy_banner(raw: String) -> String:
	var out: String = raw
	out = out.replace("OPERATION", "SIEGE DEFENSE")
	out = out.replace("PARTY_BLITZ", "GOBLIN CARNIVAL")
	out = out.replace("PARTY BLITZ", "GOBLIN CARNIVAL")
	return out


static func _build_ammo_pips(ammo: int, max_ammo: int) -> String:
	var count_cap: int = mini(max_ammo, 12)
	var ratio: float = float(ammo) / float(maxi(1, max_ammo))
	var filled: int = clampi(int(round(ratio * count_cap)), 0, count_cap)
	if ammo > 0 and filled == 0:
		filled = 1
	var out: String = ""
	for i: int in range(count_cap):
		out += "|" if i < filled else "."
	return out


func _sync_from_game_manager() -> void:
	var gm: Node = get_node_or_null("/root/GameManager")
	if gm == null:
		return
	var state_v: Variant = gm.get("state")
	if not (state_v is String):
		return
	var state_str: String = str(state_v)
	if state_str == "CALIBRATING" or state_str == "LOBBY" or state_str == "BOOT":
		visible = false
		return
	if not _use_manual:
		visible = (
			state_str == "COUNTDOWN"
			or state_str == "PLAYING"
			or state_str == "BLITZ_INTERMISSION"
		)
	else:
		visible = _manual_visibility

	var mode_v: Variant = gm.get("mode")
	var wave_v: Variant = gm.get("wave_index")
	var timer_v: Variant = gm.get("match_time_remaining")
	var mode_str: String = str(mode_v).to_upper() if mode_v is String else "SIEGE DEFENSE"
	var wave_num: int = int(wave_v) if wave_v is int else 1
	var banner_txt: String = "%s  ·  WAVE %d" % [_format_fantasy_banner(mode_str), wave_num]
	var t_rem: float = float(timer_v) if (timer_v is float or timer_v is int) else 0.0
	set_match_info(banner_txt, t_rem)

	var shield_v: Variant = gm.get("team_shield")
	var max_shield_v: Variant = gm.get("max_team_shield")
	if shield_v is int:
		set_team_shield(int(shield_v), int(max_shield_v) if max_shield_v is int else 100)

	var od_v: Variant = gm.get("overdrive_pct")
	var od_active_v: Variant = gm.get("overdrive_active")
	if od_v is float or od_v is int:
		set_overdrive(float(od_v), bool(od_active_v))

	var players_v: Variant = gm.get("players")
	if players_v is Dictionary:
		var players: Dictionary = players_v as Dictionary
		for pid: String in PLAYER_IDS:
			var slot: Variant = players.get(pid, null)
			if slot == null:
				set_player_hud(pid, {"connected": false})
				continue
			set_player_hud(pid, {
				"connected": bool(slot.get("connected")),
				"weapon": str(slot.get("weapon")),
				"score": int(slot.get("score")),
				"combo": int(slot.get("combo")),
				"ammo": int(slot.get("ammo")),
				"max_ammo": int(slot.get("max_ammo")),
				"reloading": bool(slot.get("reloading")),
			})
