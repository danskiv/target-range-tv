class_name PodiumStage
extends Node3D
## 3D Fantasy Hero Podium Ceremony obeying Mali 720p zero-shadow budget.
## Ranks #1..#4 castle stone pedestals rise smoothly with 3D Hero models
## (P1 Knight, P2 Mage, P3 Rogue, P4 Barbarian) looping "Cheer" animations.

signal podium_animation_finished

const TARGET_HEIGHTS: Array[float] = [2.2, 1.55, 1.1, 0.65]
const PEDESTAL_COLORS: Array[Color] = [
	Color("#F59E0B"),
	Color("#38BDF8"),
	Color("#DC2626"),
	Color("#4ADE80"),
]
const HERO_SCENES: Dictionary = {
	"P1": preload("res://assets/models/heroes/Knight.glb"),
	"P2": preload("res://assets/models/heroes/Mage.glb"),
	"P3": preload("res://assets/models/heroes/Rogue.glb"),
	"P4": preload("res://assets/models/heroes/Barbarian.glb"),
}
const HERO_SCALE: Vector3 = Vector3(0.95, 0.95, 0.95)
const RISE_DURATION_SEC: float = 1.15

var _animating: bool = false
var _anim_elapsed: float = 0.0
var _active_count: int = 0
var _hero_nodes: Dictionary = {}
var _hero_players: Dictionary = {}

@onready var pedestals: Array[Node3D] = [
	$Pedestals/Pedestal1,
	$Pedestals/Pedestal2,
	$Pedestals/Pedestal3,
	$Pedestals/Pedestal4,
]
@onready var confetti_left: CPUParticles3D = $ConfettiLeft
@onready var confetti_right: CPUParticles3D = $ConfettiRight


func _ready() -> void:
	_init_hero_pool()
	reset_podium()


func _process(delta: float) -> void:
	if not _animating:
		return
	_anim_elapsed += maxf(0.0, delta)
	var t: float = clampf(_anim_elapsed / RISE_DURATION_SEC, 0.0, 1.0)
	var eased: float = 1.0 - pow(1.0 - t, 3.0)
	_apply_pedestal_heights(eased)
	if t >= 1.0:
		_animating = false
		podium_animation_finished.emit()


func present_podium(standings: Array[Dictionary]) -> void:
	_hide_all_heroes()
	_active_count = mini(standings.size(), pedestals.size())
	for i: int in range(pedestals.size()):
		var ped: Node3D = pedestals[i]
		if ped == null:
			continue
		var has_player: bool = i < _active_count
		ped.visible = has_player
		if not has_player:
			continue

		var entry: Dictionary = standings[i]
		var rank: int = int(entry.get("rank", i + 1))
		var pid: String = str(entry.get("player_id", "P%d" % (i + 1)))
		var p_name: String = str(entry.get("name", pid))
		var score: int = int(entry.get("score", 0))
		var title: String = str(entry.get("title", "APEX MARKSMAN"))
		var trim_col: Color = PEDESTAL_COLORS[i]

		var display_name: String = (
			pid if p_name == pid or p_name.is_empty() else "%s · %s" % [pid, p_name]
		)
		var info_lbl: Label3D = ped.get_node_or_null("LabelAnchor/InfoLabel") as Label3D
		var title_lbl: Label3D = ped.get_node_or_null("LabelAnchor/TitleLabel") as Label3D
		if info_lbl != null:
			info_lbl.text = "#%d %s\n%d PTS" % [rank, display_name.to_upper(), score]
			info_lbl.modulate = trim_col
		if title_lbl != null:
			title_lbl.text = "[%s]" % title
			title_lbl.modulate = Color("#F59E0B") if i == 0 else Color(0.99, 0.94, 0.85, 1.0)

		_tint_pedestal(ped, trim_col)
		_attach_hero_to_pedestal(ped, pid)

	_anim_elapsed = 0.0
	_animating = _active_count > 0
	_apply_pedestal_heights(0.05)
	trigger_confetti()


func advance_animation(delta: float) -> void:
	_process(delta)
	for pid: String in _hero_players.keys():
		var hero: Node3D = _hero_nodes.get(pid, null) as Node3D
		var ap: AnimationPlayer = _hero_players[pid] as AnimationPlayer
		if hero != null and hero.visible and ap != null and ap.is_playing():
			ap.advance(delta)


func reset_podium() -> void:
	_animating = false
	_anim_elapsed = 0.0
	_active_count = 0
	_hide_all_heroes()
	for i: int in range(pedestals.size()):
		var ped: Node3D = pedestals[i]
		if ped != null:
			ped.visible = false
			_set_pedestal_height(ped, 0.1)


func trigger_confetti() -> void:
	for emitter: CPUParticles3D in [confetti_left, confetti_right]:
		if emitter != null:
			emitter.restart()
			emitter.emitting = true


func is_animating() -> bool:
	return _animating


