class_name BlitzHitHelper
extends RefCounted
## Shared deterministic 3D ray-sphere & screen-space hit helper for Party Blitz mini-games.


static func build_shot_rays(
	weapon_id: String,
	norm_pos: Vector2,
	ray_origin: Vector3,
	ray_dir: Vector3,
	camera: Camera3D,
	rng: RandomNumberGenerator = null
) -> Dictionary:
	var weapon: Dictionary = GameManager.get_weapon_stats(weapon_id)
	var pellets: int = maxi(1, int(weapon.get("pellets", 1)))
	var spread_deg: float = float(weapon.get("spread_deg", 0.0))
	var hit_radius_px: float = float(weapon.get("hit_radius_px", 18.0))
	var pierce_count: int = maxi(1, int(weapon.get("pierce_count", 1)))

	var clamped_norm := Vector2(clampf(norm_pos.x, 0.0, 1.0), clampf(norm_pos.y, 0.0, 1.0))
	var aims: Array[Vector2] = HitResolver.compute_pellet_aims(
		clamped_norm,
		pellets,
		spread_deg,
		55.0,
		16.0 / 9.0,
		rng
	)

	var rays: Array[Dictionary] = []
	var has_cam: bool = camera != null and camera.is_inside_tree() and camera.get_viewport() != null
	if has_cam and ray_dir.length_squared() < 0.0001:
		var vp_size: Vector2 = camera.get_viewport().get_visible_rect().size
		for aim: Vector2 in aims:
			var px := Vector2(aim.x * vp_size.x, aim.y * vp_size.y)
			rays.append({
				"aim_norm": aim,
				"origin": camera.project_ray_origin(px),
				"dir": camera.project_ray_normal(px).normalized(),
			})
	else:
		var base_dir: Vector3 = (
			ray_dir.normalized() if ray_dir.length_squared() > 0.0001 else Vector3.FORWARD
		)
		for aim: Vector2 in aims:
			var offset: Vector2 = aim - clamped_norm
			var dir: Vector3 = (
				base_dir + Vector3(offset.x * 1.4, -offset.y * 0.9, 0.0)
			).normalized()
			rays.append({
				"aim_norm": aim,
				"origin": ray_origin,
				"dir": dir,
			})

	return {
		"weapon": weapon,
		"rays": rays,
		"hit_radius_px": hit_radius_px,
		"pierce_count": pierce_count,
	}


static func find_hit_targets(
	shot_info: Dictionary,
	targets: Array[Dictionary],
	camera: Camera3D,
	single_target_per_shot: bool = false
) -> Array[Dictionary]:
	var rays: Array = shot_info.get("rays", [])
	var weapon_radius_px: float = float(shot_info.get("hit_radius_px", 18.0))
	var pierce_count: int = 1 if single_target_per_shot else int(shot_info.get("pierce_count", 1))
	var has_cam: bool = (
		camera != null and camera.is_inside_tree() and camera.get_viewport() != null
	)
	var vp_size: Vector2 = (
		camera.get_viewport().get_visible_rect().size if has_cam else Vector2(1280.0, 720.0)
	)

	var hits_by_id: Dictionary = {}
	for ray_var: Variant in rays:
		var ray: Dictionary = ray_var
		var origin: Vector3 = ray["origin"]
		var dir: Vector3 = ray["dir"]
		var aim_norm: Vector2 = ray["aim_norm"]
		var aim_px := Vector2(aim_norm.x * vp_size.x, aim_norm.y * vp_size.y)

		var ray_cands: Array[Dictionary] = []
		for tgt: Dictionary in targets:
			var pos: Vector3 = tgt.get("pos", Vector3.ZERO)
			var rad: float = float(tgt.get("radius", 0.9))
			var rs: Dictionary = ray_sphere_distance(origin, dir, pos)
			var t_dist: float = float(rs["t"])
			if t_dist < 0.0:
				continue
			var hit_3d: bool = float(rs["dist"]) <= rad
			var hit_2d: bool = false
			if not hit_3d and has_cam and not camera.is_position_behind(pos):
				var tgt_px: Vector2 = camera.unproject_position(pos)
				var tgt_rad_px: float = float(tgt.get("screen_radius_px", 36.0))
				hit_2d = HitResolver.is_within_screen_radius(
					aim_px,
					tgt_px,
					tgt_rad_px,
					weapon_radius_px
				)
			if hit_3d or hit_2d:
				ray_cands.append({
					"id": tgt["id"],
					"distance": t_dist,
					"pos": pos,
					"ref": tgt.get("ref"),
				})

		ray_cands.sort_custom(_sort_by_dist)
		var taken: int = 0
		for cand: Dictionary in ray_cands:
			var tid: Variant = cand["id"]
			if not hits_by_id.has(tid):
				hits_by_id[tid] = cand
			taken += 1
			if taken >= pierce_count:
				break

	var out: Array[Dictionary] = []
	for item: Variant in hits_by_id.values():
		out.append(item as Dictionary)
	out.sort_custom(_sort_by_dist)
	if out.size() > pierce_count:
		out.resize(pierce_count)
	return out


static func ray_sphere_distance(
	ray_origin: Vector3,
	ray_dir: Vector3,
	center: Vector3
) -> Dictionary:
	var dir_n: Vector3 = ray_dir.normalized()
	var to_center: Vector3 = center - ray_origin
	var t: float = to_center.dot(dir_n)
	if t < 0.0:
		return {"t": t, "dist": ray_origin.distance_to(center)}
	var closest: Vector3 = ray_origin + dir_n * t
	return {"t": t, "dist": closest.distance_to(center)}


static func make_neon_material(color: Color, emission_energy: float = 1.6) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = emission_energy
	mat.roughness = 0.25
	mat.metallic = 0.15
	return mat


static func _sort_by_dist(a: Dictionary, b: Dictionary) -> bool:
	return float(a.get("distance", 0.0)) < float(b.get("distance", 0.0))
