class_name ValkyrieMech
extends EnemyBase
## Stage 1 Boss (1400 HP base): 2 phases (<50%), 3 weakpoints, rockets, ScoutDrone escorts.

signal phase_changed(boss: ValkyrieMech, new_phase: int)
signal part_destroyed(boss: ValkyrieMech, part_id: String)
signal rocket_launch_requested(from_pos: Vector3, target_pos: Vector3, speed_mps: float)
signal escort_summon_requested(spawn_pos: Vector3)

const DEFAULT_DEF_PATH: String = "res://entities/defs/valkyrie_mech.tres"
const BASE_POD_HP: int = 250
const POD_BREAK_BONUS: int = 200
const ROCKET_INTERVAL_P1_S: float = 3.2
const ROCKET_INTERVAL_P2_S: float = 3.4
const ESCORT_INTERVAL_S: float = 7.5
const BARRAGE_INTERVAL_P2_S: float = 8.0

var phase: int = 1
var chest_exposed: bool = false
var left_pod_hp: int = 250
var right_pod_hp: int = 250
var left_pod_max_hp: int = 250
var right_pod_max_hp: int = 250

var _rocket_timer_s: float = 2.0
var _escort_timer_s: float = 5.5
var _barrage_timer_s: float = 4.5

var _chassis_mesh: MeshInstance3D = null
var _left_pod_mesh: MeshInstance3D = null
var _right_pod_mesh: MeshInstance3D = null
var _chest_door_mesh: MeshInstance3D = null
var _chest_core_mesh: MeshInstance3D = null
var _lock_ring_mesh: MeshInstance3D = null


func _init() -> void:
	super._init()
	if enemy_def == null and ResourceLoader.exists(DEFAULT_DEF_PATH):
		var res: Resource = ResourceLoader.load(DEFAULT_DEF_PATH)
		if res is EnemyDef:
			setup_from_def(res as EnemyDef, 1.0)


func _on_setup_from_def(hp_scale: float) -> void:
	phase = 1
	chest_exposed = false
	left_pod_max_hp = maxi(1, int(round(float(BASE_POD_HP) * maxf(hp_scale, 0.1))))
	right_pod_max_hp = left_pod_max_hp
	left_pod_hp = left_pod_max_hp
	right_pod_hp = right_pod_max_hp
	_rocket_timer_s = 2.0
	_escort_timer_s = 5.5
	_barrage_timer_s = 4.5
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	_sync_phase_visuals()


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 1.8
	position.x = spawn_origin.x + sin(age_world_s * spd * 0.55) * 3.2

	_rocket_timer_s -= world_dt
	if _rocket_timer_s <= 0.0:
		if phase == 1:
			_rocket_timer_s = ROCKET_INTERVAL_P1_S
			_fire_rocket_salvo(1)
		else:
			_rocket_timer_s = ROCKET_INTERVAL_P2_S
			_fire_rocket_salvo(2)

	_escort_timer_s -= world_dt
	if _escort_timer_s <= 0.0:
		_escort_timer_s = ESCORT_INTERVAL_S
		escort_summon_requested.emit(global_position + Vector3(-4.5, 3.8, 3.5))

	if phase == 2:
		if lock_on_active:
			lock_on_remaining_s = maxf(0.0, lock_on_remaining_s - world_dt)
			_update_lock_ring_visual()
			if lock_on_remaining_s <= 0.0:
				lock_on_active = false
				lock_on_damage_accum = 0
				_update_lock_ring_visual()
				team_attack_landed.emit(15, self)
		else:
			_barrage_timer_s -= world_dt
			if _barrage_timer_s <= 0.0:
				_barrage_timer_s = BARRAGE_INTERVAL_P2_S
				lock_on_active = true
				lock_on_remaining_s = enemy_def.lock_on_duration_s if enemy_def != null else 2.6
				lock_on_damage_accum = 0
				_update_lock_ring_visual()


func get_body_world_pos() -> Vector3:
	return global_position + Vector3(0.0, 2.3, 0.0)


