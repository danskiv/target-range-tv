class_name ValkyrieMech
extends EnemyBase
## Stage 1 Boss: DREAD NECRO-LORD (Skeleton_Mage.glb 2.2x, 1400 HP base).
## 2 phases (<50%), 2 orbiting Rune Orbs + exposed Soul Core (2.0x), Fireballs, Wasp escorts.

signal phase_changed(boss: ValkyrieMech, new_phase: int)
signal part_destroyed(boss: ValkyrieMech, part_id: String)
signal rocket_launch_requested(from_pos: Vector3, target_pos: Vector3, speed_mps: float)
signal escort_summon_requested(spawn_pos: Vector3)

const DEFAULT_DEF_PATH: String = "res://entities/defs/valkyrie_mech.tres"
const MAGE_GLB_PATH: String = "res://assets/models/skeletons/Skeleton_Mage.glb"
const ANIM_TAUNT: String = "Taunt"
const ANIM_IDLE: String = "Idle"
const ANIM_SHOOT: String = "Spellcast_Shoot"
const ANIM_SUMMON: String = "Spellcast_Summon"
const ANIM_DEATH: String = "Death_C_Skeletons"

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
var _cast_anim_timer_s: float = 1.4

var _left_orb_root: Node3D = null
var _right_orb_root: Node3D = null
var _crown_root: Node3D = null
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
	_cast_anim_timer_s = 1.4
	lock_on_active = false
	lock_on_remaining_s = 0.0
	lock_on_damage_accum = 0
	play_anim(ANIM_TAUNT, false)
	_sync_phase_visuals()


func _on_tick_world(world_dt: float) -> void:
	var spd: float = enemy_def.move_speed if enemy_def != null else 1.8
	position.x = spawn_origin.x + sin(age_world_s * spd * 0.55) * 3.2

	if _cast_anim_timer_s > 0.0:
		_cast_anim_timer_s = maxf(0.0, _cast_anim_timer_s - world_dt)
		if _cast_anim_timer_s <= 0.0:
			play_anim(ANIM_IDLE, true)

	_animate_arcane_parts(world_dt)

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
		_cast_anim_timer_s = 1.15
		play_anim(ANIM_SUMMON, false)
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
			if _left_orb_root != null:
				_left_orb_root.visible = false
	elif part_id == "right_pod" and right_pod_hp > 0:
		right_pod_hp = maxi(0, right_pod_hp - damage)
		if right_pod_hp == 0:
			part_destroyed.emit(self, "right_pod")
			if _right_orb_root != null:
				_right_orb_root.visible = false

	if phase == 1 and hp > 0 and hp * 2 < max_hp:
		phase = 2
		chest_exposed = true
		_sync_phase_visuals()
		phase_changed.emit(self, 2)

	return dealt


func _on_killed(_killer_id: String) -> void:
	play_anim(ANIM_DEATH, false)
	_sync_phase_visuals()


func _on_lock_on_interrupted() -> void:
	_update_lock_ring_visual()


func _fire_rocket_salvo(count: int) -> void:
	_cast_anim_timer_s = 1.05
	play_anim(ANIM_SHOOT, false)
	for i: int in range(count):
		var offset_x: float = 0.0 if count == 1 else (-2.1 if i == 0 else 2.1)
		var from_pos: Vector3 = global_position + Vector3(offset_x, 2.9, 1.0)
		var target_pos := Vector3(offset_x * 0.25, 2.0, 1.8)
		rocket_launch_requested.emit(from_pos, target_pos, 6.8 if phase == 1 else 7.6)


func _animate_arcane_parts(world_dt: float) -> void:
	var bob: float = sin(age_world_s * 3.2) * 0.18
	if _left_orb_root != null and _left_orb_root.visible:
		_left_orb_root.position.y = 2.85 + bob
		_left_orb_root.rotate_y(world_dt * 2.6)
	if _right_orb_root != null and _right_orb_root.visible:
		_right_orb_root.position.y = 2.85 - bob
		_right_orb_root.rotate_y(-world_dt * 2.6)
	if _crown_root != null:
		_crown_root.position.y = 5.45 + bob * 0.6
		_crown_root.rotate_y(world_dt * 1.8)


