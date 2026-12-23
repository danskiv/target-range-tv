class_name PodiumAwardResolver
extends RefCounted
## Computes deterministic Party Blitz rankings (1..4) and awards 6 unique telemetry titles.

const TITLE_APEX_MARKSMAN: String = "APEX MARKSMAN"
const TITLE_DEADEYE: String = "DEADEYE"
const TITLE_TRIGGER_HAPPY: String = "TRIGGER HAPPY"
const TITLE_SPEED_DEMON: String = "SPEED DEMON"
const TITLE_MISSILE_BUSTER: String = "MISSILE BUSTER"
const TITLE_PACIFIST: String = "PACIFIST"

const DEADEYE_MIN_ACCURACY_PCT: int = 75
const DEADEYE_MIN_SHOTS: int = 10
const UNSET_REACTION_MS: int = 999999

const TITLE_DESCRIPTIONS: Dictionary = {
	TITLE_APEX_MARKSMAN: "#1 Overall Score",
	TITLE_DEADEYE: "Highest Accuracy (>=75%, 10+ Shots)",
	TITLE_TRIGGER_HAPPY: "Most Shots Fired",
	TITLE_SPEED_DEMON: "Fastest Quick Draw Reaction",
	TITLE_MISSILE_BUSTER: "Most Missiles Intercepted",
	TITLE_PACIFIST: "Lowest Target Hits",
}


static func resolve(telemetry: Array[Dictionary]) -> Dictionary:
	if telemetry.is_empty():
		return {
			"standings": [],
			"title_winners": _empty_title_winners(),
			"winner_id": "",
			"winner_score": 0,
			"winner_accuracy_pct": 0,
		}

	var normalized: Array[Dictionary] = []
	for raw: Dictionary in telemetry:
		normalized.append(_normalize_entry(raw))

	normalized.sort_custom(_compare_entries)

	for i: int in range(normalized.size()):
		normalized[i]["rank"] = i + 1

	var title_winners: Dictionary = _compute_title_winners(normalized)
	_assign_unique_titles(normalized, title_winners)

	var winner: Dictionary = normalized[0]
	return {
		"standings": normalized,
		"title_winners": title_winners,
		"winner_id": str(winner["player_id"]),
		"winner_score": int(winner["score"]),
		"winner_accuracy_pct": int(winner["accuracy_pct"]),
	}


static func _normalize_entry(raw: Dictionary) -> Dictionary:
	var pid: String = str(raw.get("player_id", "P1"))
	var score: int = maxi(0, int(raw.get("score", 0)))
	var shots_fired: int = maxi(0, int(raw.get("shots_fired", 0)))
	var shots_hit: int = maxi(0, int(raw.get("shots_hit", 0)))
	var acc_pct: int = 0
	if shots_fired > 0:
		acc_pct = clampi(int(round(float(shots_hit) * 100.0 / float(shots_fired))), 0, 100)
	else:
		acc_pct = clampi(int(raw.get("accuracy_pct", 0)), 0, 100)
	var reaction_ms: int = maxi(0, int(raw.get("best_reaction_ms", 0)))
	var missiles: int = maxi(0, int(raw.get("missiles_destroyed", 0)))
	var default_hex: String = str(PlayerSlot.PALETTE.get(pid, "#22D3EE"))
	return {
		"rank": 1,
		"player_id": pid,
		"name": str(raw.get("name", pid)),
		"color_hex": str(raw.get("color_hex", default_hex)),
		"score": score,
		"shots_fired": shots_fired,
		"shots_hit": shots_hit,
		"accuracy_pct": acc_pct,
		"best_reaction_ms": reaction_ms,
		"missiles_destroyed": missiles,
		"title": "",
		"title_desc": "",
	}


static func _compare_entries(a: Dictionary, b: Dictionary) -> bool:
	var sa: int = int(a["score"])
	var sb: int = int(b["score"])
	if sa != sb:
		return sa > sb

	var aa: int = int(a["accuracy_pct"])
	var ab: int = int(b["accuracy_pct"])
	if aa != ab:
		return aa > ab

	var ra: int = int(a["best_reaction_ms"])
	var rb: int = int(b["best_reaction_ms"])
	var cmp_ra: int = ra if ra > 0 else UNSET_REACTION_MS
	var cmp_rb: int = rb if rb > 0 else UNSET_REACTION_MS
	if cmp_ra != cmp_rb:
		return cmp_ra < cmp_rb

	return str(a["player_id"]) < str(b["player_id"])


