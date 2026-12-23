class_name EmpCore
extends EnemyBase
## Interactive Arena Traps ("frost" = FrostCrystal 5.0m 3.5s freeze / "fire" = Keg 4.5m 150 dmg).

signal detonated(
	core: EmpCore,
	center: Vector3,
	radius_m: float,
	damage: int,
	stun_s: float,
	killer_id: String
)

const DEFAULT_DEF_PATH: String = "res://entities/defs/emp_core.tres"
const FROST_GLB_PATH: String = "res://assets/models/creatures/FrostCrystal.glb"
const KEG_GLB_PATH: String = "res://assets/models/dungeon/keg.glb"
const BOMB_GLB_PATH: String = "res://assets/models/creatures/Bomb.glb"

const FROST_RADIUS_M: float = 5.0
const FROST_DURATION_S: float = 3.5
const FIRE_RADIUS_M: float = 4.5
const FIRE_DAMAGE: int = 150
const FIRE_STUN_S: float = 2.5

@export var trap_kind: String = "fire"

var _has_detonated: bool = false
var _visual_root: Node3D = null
var _ring_mesh: MeshInstance3D = null
var _label: Label3D = null


func _init() -> void:
	super._init()
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func set_trap_kind(kind: String) -> void:
	var norm: String = "frost" if kind.to_lower() == "frost" else "fire"
	if trap_kind == norm and _visual_root != null:
		return
	trap_kind = norm
	if _visual_root != null:
		_rebuild_trap_visuals()


func _on_setup_from_def(_hp_scale: float) -> void:
	_has_detonated = false


func _on_tick_world(world_dt: float) -> void:
	if trap_kind == "frost":
		position.y = spawn_origin.y + sin(age_world_s * 2.4) * 0.25
	else:
		position.y = spawn_origin.y + sin(age_world_s * 1.8) * 0.08
	if _ring_mesh != null:
		_ring_mesh.rotate_y(world_dt * 2.2)


func get_body_world_pos() -> Vector3:
	return global_position


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "core",
		"world_pos": global_position + Vector3(0.0, 0.0, 0.42),
		"radius_m": 0.38,
		"radius_px": 16.0,
	}]


func _on_killed(killer_id: String) -> void:
	if _has_detonated:
		return
	_has_detonated = true
	if trap_kind == "frost":
		detonated.emit(self, get_body_world_pos(), FROST_RADIUS_M, 0, FROST_DURATION_S, killer_id)
	else:
		detonated.emit(
			self, get_body_world_pos(), FIRE_RADIUS_M, FIRE_DAMAGE, FIRE_STUN_S, killer_id
		)


func detonate_into(
	enemies: Array,
	killer_id: String = "",
	now_ms: int = -1,
	visited: Dictionary = {}
) -> Dictionary:
	visited[entity_uid] = true
	var is_frost: bool = (trap_kind == "frost")
	var radius: float = FROST_RADIUS_M if is_frost else FIRE_RADIUS_M
	var dmg: int = 0 if is_frost else FIRE_DAMAGE
	var effect_s: float = FROST_DURATION_S if is_frost else FIRE_STUN_S
	var center_pos: Vector3 = get_body_world_pos()
	var affected: Array[EnemyBase] = []
	var chained_cores: Array[EmpCore] = []
	var total_score: int = 0

	for item: Variant in enemies:
		if not (item is EnemyBase):
			continue
		var other: EnemyBase = item as EnemyBase
		if other == self or not other.alive or other.is_ally_decoy():
			continue
		if visited.has(other.entity_uid):
			continue
		var dist: float = minf(
			position.distance_to(other.position),
			center_pos.distance_to(other.get_body_world_pos())
		)
		if dist > radius:
			continue
		affected.append(other)
		if is_frost:
			if other is EmpCore:
				var chain_res: Dictionary = other.apply_hit(
					other.hp, {"is_crit": false, "part_id": "frost_chain"}, killer_id, now_ms
				)
				total_score += int(chain_res.get("score_delta", 0))
				if not other.alive:
					chained_cores.append(other as EmpCore)
			else:
				other.apply_freeze(effect_s)
		else:
			other.apply_stun(effect_s)
			var res: Dictionary = other.apply_hit(
				dmg, {"is_crit": false, "part_id": "fire_aoe"}, killer_id, now_ms
			)
			total_score += int(res.get("score_delta", 0))
			if other is EmpCore and not other.alive:
				chained_cores.append(other as EmpCore)

	for chain_core: EmpCore in chained_cores:
		var sub: Dictionary = chain_core.detonate_into(enemies, killer_id, now_ms, visited)
		total_score += int(sub.get("score_delta", 0))
		for sub_e: Variant in sub.get("affected", []):
			if sub_e is EnemyBase and not affected.has(sub_e):
				affected.append(sub_e as EnemyBase)

	return {
		"trap_kind": trap_kind,
		"affected": affected,
		"chained_count": chained_cores.size(),
		"score_delta": total_score,
	}