func _sync_phase_visuals() -> void:
	if _left_orb_root != null:
		_left_orb_root.visible = alive and left_pod_hp > 0
	if _right_orb_root != null:
		_right_orb_root.visible = alive and right_pod_hp > 0
	if _chest_door_mesh != null:
		_chest_door_mesh.visible = alive and not chest_exposed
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
	if _model_root != null or _left_orb_root != null:
		return
	var mage: Node3D = _load_glb_model(
		MAGE_GLB_PATH,
		Vector3(2.2, 2.2, 2.2),
		Vector3.ZERO,
		Vector3.ZERO,
		true
	)
	if mage != null:
		play_anim(ANIM_TAUNT, false)
	else:
		var hull_mat: Material = _load_shared_material(MAT_DARK_HULL_PATH, Color(0.1, 0.08, 0.18))
		var chassis := MeshInstance3D.new()
		chassis.name = "FallbackNecroLord"
		var chassis_box := BoxMesh.new()
		chassis_box.size = Vector3(2.8, 4.4, 2.0)
		chassis.mesh = chassis_box
		chassis.position = Vector3(0.0, 2.2, 0.0)
		chassis.material_override = hull_mat
		add_child(chassis)
		_register_flash_mesh(chassis)

	var mag_mat: Material = _load_shared_material(MAT_EMISSIVE_MAGENTA_PATH, Color(0.75, 0.25, 0.98))
	var amber_mat: Material = _load_shared_material(MAT_EMISSIVE_AMBER_PATH, Color(0.98, 0.75, 0.14))

	_left_orb_root = _build_rune_orb("LeftRuneOrb", Vector3(-2.35, 2.85, 0.4), mag_mat)
	_right_orb_root = _build_rune_orb("RightRuneOrb", Vector3(2.35, 2.85, 0.4), mag_mat)

	_crown_root = Node3D.new()
	_crown_root.name = "PurpleFireCrown"
	_crown_root.position = Vector3(0.0, 5.45, 0.0)
	var crown_ring := MeshInstance3D.new()
	var c_torus := TorusMesh.new()
	c_torus.inner_radius = 0.78
	c_torus.outer_radius = 0.96
	c_torus.rings = 14
	c_torus.ring_segments = 6
	crown_ring.mesh = c_torus
	crown_ring.material_override = mag_mat
	crown_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_crown_root.add_child(crown_ring)
	for i: int in range(6):
		var ang: float = TAU * float(i) / 6.0
		var spike := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.03
		cone.bottom_radius = 0.18
		cone.height = 0.55
		spike.mesh = cone
		spike.position = Vector3(cos(ang) * 0.86, 0.25, sin(ang) * 0.86)
		spike.material_override = mag_mat
		spike.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_crown_root.add_child(spike)
	add_child(_crown_root)

	_chest_door_mesh = MeshInstance3D.new()
	_chest_door_mesh.name = "BoneWardArmor"
	var door_box := BoxMesh.new()
	door_box.size = Vector3(1.35, 1.25, 0.24)
	_chest_door_mesh.mesh = door_box
	_chest_door_mesh.position = Vector3(0.0, 2.2, 1.1)
	var ward_mat := StandardMaterial3D.new()
	ward_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ward_mat.albedo_color = Color(0.45, 0.14, 0.72, 0.55)
	ward_mat.emission_enabled = true
	ward_mat.emission = Color(0.58, 0.22, 0.92, 1.0)
	ward_mat.emission_energy_multiplier = 1.4
	_chest_door_mesh.material_override = ward_mat
	_chest_door_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_chest_door_mesh)

	_chest_core_mesh = MeshInstance3D.new()
	_chest_core_mesh.name = "SkullSoulCore"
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


func _build_rune_orb(orb_name: String, pos: Vector3, mat: Material) -> Node3D:
	var root_n := Node3D.new()
	root_n.name = orb_name
	root_n.position = pos

	var orb := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.56
	sph.height = 1.12
	sph.radial_segments = 10
	sph.rings = 5
	orb.mesh = sph
	orb.material_override = mat
	orb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root_n.add_child(orb)
	_register_flash_mesh(orb)

	var ring := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = 0.72
	tor.outer_radius = 0.84
	tor.rings = 14
	tor.ring_segments = 6
	ring.mesh = tor
	ring.rotation_degrees = Vector3(65.0, 0.0, 0.0)
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root_n.add_child(ring)

	add_child(root_n)
	return root_n
