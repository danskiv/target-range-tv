class_name VisualScreenshotHarness
extends RefCounted
## Deterministic 5-shot 1280x720 visual audit capture sequence for PULSE STRIKE v3.0.

const AUDIT_WIDTH: int = 1280
const AUDIT_HEIGHT: int = 720
const RENDER_SETTLE_FRAMES: int = 3


static func parse_audit_out_arg() -> String:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg.begins_with("--visual-audit-out="):
			return arg.substr("--visual-audit-out=".length()).strip_edges()
	return ""


static func run_audit(main_node: Node, out_dir_raw: String) -> void:
	var out_dir: String = ProjectSettings.globalize_path(out_dir_raw)
	DirAccess.make_dir_recursive_absolute(out_dir)

	var tree: SceneTree = main_node.get_tree()
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)

	# 1. 01_lobby_3d.png — Lobby 3D with 2 mock pilots P1 & P2 + crosshairs + QR
	_setup_lobby_audit_state(main_node)
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)
	_capture_png(main_node, out_dir.path_join("01_lobby_3d.png"))

	# 2. 02_calibration_dot1.png — Calibration step 1 = TOP_LEFT (0.05, 0.05), HUD/Lobby hidden
	GameManager.request_calibration_start("P1")
	GameManager.handle_calibration_capture("P1", {"step": 0})
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)
	_capture_png(main_node, out_dir.path_join("02_calibration_dot1.png"))

	# 3. 03_calibration_dot4.png — Calibration step 4 = BOTTOM_RIGHT (0.95, 0.95)
	GameManager.handle_calibration_capture("P1", {"step": 1})
	GameManager.handle_calibration_capture("P1", {"step": 2})
	GameManager.handle_calibration_capture("P1", {"step": 3})
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)
	_capture_png(main_node, out_dir.path_join("03_calibration_dot4.png"))

	# 4. 04_operation_combat.png — Operation active + Boss + Drone + 4 crosshairs + tracers + HUD
	GameManager.cancel_calibration("P1", "AUDIT_DONE")
	_setup_operation_audit_state(main_node)
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)
	_capture_png(main_node, out_dir.path_join("04_operation_combat.png"))

	# 5. 05_party_blitz_podium.png — 3D Podium + 4 standings + unique titles + RoundSummaryOverlay
	_setup_podium_audit_state(main_node)
	await _wait_frames(tree, RENDER_SETTLE_FRAMES)
	_capture_png(main_node, out_dir.path_join("05_party_blitz_podium.png"))

	print("[VisualAudit] Captured 5 screenshots in %s" % out_dir)
	tree.quit(0)


static func _setup_lobby_audit_state(main_node: Node) -> void:
	GameManager.reset_for_tests()
	_connect_mock_pilot("P1", "ALPHA", "pistol", Vector2(0.35, 0.42))
	_connect_mock_pilot("P2", "NOVA", "rail", Vector2(0.68, 0.45))
	GameManager.room_code = "PS42"
	GameManager.set_state(GameManager.GameState.LOBBY)
	if main_node.has_method("sync_lobby_ui"):
		main_node.call("sync_lobby_ui")
	if main_node.has_method("sync_crosshair_ui"):
		main_node.call("sync_crosshair_ui")


