class_name LobbyCard
extends Area3D
## Shootable & D-pad navigable diegetic 3D fantasy crest panel for Monster Bastion Lobby.

signal card_shot(card_id: String, player_id: String)

@export var card_id: String = ""
@export var title_text: String = "PANEL"
@export var subtitle_text: String = ""
@export var status_text: String = ""
@export var accent_color: Color = Color(0.961, 0.620, 0.043, 1.0)

var _dpad_focused: bool = false
var _hit_flash: float = 0.0
var _hover_pulse: float = 0.0
var _base_scale: Vector3 = Vector3.ONE
var _frame_mat: StandardMaterial3D

@onready var frame_top: MeshInstance3D = $Visuals/FrameTop
@onready var frame_bottom: MeshInstance3D = $Visuals/FrameBottom
@onready var frame_left: MeshInstance3D = $Visuals/FrameLeft
@onready var frame_right: MeshInstance3D = $Visuals/FrameRight
@onready var title_label: Label3D = $Visuals/TitleLabel
@onready var subtitle_label: Label3D = $Visuals/SubtitleLabel
@onready var status_label: Label3D = $Visuals/StatusLabel


func _ready() -> void:
	_base_scale = scale
	_setup_materials()
	_refresh_labels()
	_apply_frame_color()


func _process(delta: float) -> void:
	if _hit_flash > 0.0:
		_hit_flash = maxf(0.0, _hit_flash - delta * 4.5)
	if _dpad_focused:
		_hover_pulse += delta * 5.0
	else:
		_hover_pulse = 0.0

	var target_scale_mult: float = 1.0
	if _dpad_focused:
		target_scale_mult = 1.06 + 0.015 * sin(_hover_pulse)
	target_scale_mult += _hit_flash * 0.08
	scale = _base_scale * target_scale_mult

	if _frame_mat != null:
		var gold := Color(0.961, 0.620, 0.043, 1.0)
		var base_col: Color = gold if _dpad_focused else accent_color
		var col: Color = base_col.lerp(Color(1.0, 0.96, 0.85, 1.0), _hit_flash * 0.75)
		_frame_mat.albedo_color = col
		_frame_mat.emission = col
		_frame_mat.emission_energy_multiplier = 2.0 if _dpad_focused else 1.25 + _hit_flash * 1.4


func configure(
	p_id: String,
	p_title: String,
	p_subtitle: String,
	p_status: String,
	p_accent: Color
) -> void:
	card_id = p_id
	title_text = p_title
	subtitle_text = p_subtitle
	status_text = p_status
	accent_color = p_accent
	_refresh_labels()
	_apply_frame_color()


func set_status(p_status: String) -> void:
	status_text = p_status
	if status_label != null:
		status_label.text = status_text


func set_dpad_focused(focused: bool) -> void:
	_dpad_focused = focused
	_apply_frame_color()


func trigger_hit(player_id: String) -> void:
	_hit_flash = 1.0
	card_shot.emit(card_id, player_id)


func _setup_materials() -> void:
	_frame_mat = StandardMaterial3D.new()
	_frame_mat.metallic = 0.35
	_frame_mat.roughness = 0.45
	_frame_mat.emission_enabled = true
	_frame_mat.emission_energy_multiplier = 1.3
	for bar: MeshInstance3D in [frame_top, frame_bottom, frame_left, frame_right]:
		if bar != null:
			bar.material_override = _frame_mat


func _refresh_labels() -> void:
	if title_label != null:
		title_label.text = title_text
	if subtitle_label != null:
		subtitle_label.text = subtitle_text
	if status_label != null:
		status_label.text = status_text
		status_label.modulate = accent_color


func _apply_frame_color() -> void:
	if _frame_mat == null:
		return
	var gold := Color(0.961, 0.620, 0.043, 1.0)
	var col: Color = gold if _dpad_focused else accent_color
	_frame_mat.albedo_color = col
	_frame_mat.emission = col