func _build_visuals() -> void:
	if _visual_root != null:
		return
	_visual_root = Node3D.new()
	_visual_root.name = "TrapVisualRoot"
	add_child(_visual_root)
	_rebuild_trap_visuals()
	_create_hitbox("BodyHitbox", 0.72, Vector3.ZERO, "body", "body")
	_create_hitbox("CoreWeakpoint", 0.38, Vector3.ZERO, "weakpoint", "core")


func _rebuild_trap_visuals() -> void:
	if _visual_root == null:
		return
	for child: Node in _visual_root.get_children():
		_visual_root.remove_child(child)
		child.queue_free()
	_flash_meshes.clear()
	_flash_orig_mats.clear()
	_ring_mesh = null
	_label = null

	if trap_kind == "frost":
		_build_frost_visuals()
	else:
		_build_fire_visuals()


func _build_frost_visuals() -> void:
	var frost_col := Color(0.28, 0.85, 1.0, 1.0)
	if ResourceLoader.exists(FROST_GLB_PATH):
		var packed: Resource = ResourceLoader.load(FROST_GLB_PATH)
		if packed is PackedScene:
			var inst: Node3D = (packed as PackedScene).instantiate() as Node3D
			if inst != null:
				inst.scale = Vector3(1.9, 1.9, 1.9)
				_collect_trap_meshes(inst)
				_visual_root.add_child(inst)

	var ice_core := MeshInstance3D.new()
	ice_core.name = "FrostAura"
	var sph := SphereMesh.new()
	sph.radius = 0.44
	sph.height = 0.88
	sph.radial_segments = 8
	sph.rings = 4
	ice_core.mesh = sph
	var ice_mat := StandardMaterial3D.new()
	ice_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ice_mat.albedo_color = Color(0.35, 0.88, 1.0, 0.42)
	ice_mat.emission_enabled = true
	ice_mat.emission = frost_col
	ice_mat.emission_energy_multiplier = 2.0
	ice_core.material_override = ice_mat
	ice_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(ice_core)

	_add_trap_ring_and_label(frost_col, "FROST CRYSTAL")


func _build_fire_visuals() -> void:
	var fire_col := Color(1.0, 0.48, 0.12, 1.0)
	if ResourceLoader.exists(KEG_GLB_PATH):
		var keg_res: Resource = ResourceLoader.load(KEG_GLB_PATH)
		if keg_res is PackedScene:
			var keg_inst: Node3D = (keg_res as PackedScene).instantiate() as Node3D
			if keg_inst != null:
				keg_inst.scale = Vector3(0.62, 0.62, 0.62)
				keg_inst.position = Vector3(0.0, -0.62, 0.0)
				_collect_trap_meshes(keg_inst)
				_visual_root.add_child(keg_inst)

	if ResourceLoader.exists(BOMB_GLB_PATH):
		var bomb_res: Resource = ResourceLoader.load(BOMB_GLB_PATH)
		if bomb_res is PackedScene:
			var bomb_inst: Node3D = (bomb_res as PackedScene).instantiate() as Node3D
			if bomb_inst != null:
				bomb_inst.scale = Vector3(0.95, 0.95, 0.95)
				bomb_inst.position = Vector3(0.0, 0.72, 0.0)
				_collect_trap_meshes(bomb_inst)
				_visual_root.add_child(bomb_inst)

	var ember := MeshInstance3D.new()
	ember.name = "FireGlow"
	var sph := SphereMesh.new()
	sph.radius = 0.34
	sph.height = 0.68
	sph.radial_segments = 8
	sph.rings = 4
	ember.mesh = sph
	ember.position = Vector3(0.0, 0.08, 0.0)
	var fmat := StandardMaterial3D.new()
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.albedo_color = Color(1.0, 0.42, 0.1, 0.35)
	fmat.emission_enabled = true
	fmat.emission = fire_col
	fmat.emission_energy_multiplier = 2.2
	ember.material_override = fmat
	ember.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(ember)

	_add_trap_ring_and_label(fire_col, "FIRE KEG")


func _add_trap_ring_and_label(col: Color, label_txt: String) -> void:
	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.name = "TrapOrbitRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.62
	torus.outer_radius = 0.72
	torus.rings = 14
	torus.ring_segments = 6
	_ring_mesh.mesh = torus
	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.albedo_color = col
	rmat.emission_enabled = true
	rmat.emission = col
	rmat.emission_energy_multiplier = 1.9
	_ring_mesh.material_override = rmat
	_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(_ring_mesh)

	_label = Label3D.new()
	_label.name = "TrapLabel"
	_label.text = label_txt
	_label.position = Vector3(0.0, 1.18, 0.0)
	_label.font_size = 38
	_label.modulate = col
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_visual_root.add_child(_label)


func _collect_trap_meshes(root_node: Node) -> void:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			_register_flash_mesh(n as MeshInstance3D)
		for c: Node in n.get_children():
			stack.append(c)
