class_name WeaponController
extends RefCounted
## Weapon `.tres` loader, GameManager registry sync, spread ray generator, and ammo helper.

const WEAPON_PATHS: Array[String] = [
	"res://weapons/defs/pulse_pistol.tres",
	"res://weapons/defs/scatter_shotgun.tres",
	"res://weapons/defs/vector_smg.tres",
	"res://weapons/defs/rail_sniper.tres",
]

var _defs: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()
	load_weapons()


func load_weapons() -> void:
	_defs.clear()
	for path: String in WEAPON_PATHS:
		var res: Resource = ResourceLoader.load(path)
		if res is WeaponDef:
			var wdef: WeaponDef = res as WeaponDef
			_defs[wdef.weapon_id] = wdef


func register_to_game_manager(gm: Node) -> void:
	if gm == null or not gm.has_method("register_weapon_def"):
		return
	for wid: String in _defs.keys():
		var wdef: WeaponDef = _defs[wid] as WeaponDef
		gm.call("register_weapon_def", wid, wdef.to_game_manager_dict())


func get_weapon(weapon_id: String) -> WeaponDef:
	if _defs.has(weapon_id):
		return _defs[weapon_id] as WeaponDef
	if _defs.has("pistol"):
		return _defs["pistol"] as WeaponDef
	return WeaponDef.new()


func has_weapon(weapon_id: String) -> bool:
	return _defs.has(weapon_id)


func get_all_weapons() -> Array[WeaponDef]:
	var out: Array[WeaponDef] = []
	for wid: String in ["pistol", "shotgun", "smg", "rail"]:
		if _defs.has(wid):
			out.append(_defs[wid] as WeaponDef)
	return out


func get_cooldown_sec(weapon_id: String) -> float:
	return get_weapon(weapon_id).get_cooldown_sec()


func is_fire_ready(cooldown_remaining_s: float) -> bool:
	return cooldown_remaining_s <= 0.0001


func evaluate_fire_cooldown(weapon_id: String, elapsed_since_shot_s: float) -> bool:
	return elapsed_since_shot_s >= get_cooldown_sec(weapon_id)


func compute_pellet_aims(
	weapon_id: String,
	aim_norm: Vector2,
	fov_deg: float = 55.0,
	aspect: float = 16.0 / 9.0,
	rng_override: RandomNumberGenerator = null
) -> Array[Vector2]:
	var wdef: WeaponDef = get_weapon(weapon_id)
	var use_rng: RandomNumberGenerator = rng_override if rng_override != null else _rng
	return HitResolver.compute_pellet_aims(
		aim_norm,
		wdef.pellets,
		wdef.spread_deg,
		fov_deg,
		aspect,
		use_rng
	)


func generate_pellet_rays(
	weapon_id: String,
	aim_norm: Vector2,
	camera: Camera3D = null,
	fallback_origin: Vector3 = Vector3(0.0, 2.2, 2.5),
	fallback_dir: Vector3 = Vector3(0.0, 0.0, -1.0),
	fov_deg: float = 55.0,
	aspect: float = 16.0 / 9.0,
	rng_override: RandomNumberGenerator = null
) -> Array[Dictionary]:
	var aims: Array[Vector2] = compute_pellet_aims(
		weapon_id, aim_norm, fov_deg, aspect, rng_override
	)
	var rays: Array[Dictionary] = []
	var can_project: bool = (
		camera != null
		and camera.is_inside_tree()
		and camera.get_viewport() != null
	)
	var vp_size: Vector2 = Vector2(1280.0, 720.0)
	if can_project:
		vp_size = camera.get_viewport().get_visible_rect().size

	var half_fov_rad: float = deg_to_rad(maxf(fov_deg, 1.0) * 0.5)
	var tan_y: float = tan(half_fov_rad)
	var tan_x: float = tan_y * maxf(aspect, 0.1)
	var base_dir: Vector3 = fallback_dir.normalized()
	if base_dir.length_squared() < 0.001:
		base_dir = Vector3(0.0, 0.0, -1.0)

	for p_norm: Vector2 in aims:
		var origin: Vector3 = fallback_origin
		var dir: Vector3 = base_dir
		if can_project:
			var screen_pos := Vector2(p_norm.x * vp_size.x, p_norm.y * vp_size.y)
			origin = camera.project_ray_origin(screen_pos)
			dir = camera.project_ray_normal(screen_pos).normalized()
		elif aims.size() > 1 or get_weapon(weapon_id).spread_deg > 0.0:
			var delta_norm: Vector2 = p_norm - aim_norm
			var right_vec: Vector3 = base_dir.cross(Vector3.UP).normalized()
			if right_vec.length_squared() < 0.001:
				right_vec = Vector3.RIGHT
			var up_vec: Vector3 = right_vec.cross(base_dir).normalized()
			dir = (
				base_dir
				+ right_vec * (delta_norm.x * 2.0 * tan_x)
				- up_vec * (delta_norm.y * 2.0 * tan_y)
			).normalized()
		rays.append({
			"aim_norm": p_norm,
			"origin": origin,
			"direction": dir,
		})
	return rays


func get_hit_resolver_params(weapon_id: String) -> Dictionary:
	return get_weapon(weapon_id).to_game_manager_dict()


func can_slot_fire(slot: PlayerSlot) -> bool:
	if slot == null:
		return false
	if slot.reloading or slot.fire_cooldown > 0.0:
		return false
	return slot.ammo > 0


func start_slot_reload(slot: PlayerSlot) -> bool:
	if slot == null or slot.reloading or slot.ammo >= slot.max_ammo:
		return false
	var wdef: WeaponDef = get_weapon(slot.weapon_id)
	slot.reloading = true
	slot.is_firing = false
	slot.reload_remaining = wdef.reload_time_s
	return true


func tick_slot_reload(slot: PlayerSlot, real_dt: float) -> bool:
	if slot == null or not slot.reloading:
		return false
	slot.reload_remaining -= maxf(real_dt, 0.0)
	if slot.reload_remaining <= 0.0:
		slot.reloading = false
		slot.reload_remaining = 0.0
		slot.ammo = slot.max_ammo
		return true
	return false


func equip_weapon_on_slot(slot: PlayerSlot, weapon_id: String) -> bool:
	if slot == null or not has_weapon(weapon_id):
		return false
	var wdef: WeaponDef = get_weapon(weapon_id)
	slot.weapon_id = wdef.weapon_id
	slot.max_ammo = wdef.mag_size
	slot.ammo = wdef.mag_size
	slot.reloading = false
	slot.reload_remaining = 0.0
	slot.fire_cooldown = 0.0
	slot.is_firing = false
	return true
