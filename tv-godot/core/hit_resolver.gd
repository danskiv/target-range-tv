class_name HitResolver
extends RefCounted
## Pure and 3D raycast hit resolution with spread, weakpoints, Aegis shields, pierce, and cover.


static func compute_hit_damage(base_damage: int, is_weakpoint: bool, weakpoint_mult: float) -> int:
	if base_damage <= 0:
		return 0
	if is_weakpoint:
		return maxi(1, int(round(float(base_damage) * weakpoint_mult)))
	return base_damage


static func compute_pellet_aims(
	aim_norm: Vector2,
	pellet_count: int,
	spread_deg: float,
	fov_deg: float = 60.0,
	aspect: float = 16.0 / 9.0,
	rng: RandomNumberGenerator = null
) -> Array[Vector2]:
	var aims: Array[Vector2] = []
	var count: int = maxi(pellet_count, 1)
	if count == 1 and spread_deg <= 0.0:
		aims.append(Vector2(clampf(aim_norm.x, 0.0, 1.0), clampf(aim_norm.y, 0.0, 1.0)))
		return aims
	var local_rng: RandomNumberGenerator = rng
	if local_rng == null:
		local_rng = RandomNumberGenerator.new()
		local_rng.randomize()
	var half_fov_rad: float = deg_to_rad(maxf(fov_deg, 1.0) * 0.5)
	var tan_half_y: float = tan(half_fov_rad)
	var tan_half_x: float = tan_half_y * maxf(aspect, 0.1)
	var max_rad: float = deg_to_rad(maxf(spread_deg, 0.0))
	for i: int in range(count):
		var offset := Vector2.ZERO
		if spread_deg > 0.0:
			var angle: float = (
				(TAU * float(i) / float(count)) if count > 1 else local_rng.randf_range(0.0, TAU)
			)
			if count > 1:
				angle += local_rng.randf_range(-0.25, 0.25)
			var radius_rad: float = sqrt(local_rng.randf()) * max_rad
			var dx_norm: float = (tan(radius_rad) * cos(angle)) / (2.0 * tan_half_x)
			var dy_norm: float = (tan(radius_rad) * sin(angle)) / (2.0 * tan_half_y)
			offset = Vector2(dx_norm, dy_norm)
		var p := Vector2(
			clampf(aim_norm.x + offset.x, 0.0, 1.0),
			clampf(aim_norm.y + offset.y, 0.0, 1.0)
		)
		aims.append(p)
	return aims


static func is_within_screen_radius(
	aim_px: Vector2,
	target_px: Vector2,
	target_radius_px: float,
	weapon_radius_px: float
) -> bool:
	return aim_px.distance_to(target_px) <= maxf(0.0, target_radius_px + weapon_radius_px)


static func resolve_hit_chain(
	candidates: Array[Dictionary],
	weapon_params: Dictionary
) -> Dictionary:
	var sorted_cands: Array[Dictionary] = candidates.duplicate()
	sorted_cands.sort_custom(_sort_by_distance)

	var base_damage: int = int(weapon_params.get("damage", 40))
	var wp_mult: float = float(weapon_params.get("weakpoint_mult", 1.5))
	var pierce_count: int = maxi(1, int(weapon_params.get("pierce_count", 1)))
	var pierces_shield: bool = bool(weapon_params.get("pierces_shield", false))
	var staggers_shield: bool = bool(weapon_params.get("staggers_shield", false))

	var hits: Array[Dictionary] = []
	var staggered_shields: Array = []
	var hit_entities: Dictionary = {}
	var blocked_by_cover: bool = false
	var blocked_by_shield: bool = false
	var total_damage: int = 0

	for cand: Dictionary in sorted_cands:
		var kind: String = str(cand.get("kind", "body"))
		if kind == "cover":
			blocked_by_cover = true
			break
		if kind == "shield":
			if bool(cand.get("shield_active", true)):
				var shield_eid: Variant = cand.get("entity_id", cand.get("id"))
				if staggers_shield and shield_eid != null:
					staggered_shields.append(shield_eid)
				if not pierces_shield:
					blocked_by_shield = true
					break
			continue

		var eid: Variant = cand.get("entity_id", cand.get("id"))
		if eid != null and hit_entities.has(eid):
			continue
		var is_crit: bool = (kind == "weakpoint")
		var dmg: int = compute_hit_damage(base_damage, is_crit, wp_mult)
		total_damage += dmg
		hits.append({
			"id": cand.get("id"),
			"entity_id": eid,
			"kind": kind,
			"is_crit": is_crit,
			"damage": dmg,
			"distance": float(cand.get("distance", 0.0)),
			"point": cand.get("point", Vector3.ZERO),
		})
		if eid != null:
			hit_entities[eid] = true
		if hits.size() >= pierce_count:
			break

	return {
		"hits": hits,
		"blocked_by_cover": blocked_by_cover,
		"blocked_by_shield": blocked_by_shield,
		"staggered_shields": staggered_shields,
		"total_damage": total_damage,
	}