func get_pedestal_height(index: int) -> float:
	if index < 0 or index >= pedestals.size():
		return 0.0
	var col_mesh: MeshInstance3D = pedestals[index].get_node_or_null("Column") as MeshInstance3D
	if col_mesh == null:
		return 0.0
	return col_mesh.scale.y


func get_pedestal_texts(index: int) -> Dictionary:
	if index < 0 or index >= pedestals.size():
		return {}
	var ped: Node3D = pedestals[index]
	var info_lbl: Label3D = ped.get_node_or_null("LabelAnchor/InfoLabel") as Label3D
	var title_lbl: Label3D = ped.get_node_or_null("LabelAnchor/TitleLabel") as Label3D
	return {
		"visible": ped.visible,
		"info": info_lbl.text if info_lbl != null else "",
		"title": title_lbl.text if title_lbl != null else "",
	}


func _init_hero_pool() -> void:
	_hero_nodes.clear()
	_hero_players.clear()
	for pid: String in HERO_SCENES.keys():
		var scene: PackedScene = HERO_SCENES[pid] as PackedScene
		if scene == null:
			continue
		var hero: Node3D = scene.instantiate() as Node3D
		if hero == null:
			continue
		hero.name = "Hero_%s" % pid
		hero.scale = HERO_SCALE
		hero.visible = false
		add_child(hero)
		_hero_nodes[pid] = hero
		var ap: AnimationPlayer = _find_animation_player(hero)
		if ap != null:
			if ap.has_animation("Cheer"):
				var anim: Animation = ap.get_animation("Cheer")
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
			_hero_players[pid] = ap


func _hide_all_heroes() -> void:
	for pid: String in _hero_nodes.keys():
		var hero: Node3D = _hero_nodes[pid] as Node3D
		if hero != null:
			hero.visible = false
			if hero.get_parent() != self:
				hero.get_parent().remove_child(hero)
				add_child(hero)
	for pid: String in _hero_players.keys():
		var ap: AnimationPlayer = _hero_players[pid] as AnimationPlayer
		if ap != null:
			ap.stop()


func _attach_hero_to_pedestal(ped: Node3D, player_id: String) -> void:
	var pid_key: String = player_id if _hero_nodes.has(player_id) else "P1"
	var hero: Node3D = _hero_nodes.get(pid_key, null) as Node3D
	var anchor: Node3D = ped.get_node_or_null("HeroAnchor") as Node3D
	if hero == null or anchor == null:
		return
	if hero.get_parent() != anchor:
		if hero.get_parent() != null:
			hero.get_parent().remove_child(hero)
		anchor.add_child(hero)
	hero.position = Vector3.ZERO
	hero.rotation = Vector3.ZERO
	hero.scale = HERO_SCALE
	hero.visible = true
	var ap: AnimationPlayer = _hero_players.get(pid_key, null) as AnimationPlayer
	if ap != null:
		if ap.has_animation("Cheer"):
			ap.play("Cheer")
		elif ap.has_animation("Idle"):
			ap.play("Idle")


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child: Node in node.get_children():
		var found: AnimationPlayer = _find_animation_player(child)
		if found != null:
			return found
	return null


func _apply_pedestal_heights(progress: float) -> void:
	for i: int in range(pedestals.size()):
		var ped: Node3D = pedestals[i]
		if ped == null or not ped.visible:
			continue
		var h: float = lerpf(0.12, TARGET_HEIGHTS[i], progress)
		_set_pedestal_height(ped, h)


func _set_pedestal_height(ped: Node3D, height_m: float) -> void:
	var col_mesh: MeshInstance3D = ped.get_node_or_null("Column") as MeshInstance3D
	var top_ring: MeshInstance3D = ped.get_node_or_null("TopRing") as MeshInstance3D
	var hero_anchor: Node3D = ped.get_node_or_null("HeroAnchor") as Node3D
	var label_anchor: Node3D = ped.get_node_or_null("LabelAnchor") as Node3D
	if col_mesh != null:
		col_mesh.scale.y = height_m
		col_mesh.position.y = height_m * 0.5
	if top_ring != null:
		top_ring.position.y = height_m + 0.06
	if hero_anchor != null:
		hero_anchor.position.y = height_m + 0.13
	if label_anchor != null:
		label_anchor.position.y = height_m + 2.35


func _tint_pedestal(ped: Node3D, trim_col: Color) -> void:
	var top_ring: MeshInstance3D = ped.get_node_or_null("TopRing") as MeshInstance3D
	if top_ring != null:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = trim_col
		mat.metallic = 0.35
		mat.roughness = 0.35
		mat.emission_enabled = true
		mat.emission = trim_col
		mat.emission_energy_multiplier = 1.6
		top_ring.material_override = mat

	var beam: MeshInstance3D = ped.get_node_or_null("SpotBeam") as MeshInstance3D
	if beam != null:
		var beam_mat := StandardMaterial3D.new()
		beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		beam_mat.albedo_color = Color(trim_col.r, trim_col.g, trim_col.b, 0.12)
		beam.material_override = beam_mat