func get_weakpoint_descriptors() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if left_pod_hp > 0:
		out.append({
			"part_id": "left_pod",
			"world_pos": global_position + Vector3(-2.35, 2.85, 0.4),
			"radius_m": 0.72,
			"radius_px": 24.0,
		})
	if right_pod_hp > 0:
		out.append({
			"part_id": "right_pod",
			"world_pos": global_position + Vector3(2.35, 2.85, 0.4),
			"radius_m": 0.72,
			"radius_px": 24.0,
		})
	if chest_exposed:
		out.append({
			"part_id": "chest_core",
			"world_pos": global_position + Vector3(0.0, 2.2, 1.35),
			"radius_m": 0.75,
			"radius_px": 28.0,
		})
	return out


func intersect_ray_candidates(ray_origin: Vector3, ray_dir: Vector3) -> Array[Dictionary]:
	if not alive:
		return []
	var dir: Vector3 = ray_dir.normalized()
	if dir.length_squared() < 0.001:
		return []
	var out: Array[Dictionary] = []

	for wp: Dictionary in get_weakpoint_descriptors():
		var wp_pos: Vector3 = wp.get("world_pos", get_body_world_pos())
		var wp_r: float = float(wp.get("radius_m", 0.72))
		var d_wp: float = _ray_sphere_dist(ray_origin, dir, wp_pos, wp_r)
		if d_wp >= 0.0:
			out.append({
				"id": "%d_%s" % [entity_uid, str(wp.get("part_id", "weakpoint"))],
				"entity_id": entity_uid,
				"enemy": self,
				"kind": "weakpoint",
				"part_id": str(wp.get("part_id", "weakpoint")),
				"shield_active": false,
				"distance": d_wp,
				"point": ray_origin + dir * d_wp,
			})

	var body_pos: Vector3 = get_body_world_pos()
	var d_body: float = _ray_sphere_dist(ray_origin, dir, body_pos, 1.65)
	if d_body >= 0.0:
		out.append({
			"id": "%d_body" % entity_uid,
			"entity_id": entity_uid,
			"enemy": self,
			"kind": "body",
			"part_id": "body",
			"shield_active": false,
			"distance": d_body,
			"point": ray_origin + dir * d_body,
		})
	return out


func _apply_damage_to_part(damage: int, part_id: String, _is_crit: bool) -> int:
	var dealt: int = mini(hp, damage)
	hp = maxi(0, hp - damage)

	if part_id == "left_pod" and left_pod_hp > 0:
		left_pod_hp = maxi(0, left_pod_hp - damage)
		if left_pod_hp == 0:
			part_destroyed.emit(self, "left_pod")
			if _left_pod_mesh != null:
				_left_pod_mesh.visible = false
	elif part_id == "right_pod" and right_pod_hp > 0:
		right_pod_hp = maxi(0, right_pod_hp - damage)
		if right_pod_hp == 0:
			part_destroyed.emit(self, "right_pod")
			if _right_pod_mesh != null:
				_right_pod_mesh.visible = false

	if phase == 1 and hp > 0 and hp * 2 < max_hp:
		phase = 2
		chest_exposed = true
		_sync_phase_visuals()
		phase_changed.emit(self, 2)

	return dealt


func _on_lock_on_interrupted() -> void:
	_update_lock_ring_visual()


func _fire_rocket_salvo(count: int) -> void:
	for i: int in range(count):
		var offset_x: float = 0.0 if count == 1 else (-2.1 if i == 0 else 2.1)
		var from_pos: Vector3 = global_position + Vector3(offset_x, 2.9, 1.0)
		var target_pos := Vector3(offset_x * 0.25, 2.0, 1.8)
		rocket_launch_requested.emit(from_pos, target_pos, 6.8 if phase == 1 else 7.6)


func _sync_phase_visuals() -> void:
	if _left_pod_mesh != null:
		_left_pod_mesh.visible = alive and left_pod_hp > 0
	if _right_pod_mesh != null:
		_right_pod_mesh.visible = alive and right_pod_hp > 0
	if _chest_door_mesh != null:
		_chest_door_mesh.visible = not chest_exposed
	if _chest_core_mesh != null:
		_chest_core_mesh.visible = chest_exposed and alive
	_update_lock_ring_visual()


func _update_lock_ring_visual() -> void:
	if _lock_ring_mesh == null:
		return
	_lock_ring_mesh.visible = lock_on_active and alive
	if not _lock_ring_mesh.visible:
		return
	var total: float = enemy_def.lock_on_duration_s if enemy_def != null else 2.6
	var ratio: float = clampf(lock_on_remaining_s / maxf(total, 0.01), 0.0, 1.0)
	var ring_scale: float = lerpf(0.35, 2.2, ratio)
	_lock_ring_mesh.scale = Vector3(ring_scale, ring_scale, 1.0)