static func resolve_screen_space_targets(
	aim_norm: Vector2,
	viewport_size: Vector2,
	targets: Array[Dictionary],
	weapon_params: Dictionary
) -> Dictionary:
	var aim_px := Vector2(aim_norm.x * viewport_size.x, aim_norm.y * viewport_size.y)
	var weapon_radius: float = float(weapon_params.get("hit_radius_px", 16.0))
	var candidates: Array[Dictionary] = []
	for target: Dictionary in targets:
		var pos_px: Vector2 = target.get("screen_pos", Vector2.ZERO)
		var target_radius: float = float(target.get("radius_px", 24.0))
		if is_within_screen_radius(aim_px, pos_px, target_radius, weapon_radius):
			candidates.append(target)
	return resolve_hit_chain(candidates, weapon_params)


static func raycast_3d_chain(
	space_state: PhysicsDirectSpaceState3D,
	camera: Camera3D,
	aim_norm: Vector2,
	weapon_params: Dictionary,
	collision_mask: int = 0xFFFFFFFF,
	max_distance: float = 120.0
) -> Dictionary:
	if space_state == null or camera == null:
		return resolve_hit_chain([], weapon_params)
	var vp: Viewport = camera.get_viewport()
	var vp_size: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280.0, 720.0)
	var screen_pos := Vector2(aim_norm.x * vp_size.x, aim_norm.y * vp_size.y)
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var dir: Vector3 = camera.project_ray_normal(screen_pos)
	var excluded: Array[RID] = []
	var candidates: Array[Dictionary] = []

	for _step: int in range(8):
		var query := PhysicsRayQueryParameters3D.create(
			origin,
			origin + dir * max_distance,
			collision_mask,
			excluded
		)
		query.collide_with_areas = true
		query.collide_with_bodies = true
		var result: Dictionary = space_state.intersect_ray(query)
		if result.is_empty():
			break
		var collider: Object = result.get("collider")
		var rid: RID = result.get("rid", RID())
		if rid.is_valid():
			excluded.append(rid)
		var hit_pos: Vector3 = result.get("position", origin)
		var cand: Dictionary = _collider_to_candidate(collider, origin.distance_to(hit_pos), hit_pos)
		candidates.append(cand)
		if cand.get("kind") == "cover":
			break

	return resolve_hit_chain(candidates, weapon_params)


static func _collider_to_candidate(
	collider: Object,
	distance: float,
	point: Vector3
) -> Dictionary:
	var kind: String = "body"
	var eid: Variant = collider
	var shield_active: bool = true
	if collider is Node:
		var node: Node = collider as Node
		if node.is_in_group("cover") or node.has_meta("is_cover"):
			kind = "cover"
		elif node.is_in_group("shield") or node.has_meta("is_shield"):
			kind = "shield"
			shield_active = bool(node.get_meta("shield_active", true))
		elif node.is_in_group("weakpoint") or node.has_meta("is_weakpoint"):
			kind = "weakpoint"
		if node.has_meta("entity_id"):
			eid = node.get_meta("entity_id")
		elif node.get_parent() != null and (kind == "weakpoint" or kind == "shield"):
			eid = node.get_parent()
	return {
		"id": collider,
		"entity_id": eid,
		"kind": kind,
		"shield_active": shield_active,
		"distance": distance,
		"point": point,
	}


static func _sort_by_distance(a: Dictionary, b: Dictionary) -> bool:
	return float(a.get("distance", 0.0)) < float(b.get("distance", 0.0))