static func _setup_operation_audit_state(main_node: Node) -> void:
	GameManager.reset_for_tests()
	_connect_mock_pilot("P1", "ALPHA", "pistol", Vector2(0.38, 0.46), 1450, 5, 4)
	_connect_mock_pilot("P2", "NOVA", "shotgun", Vector2(0.60, 0.42), 1280, 3, 6)
	_connect_mock_pilot("P3", "VIPER", "smg", Vector2(0.47, 0.35), 980, 7, 14)
	_connect_mock_pilot("P4", "APEX", "rail", Vector2(0.52, 0.49), 1620, 2, 12)

	GameManager.selected_mode = "operation"
	GameManager.set_state(GameManager.GameState.PLAYING)

	if main_node.has_method("start_mode_for_audit"):
		main_node.call("start_mode_for_audit", "operation")

	GameManager.max_team_shield = 160
	GameManager.team_shield = 128
	GameManager.overdrive_pct = 75.0

	var hud: HudOverlay = main_node.get("hud_overlay") as HudOverlay
	if hud != null and hud.banner_panel != null:
		hud.banner_panel.visible = false

	var active_mode: Variant = main_node.get("active_mode")
	if active_mode is OperationMode:
		var op: OperationMode = active_mode as OperationMode
		op.clear_entities()
		var boss: EnemyBase = op.spawn_enemy("valkyrie_mech", Vector3(0.0, 0.45, -17.5), 1.0)
		var wasp: EnemyBase = op.spawn_enemy("scout_drone", Vector3(-5.0, 3.6, -10.5), 1.0)
		op.spawn_enemy("aegis_heavy", Vector3(4.2, 0.0, -11.5), 1.0)
		var slime: EnemyBase = op.spawn_enemy("splitting_slime", Vector3(-2.6, 0.0, -10.2), 1.0)
		op.spawn_enemy("frost_trap", Vector3(1.5, 1.35, -10.8), 1.0)
		op.tick_mode(0.15, 0.15)

		var boss_pos: Vector3 = boss.get_body_world_pos() if boss != null else Vector3(0, 2.5, -17.5)
		var d1_pos: Vector3 = wasp.get_body_world_pos() if wasp != null else Vector3(-5, 3.6, -10.5)
		var sl_pos: Vector3 = slime.get_body_world_pos() if slime != null else Vector3(-2.6, 0.8, -10.2)

		if main_node.has_method("spawn_audit_vfx"):
			main_node.call("spawn_audit_vfx", "P1", d1_pos, Color("#22D3EE"))
			main_node.call("spawn_audit_vfx", "P2", sl_pos, Color("#E879F9"))
			main_node.call("spawn_audit_vfx", "P4", boss_pos, Color("#FBBF24"))

		var crosshair: CrosshairLayer = main_node.get("crosshair_layer") as CrosshairLayer
		if crosshair != null:
			crosshair.trigger_shot("P4", "rail")
			crosshair.trigger_hitmarker("P4", true)
			crosshair.spawn_floating_text(
				boss_pos + Vector3(0.0, 0.6, 0.0), "330!", Color("#FBBF24"), true
			)
			crosshair.spawn_floating_text(
				d1_pos + Vector3(0.0, 0.4, 0.0), "CROSSFIRE! +50%", Color("#22D3EE"), false
			)

	if main_node.has_method("sync_hud_ui"):
		main_node.call("sync_hud_ui")
	if main_node.has_method("sync_crosshair_ui"):
		main_node.call("sync_crosshair_ui")


static func _setup_podium_audit_state(main_node: Node) -> void:
	if main_node.has_method("clear_active_mode_for_audit"):
		main_node.call("clear_active_mode_for_audit")

	var telemetry: Array[Dictionary] = [
		{
			"player_id": "P1",
			"name": "ALPHA",
			"score": 4850,
			"shots_fired": 38,
			"shots_hit": 33,
			"best_reaction_ms": 280,
			"missiles_destroyed": 6,
		},
		{
			"player_id": "P4",
			"name": "APEX",
			"score": 4210,
			"shots_fired": 24,
			"shots_hit": 22,
			"best_reaction_ms": 340,
			"missiles_destroyed": 4,
		},
		{
			"player_id": "P2",
			"name": "NOVA",
			"score": 3790,
			"shots_fired": 45,
			"shots_hit": 28,
			"best_reaction_ms": 195,
			"missiles_destroyed": 5,
		},
		{
			"player_id": "P3",
			"name": "VIPER",
			"score": 3120,
			"shots_fired": 62,
			"shots_hit": 31,
			"best_reaction_ms": 410,
			"missiles_destroyed": 9,
		},
	]
	var resolved: Dictionary = PodiumAwardResolver.resolve(telemetry)
	var results: Dictionary = {
		"mode": "party_blitz",
		"standings": resolved.get("standings", []),
		"title_winners": resolved.get("title_winners", {}),
		"winner_id": str(resolved.get("winner_id", "P1")),
		"winner_score": int(resolved.get("winner_score", 4850)),
		"winner_accuracy_pct": int(resolved.get("winner_accuracy_pct", 87)),
	}
	GameManager.selected_mode = "party_blitz"
	GameManager.set_state(GameManager.GameState.RESULTS)
	if main_node.has_method("present_results_for_audit"):
		main_node.call("present_results_for_audit", results)


static func _connect_mock_pilot(
	pid: String,
	p_name: String,
	weapon_id: String,
	aim_norm: Vector2,
	score: int = 0,
	combo: int = 0,
	ammo_override: int = -1
) -> void:
	var slot: PlayerSlot = GameManager.get_slot(pid)
	if slot == null:
		return
	slot.slot_state = PlayerSlot.SlotState.CONNECTED
	slot.name = p_name
	slot.device_id = "mock_%s" % pid
	GameManager.handle_controller_action(pid, "WEAPON_SELECT", {"weapon": weapon_id})
	slot.aim_norm = aim_norm
	slot.aim_smoothed = aim_norm
	slot.score = score
	slot.combo = combo
	if ammo_override >= 0:
		slot.ammo = mini(ammo_override, slot.max_ammo)


static func _wait_frames(tree: SceneTree, count: int) -> void:
	for _i: int in range(count):
		await tree.process_frame


static func _capture_png(main_node: Node, file_path: String) -> void:
	var vp: Viewport = main_node.get_viewport()
	if vp == null:
		return
	var tex: ViewportTexture = vp.get_texture()
	if tex == null:
		return
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		return
	if img.get_width() != AUDIT_WIDTH or img.get_height() != AUDIT_HEIGHT:
		img.resize(AUDIT_WIDTH, AUDIT_HEIGHT)
	img.save_png(file_path)