static func _empty_title_winners() -> Dictionary:
	return {
		TITLE_APEX_MARKSMAN: "",
		TITLE_DEADEYE: "",
		TITLE_TRIGGER_HAPPY: "",
		TITLE_SPEED_DEMON: "",
		TITLE_MISSILE_BUSTER: "",
		TITLE_PACIFIST: "",
	}


static func _compute_title_winners(standings: Array[Dictionary]) -> Dictionary:
	var winners: Dictionary = _empty_title_winners()
	if standings.is_empty():
		return winners

	winners[TITLE_APEX_MARKSMAN] = str(standings[0]["player_id"])

	var best_deadeye: Dictionary = _pick_best_deadeye(standings, {})
	if not best_deadeye.is_empty():
		winners[TITLE_DEADEYE] = str(best_deadeye["player_id"])

	var best_trigger: Dictionary = _pick_best_trigger_happy(standings, {})
	if not best_trigger.is_empty():
		winners[TITLE_TRIGGER_HAPPY] = str(best_trigger["player_id"])

	var best_speed: Dictionary = _pick_best_speed_demon(standings, {})
	if not best_speed.is_empty():
		winners[TITLE_SPEED_DEMON] = str(best_speed["player_id"])

	var best_missile: Dictionary = _pick_best_missile_buster(standings, {})
	if not best_missile.is_empty():
		winners[TITLE_MISSILE_BUSTER] = str(best_missile["player_id"])

	var best_pacifist: Dictionary = _pick_pacifist(standings, {})
	if not best_pacifist.is_empty():
		winners[TITLE_PACIFIST] = str(best_pacifist["player_id"])

	return winners


static func _assign_unique_titles(
	standings: Array[Dictionary],
	title_winners: Dictionary
) -> void:
	var assigned: Dictionary = {}
	var used_titles: Dictionary = {}

	# 1. Rank #1 gets APEX MARKSMAN (unless solo 0-score 0-hit pacifist edge case)
	var first: Dictionary = standings[0]
	var first_pid: String = str(first["player_id"])
	if standings.size() == 1 and int(first["score"]) == 0 and int(first["shots_hit"]) == 0:
		_grant_title(first, TITLE_PACIFIST, assigned, used_titles)
		return
	_grant_title(first, TITLE_APEX_MARKSMAN, assigned, used_titles)

	# 2. Zero-hit unassigned players take PACIFIST first so they never steal TRIGGER HAPPY
	var zero_hit_cand: Dictionary = _pick_zero_hit_pacifist(standings, assigned)
	if not zero_hit_cand.is_empty():
		_grant_title(zero_hit_cand, TITLE_PACIFIST, assigned, used_titles)

	# 3. DEADEYE (>= 75% accuracy, >= 10 shots)
	var deadeye_cand: Dictionary = _pick_best_deadeye(standings, assigned)
	if not deadeye_cand.is_empty():
		_grant_title(deadeye_cand, TITLE_DEADEYE, assigned, used_titles)

	# 4. SPEED DEMON (fastest Quick Draw ms)
	var speed_cand: Dictionary = _pick_best_speed_demon(standings, assigned)
	if not speed_cand.is_empty():
		_grant_title(speed_cand, TITLE_SPEED_DEMON, assigned, used_titles)

	# 5. MISSILE BUSTER (most missiles destroyed)
	var missile_cand: Dictionary = _pick_best_missile_buster(standings, assigned)
	if not missile_cand.is_empty():
		_grant_title(missile_cand, TITLE_MISSILE_BUSTER, assigned, used_titles)

	# 6. TRIGGER HAPPY (strictly global most-shots winner if unassigned, or >=10 shots)
	var global_trigger_pid: String = str(title_winners.get(TITLE_TRIGGER_HAPPY, ""))
	var trigger_cand: Dictionary = _pick_best_trigger_happy(standings, assigned)
	if not trigger_cand.is_empty():
		var cand_pid: String = str(trigger_cand["player_id"])
		var is_global_leader: bool = (cand_pid == global_trigger_pid)
		var enough_volume: bool = int(trigger_cand["shots_fired"]) >= 10
		if is_global_leader or enough_volume:
			_grant_title(trigger_cand, TITLE_TRIGGER_HAPPY, assigned, used_titles)

	# 7. Fallback: assign PACIFIST to lowest-hit remaining player, then any remaining unused title
	var remaining: Array[Dictionary] = []
	for entry: Dictionary in standings:
		if not assigned.has(str(entry["player_id"])):
			remaining.append(entry)
	remaining.sort_custom(_compare_lowest_hits)

	for entry: Dictionary in remaining:
		var pid: String = str(entry["player_id"])
		if assigned.has(pid):
			continue
		if not used_titles.has(TITLE_PACIFIST):
			_grant_title(entry, TITLE_PACIFIST, assigned, used_titles)
		elif not used_titles.has(TITLE_TRIGGER_HAPPY) and int(entry["shots_fired"]) > 0:
			_grant_title(entry, TITLE_TRIGGER_HAPPY, assigned, used_titles)
		elif not used_titles.has(TITLE_MISSILE_BUSTER) and int(entry["missiles_destroyed"]) > 0:
			_grant_title(entry, TITLE_MISSILE_BUSTER, assigned, used_titles)
		elif not used_titles.has(TITLE_SPEED_DEMON) and int(entry["best_reaction_ms"]) > 0:
			_grant_title(entry, TITLE_SPEED_DEMON, assigned, used_titles)
		else:
			_grant_title(entry, TITLE_PACIFIST, assigned, used_titles)

	if first_pid == "":
		return


