class_name EmpCore
extends EnemyBase
## Volatile floating EMP Core: 4.0m AoE (120 dmg, 2.5s stun, chains to nearby EmpCores).

signal detonated(
	core: EmpCore,
	center: Vector3,
	radius_m: float,
	damage: int,
	stun_s: float,
	killer_id: String
)

const DEFAULT_DEF_PATH: String = "res://entities/defs/emp_core.tres"

var _has_detonated: bool = false
var _core_mesh: MeshInstance3D = null
var _ring_mesh: MeshInstance3D = null


func _init() -> void:
	super._init()
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_setup_from_def(_hp_scale: float) -> void:
	_has_detonated = false


func _on_tick_world(world_dt: float) -> void:
	position.y = spawn_origin.y + sin(age_world_s * 2.2) * 0.35
	if _ring_mesh != null:
		_ring_mesh.rotate_y(world_dt * 2.4)
		_ring_mesh.rotate_x(world_dt * 1.1)


func get_body_world_pos() -> Vector3:
	return global_position


func get_weakpoint_descriptors() -> Array[Dictionary]:
	return [{
		"part_id": "core",
		"world_pos": global_position + Vector3(0.0, 0.0, 0.42),
		"radius_m": 0.35,
		"radius_px": 14.0,
	}]


func _on_killed(killer_id: String) -> void:
	if _has_detonated:
		return
	_has_detonated = true
	var radius: float = enemy_def.aoe_radius_m if enemy_def != null else 4.0
	var dmg: int = enemy_def.aoe_damage if enemy_def != null else 120
	var stun_s: float = enemy_def.aoe_stun_s if enemy_def != null else 2.5
	detonated.emit(self, get_body_world_pos(), radius, dmg, stun_s, killer_id)


func detonate_into(
	enemies: Array,
	killer_id: String = "",
	now_ms: int = -1,
	visited: Dictionary = {}
) -> Dictionary:
	visited[entity_uid] = true
	var radius: float = enemy_def.aoe_radius_m if enemy_def != null else 4.0
	var dmg: int = enemy_def.aoe_damage if enemy_def != null else 120
	var stun_s: float = enemy_def.aoe_stun_s if enemy_def != null else 2.5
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
		other.apply_stun(stun_s)
		var res: Dictionary = other.apply_hit(
			dmg, {"is_crit": false, "part_id": "emp_aoe"}, killer_id, now_ms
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
		"affected": affected,
		"chained_count": chained_cores.size(),
		"score_delta": total_score,
	}


func _build_visuals() -> void:
	if _core_mesh != null:
		return
	var cyan_mat: Material = _load_shared_material(MAT_EMISSIVE_CYAN_PATH, Color(0.13, 0.83, 0.93))
	var trim_mat: Material = _load_shared_material(MAT_METALLIC_TRIM_PATH, Color(0.2, 0.28, 0.4))

	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "CoreSphere"
	var sphere := SphereMesh.new()
	sphere.radius = 0.46
	sphere.height = 0.92
	sphere.radial_segments = 10
	sphere.rings = 5
	_core_mesh.mesh = sphere
	_core_mesh.material_override = cyan_mat
	add_child(_core_mesh)
	_register_flash_mesh(_core_mesh)

	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.name = "OrbitRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.58
	torus.outer_radius = 0.68
	torus.rings = 16
	torus.ring_segments = 6
	_ring_mesh.mesh = torus
	_ring_mesh.material_override = trim_mat
	_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring_mesh)

	_create_hitbox("BodyHitbox", 0.68, Vector3.ZERO, "body", "body")
	_create_hitbox("CoreWeakpoint", 0.35, Vector3.ZERO, "weakpoint", "core")