func _build_visuals() -> void:
	if _chassis_mesh != null:
		return
	var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.06, 0.09, 0.16))
	var trim_mat: Material = _load_shared_material(MAT_METALLIC_TRIM_PATH, Color(0.2, 0.28, 0.4))
	var mag_mat: Material = _load_shared_material(MAT_EMISSIVE_MAGENTA_PATH, Color(0.91, 0.47, 0.98))
	var amber_mat: Material = _load_shared_material(MAT_EMISSIVE_AMBER_PATH, Color(0.98, 0.75, 0.14))

	_chassis_mesh = MeshInstance3D.new()
	_chassis_mesh.name = "BossChassis"
	var chassis_box := BoxMesh.new()
	chassis_box.size = Vector3(3.2, 4.2, 2.1)
	_chassis_mesh.mesh = chassis_box
	_chassis_mesh.position = Vector3(0.0, 2.2, 0.0)
	_chassis_mesh.material_override = hull_mat
	add_child(_chassis_mesh)
	_register_flash_mesh(_chassis_mesh)

	_left_pod_mesh = MeshInstance3D.new()
	_left_pod_mesh.name = "LeftPod"
	var pod_box := BoxMesh.new()
	pod_box.size = Vector3(1.1, 1.1, 1.2)
	_left_pod_mesh.mesh = pod_box
	_left_pod_mesh.position = Vector3(-2.35, 2.85, 0.4)
	_left_pod_mesh.material_override = mag_mat
	add_child(_left_pod_mesh)
	_register_flash_mesh(_left_pod_mesh)

	_right_pod_mesh = MeshInstance3D.new()
	_right_pod_mesh.name = "RightPod"
	_right_pod_mesh.mesh = pod_box
	_right_pod_mesh.position = Vector3(2.35, 2.85, 0.4)
	_right_pod_mesh.material_override = mag_mat
	add_child(_right_pod_mesh)
	_register_flash_mesh(_right_pod_mesh)

	_chest_door_mesh = MeshInstance3D.new()
	_chest_door_mesh.name = "ChestArmor"
	var door_box := BoxMesh.new()
	door_box.size = Vector3(1.5, 1.4, 0.35)
	_chest_door_mesh.mesh = door_box
	_chest_door_mesh.position = Vector3(0.0, 2.2, 1.1)
	_chest_door_mesh.material_override = trim_mat
	add_child(_chest_door_mesh)
	_register_flash_mesh(_chest_door_mesh)

	_chest_core_mesh = MeshInstance3D.new()
	_chest_core_mesh.name = "ChestCore"
	var core_sphere := SphereMesh.new()
	core_sphere.radius = 0.65
	core_sphere.height = 1.3
	core_sphere.radial_segments = 10
	core_sphere.rings = 5
	_chest_core_mesh.mesh = core_sphere
	_chest_core_mesh.position = Vector3(0.0, 2.2, 0.95)
	_chest_core_mesh.material_override = amber_mat
	_chest_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_chest_core_mesh.visible = false
	add_child(_chest_core_mesh)

	_lock_ring_mesh = MeshInstance3D.new()
	_lock_ring_mesh.name = "BossLockRing"
	_lock_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var torus := TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.1
	torus.rings = 18
	torus.ring_segments = 6
	_lock_ring_mesh.mesh = torus
	_lock_ring_mesh.position = Vector3(0.0, 2.2, 1.35)
	_lock_ring_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	var lmat := StandardMaterial3D.new()
	lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lmat.albedo_color = Color(1.0, 0.14, 0.24, 1.0)
	_lock_ring_mesh.material_override = lmat
	_lock_ring_mesh.visible = false
	add_child(_lock_ring_mesh)

	_create_hitbox("BodyHitbox", 2.2, Vector3(0.0, 2.3, 0.0), "body", "body")
	_create_hitbox("LeftPodWP", 0.72, Vector3(-2.35, 2.85, 0.4), "weakpoint", "left_pod")
	_create_hitbox("RightPodWP", 0.72, Vector3(2.35, 2.85, 0.4), "weakpoint", "right_pod")
	_create_hitbox("ChestCoreWP", 0.78, Vector3(0.0, 2.2, 0.95), "weakpoint", "chest_core")