static func _grant_title(
	entry: Dictionary,
	title: String,
	assigned: Dictionary,
	used_titles: Dictionary
) -> void:
	entry["title"] = title
	entry["title_desc"] = str(TITLE_DESCRIPTIONS.get(title, ""))
	assigned[str(entry["player_id"])] = true
	used_titles[title] = true


static func _pick_best_deadeye(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var best: Dictionary = {}
	for entry: Dictionary in standings:
		var pid: String = str(entry["player_id"])
		if excluded.has(pid):
			continue
		var acc: int = int(entry["accuracy_pct"])
		var shots: int = int(entry["shots_fired"])
		if acc < DEADEYE_MIN_ACCURACY_PCT or shots < DEADEYE_MIN_SHOTS:
			continue
		if best.is_empty():
			best = entry
			continue
		if acc > int(best["accuracy_pct"]):
			best = entry
		elif acc == int(best["accuracy_pct"]) and int(entry["shots_hit"]) > int(best["shots_hit"]):
			best = entry
	return best


static func _pick_best_trigger_happy(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var best: Dictionary = {}
	for entry: Dictionary in standings:
		var pid: String = str(entry["player_id"])
		if excluded.has(pid):
			continue
		var shots: int = int(entry["shots_fired"])
		if shots <= 0:
			continue
		if best.is_empty() or shots > int(best["shots_fired"]):
			best = entry
	return best


static func _pick_best_speed_demon(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var best: Dictionary = {}
	for entry: Dictionary in standings:
		var pid: String = str(entry["player_id"])
		if excluded.has(pid):
			continue
		var ms: int = int(entry["best_reaction_ms"])
		if ms <= 0:
			continue
		if best.is_empty() or ms < int(best["best_reaction_ms"]):
			best = entry
	return best


static func _pick_best_missile_buster(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var best: Dictionary = {}
	for entry: Dictionary in standings:
		var pid: String = str(entry["player_id"])
		if excluded.has(pid):
			continue
		var missiles: int = int(entry["missiles_destroyed"])
		if missiles <= 0:
			continue
		if best.is_empty() or missiles > int(best["missiles_destroyed"]):
			best = entry
	return best


static func _pick_zero_hit_pacifist(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var candidates: Array[Dictionary] = []
	for entry: Dictionary in standings:
		var pid: String = str(entry["player_id"])
		if excluded.has(pid):
			continue
		if int(entry["shots_hit"]) == 0:
			candidates.append(entry)
	if candidates.is_empty():
		return {}
	candidates.sort_custom(_compare_lowest_hits)
	return candidates[0]


static func _pick_pacifist(
	standings: Array[Dictionary],
	excluded: Dictionary
) -> Dictionary:
	var candidates: Array[Dictionary] = []
	for entry: Dictionary in standings:
		if not excluded.has(str(entry["player_id"])):
			candidates.append(entry)
	if candidates.is_empty():
		return {}
	candidates.sort_custom(_compare_lowest_hits)
	return candidates[0]


static func _compare_lowest_hits(a: Dictionary, b: Dictionary) -> bool:
	var ha: int = int(a["shots_hit"])
	var hb: int = int(b["shots_hit"])
	if ha != hb:
		return ha < hb
	var sa: int = int(a["score"])
	var sb: int = int(b["score"])
	if sa != sb:
		return sa < sb
	return str(a["player_id"]) > str(b["player_id"])
