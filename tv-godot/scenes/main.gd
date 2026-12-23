extends Node3D
## Root scene orchestrator integrating CyberHangarStage1, Lobby3D, active modes,
## PodiumStage, pre-warmed VFX ObjectPools, UI overlays, and visual audit hook.

const TRACER_SCENE: PackedScene = preload("res://scenes/vfx/laser_tracer.tscn")
const SHATTER_SCENE: PackedScene = preload("res://scenes/vfx/shatter_burst.tscn")
const SHOCKWAVE_SCENE: PackedScene = preload("res://scenes/vfx/emp_shockwave.tscn")
const SCREENSHOT_HARNESS: GDScript = preload("res://tests/visual/screenshot_harness.gd")

const TRACER_POOL_SIZE: int = 32
const SHATTER_POOL_SIZE: int = 24
const SHOCKWAVE_POOL_SIZE: int = 12
const COUNTDOWN_TOTAL_SEC: float = 3.0
const IP_REFRESH_INTERVAL_SEC: float = 2.0

var active_mode: GameModeBase = null
var camera_rig: CameraRig = null

var _tracer_pool: ObjectPool = ObjectPool.new()
var _shatter_pool: ObjectPool = ObjectPool.new()
var _shockwave_pool: ObjectPool = ObjectPool.new()

var _countdown_remaining: float = 0.0
var _last_countdown_int: int = -1
var _ip_refresh_timer: float = 0.0
var _cached_lan_ip: String = "127.0.0.1"
var _last_overdrive_active: bool = false
var _last_results_mode: String = "operation"

@onready var cyber_hangar: CyberHangarStage1 = $CyberHangarStage1
@onready var lobby_3d: Lobby3D = $Lobby3D
@onready var mode_slot: Node3D = $ModeSlot
@onready var podium_stage: PodiumStage = $PodiumStage
@onready var tracers_root: Node3D = $VfxLayer/Tracers
@onready var bursts_root: Node3D = $VfxLayer/Bursts
@onready var shockwaves_root: Node3D = $VfxLayer/Shockwaves
@onready var hud_overlay: HudOverlay = $HudOverlay
@onready var crosshair_layer: CrosshairLayer = $CrosshairLayer
@onready var countdown_layer: CanvasLayer = $CountdownLayer
@onready var countdown_label: Label = $CountdownLayer/Root/CountdownLabel
@onready var round_summary: RoundSummaryOverlay = $RoundSummaryOverlay
@onready var calibration_overlay: CalibrationOverlay = $CalibrationOverlay


func _ready() -> void:
	_deduplicate_lobby_arena()
	_setup_camera_rig()
	_setup_vfx_pools()
	_connect_autoload_signals()
	_connect_ui_signals()

	_cached_lan_ip = UdpBeacon.select_lan_ipv4()
	AudioDirector.play_music_stems(
		"res://assets/audio/bgm_base.ogg",
		"res://assets/audio/bgm_combat.ogg"
	)

	if GameManager.state == GameManager.GameState.BOOT:
		GameManager.set_state(GameManager.GameState.LOBBY)
	_apply_state_visuals(GameManager.state)
	sync_lobby_ui()
	sync_crosshair_ui()

	var audit_out: String = SCREENSHOT_HARNESS.parse_audit_out_arg()
	if not audit_out.is_empty():
		call_deferred("_run_visual_audit", audit_out)


func _process(delta: float) -> void:
	var real_dt: float = clampf(delta, 0.0, 0.1)
	_update_camera_parallax()
	sync_crosshair_ui()

	match GameManager.state:
		GameManager.GameState.LOBBY:
			_ip_refresh_timer += real_dt
			if _ip_refresh_timer >= IP_REFRESH_INTERVAL_SEC:
				_ip_refresh_timer = 0.0
				_cached_lan_ip = UdpBeacon.select_lan_ipv4()
			sync_lobby_ui()
		GameManager.GameState.COUNTDOWN:
			_tick_countdown(real_dt)
		GameManager.GameState.PLAYING, GameManager.GameState.BLITZ_INTERMISSION:
			_tick_active_gameplay(real_dt)


func _input(event: InputEvent) -> void:
	if (
		GameManager.state == GameManager.GameState.BOOT
		or GameManager.state == GameManager.GameState.CALIBRATING
	):
		return
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		var pid: String = _ensure_desktop_mouse_connected()
		if pid.is_empty():
			return
		var aim_norm: Vector2 = _viewport_pos_to_norm(mm.position)
		_apply_desktop_aim(pid, aim_norm)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		var pid: String = _ensure_desktop_mouse_connected()
		if pid.is_empty():
			return
		var aim_norm: Vector2 = _viewport_pos_to_norm(mb.position)
		_apply_desktop_aim(pid, aim_norm)
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if GameManager.state == GameManager.GameState.RESULTS:
					if round_summary != null and round_summary.visible:
						var slot: PlayerSlot = GameManager.get_slot(pid)
						var wid: String = slot.weapon_id if slot != null else "pistol"
						if crosshair_layer != null:
							crosshair_layer.trigger_shot(pid, wid)
						_play_weapon_sfx(wid)
						_emit_aim_tracer(pid, aim_norm, 20.0)
						round_summary.handle_shot(aim_norm)
						get_viewport().set_input_as_handled()
				else:
					GameManager.handle_fire_start(pid, 0)
			else:
				GameManager.handle_fire_stop(pid, 0)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			GameManager.handle_controller_action(pid, "RELOAD")


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_ev: InputEventKey = event as InputEventKey
	if not key_ev.pressed or key_ev.echo:
		return
	match key_ev.keycode:
		KEY_F1:
			_dev_start_mode("operation")
		KEY_F2:
			_dev_start_mode("party_blitz")
		KEY_ESCAPE:
			_return_to_lobby_clean()
		KEY_R:
			_desktop_action("RELOAD")
		KEY_1:
			_desktop_action("WEAPON_SELECT", {"weapon": "pistol"})
		KEY_2:
			_desktop_action("WEAPON_SELECT", {"weapon": "shotgun"})
		KEY_3:
			_desktop_action("WEAPON_SELECT", {"weapon": "smg"})
		KEY_4:
			_desktop_action("WEAPON_SELECT", {"weapon": "rail"})
		KEY_SPACE:
			_desktop_action("OVERDRIVE_TRIGGER")


func sync_lobby_ui() -> void:
	if lobby_3d == null:
		return
	lobby_3d.set_connection_info(_cached_lan_ip, NetHost.ws_port, GameManager.room_code)
	lobby_3d.set_pilot_badges(_build_lobby_players_dict())


func sync_crosshair_ui() -> void:
	if crosshair_layer == null:
		return
	if GameManager.state == GameManager.GameState.CALIBRATING:
		crosshair_layer.visible = false
		return
	crosshair_layer.visible = true
	for slot: PlayerSlot in GameManager.slots:
		var connected: bool = slot.slot_state == PlayerSlot.SlotState.CONNECTED
		var reload_prog: float = 0.0
		if slot.reloading:
			var w: Dictionary = GameManager.get_weapon_stats(slot.weapon_id)
			var total_reload: float = maxf(0.05, float(w.get("reload_sec", 1.1)))
			reload_prog = clampf(1.0 - (slot.reload_remaining / total_reload), 0.0, 1.0)
		crosshair_layer.set_player_state(
			slot.player_id,
			connected,
			slot.aim_smoothed,
			slot.weapon_id,
			slot.reloading,
			reload_prog
		)


func sync_hud_ui() -> void:
	if hud_overlay == null:
		return
	var st: GameManager.GameState = GameManager.state
	var show_hud: bool = (
		st == GameManager.GameState.PLAYING
		or st == GameManager.GameState.BLITZ_INTERMISSION
		or st == GameManager.GameState.COUNTDOWN
	)
	hud_overlay.set_hud_visible(show_hud)
	if not show_hud:
		return

	if active_mode != null:
		var snap: Dictionary = active_mode.get_hud_snapshot()
		hud_overlay.set_match_info(
			str(snap.get("banner", GameManager.selected_mode.to_upper())),
			float(snap.get("time_left_s", 0))
		)
	else:
		hud_overlay.set_match_info(GameManager.selected_mode.to_upper(), _countdown_remaining)

	hud_overlay.set_team_shield(GameManager.team_shield, GameManager.max_team_shield)
	hud_overlay.set_overdrive(
		GameManager.overdrive_pct,
		GameManager.combat_clock.is_overdrive_active()
	)

	for slot: PlayerSlot in GameManager.slots:
		hud_overlay.set_player_hud(slot.player_id, {
			"connected": slot.slot_state == PlayerSlot.SlotState.CONNECTED,
			"weapon": slot.weapon_id,
			"score": slot.score,
			"combo": slot.combo,
			"ammo": slot.ammo,
			"max_ammo": slot.max_ammo,
			"reloading": slot.reloading,
		})


func start_mode_for_audit(mode_id: String) -> void:
	_prepare_active_mode(mode_id)
	_apply_state_visuals(GameManager.GameState.PLAYING)
	if active_mode != null:
		active_mode.start_mode(_build_mode_config(false))


func spawn_audit_vfx(player_id: String, target_world: Vector3, color: Color) -> void:
	var start_pos: Vector3 = _resolve_muzzle_origin(player_id, Vector3.ZERO)
	var tracer: LaserTracer = _tracer_pool.acquire() as LaserTracer
	if tracer != null:
		tracer.spawn(start_pos, target_world, color, 0.055, 0.6)
	var burst: ShatterBurst = _shatter_pool.acquire() as ShatterBurst
	if burst != null:
		burst.burst(target_world, color, 1.0)
	if cyber_hangar != null:
		cyber_hangar.flash_explosion(target_world, color, 4.0, 8.0, 0.25)


func clear_active_mode_for_audit() -> void:
	_clear_active_mode()


func present_results_for_audit(results: Dictionary) -> void:
	_on_mode_finished(results)
	if podium_stage != null and podium_stage.visible:
		podium_stage.advance_animation(2.0)


func _deduplicate_lobby_arena() -> void:
	if lobby_3d == null or cyber_hangar == null:
		return
	var dup_arena: Node = lobby_3d.get_node_or_null("CyberHangarStage1")
	if dup_arena != null:
		lobby_3d.remove_child(dup_arena)
		dup_arena.queue_free()
	lobby_3d.arena = cyber_hangar


func _setup_camera_rig() -> void:
	if cyber_hangar == null:
		return
	camera_rig = cyber_hangar.get_camera_rig()
	if camera_rig != null and crosshair_layer != null:
		crosshair_layer.set_camera(camera_rig.get_camera())


func _setup_vfx_pools() -> void:
	_tracer_pool.setup(tracers_root, _create_laser_tracer, TRACER_POOL_SIZE, true)
	_shatter_pool.setup(bursts_root, _create_shatter_burst, SHATTER_POOL_SIZE, true)
	_shockwave_pool.setup(shockwaves_root, _create_emp_shockwave, SHOCKWAVE_POOL_SIZE, true)


func _create_laser_tracer() -> Node:
	var node: LaserTracer = TRACER_SCENE.instantiate() as LaserTracer
	node.finished.connect(func(tr: LaserTracer) -> void:
		_tracer_pool.release(tr)
	)
	return node


func _create_shatter_burst() -> Node:
	var node: ShatterBurst = SHATTER_SCENE.instantiate() as ShatterBurst
	node.finished.connect(func(sb: ShatterBurst) -> void:
		_shatter_pool.release(sb)
	)
	return node


func _create_emp_shockwave() -> Node:
	var node: EmpShockwave = SHOCKWAVE_SCENE.instantiate() as EmpShockwave
	node.finished.connect(func(sw: EmpShockwave) -> void:
		_shockwave_pool.release(sw)
	)
	return node


func _connect_autoload_signals() -> void:
	GameManager.state_changed.connect(_on_game_state_changed)
	GameManager.player_connected.connect(_on_player_connected)
	GameManager.player_disconnected.connect(_on_player_disconnected)
	GameManager.player_fire_requested.connect(_on_player_fire_requested)
	GameManager.player_reload_requested.connect(_on_player_reload_requested)
	GameManager.player_weapon_changed.connect(_on_player_weapon_changed)
	GameManager.overdrive_activated.connect(_on_overdrive_activated)
	GameManager.calibration_started.connect(_on_calibration_started)
	GameManager.calibration_prompt_changed.connect(_on_calibration_prompt_changed)
	GameManager.calibration_finished.connect(_on_calibration_finished)


func _connect_ui_signals() -> void:
	if lobby_3d != null:
		lobby_3d.operation_selected.connect(_on_lobby_operation_selected)
		lobby_3d.party_blitz_selected.connect(_on_lobby_party_blitz_selected)
		lobby_3d.armory_cycled.connect(_on_lobby_armory_cycled)
		lobby_3d.calibration_requested.connect(_on_lobby_calibration_requested)
		lobby_3d.difficulty_changed.connect(_on_lobby_difficulty_changed)
	if round_summary != null:
		round_summary.play_again_requested.connect(_on_play_again_requested)
		round_summary.return_lobby_requested.connect(_on_return_lobby_requested)


func _run_visual_audit(out_dir: String) -> void:
	await SCREENSHOT_HARNESS.run_audit(self, out_dir)


func _update_camera_parallax() -> void:
	if camera_rig == null:
		return
	var connected: Array[PlayerSlot] = GameManager.get_connected_slots()
	if connected.is_empty():
		camera_rig.set_mean_aim(Vector2(0.5, 0.5))
		return
	var sum_aim: Vector2 = Vector2.ZERO
	for slot: PlayerSlot in connected:
		sum_aim += slot.aim_smoothed
	camera_rig.set_mean_aim(sum_aim / float(connected.size()))


func _build_lobby_players_dict() -> Dictionary:
	var out: Dictionary = {}
	for slot: PlayerSlot in GameManager.slots:
		out[slot.player_id] = {
			"connected": slot.slot_state == PlayerSlot.SlotState.CONNECTED,
			"name": slot.name,
			"weapon": slot.weapon_id,
		}
	return out


func _tick_countdown(real_dt: float) -> void:
	_countdown_remaining = maxf(0.0, _countdown_remaining - real_dt)
	var step_int: int = int(ceil(_countdown_remaining))
	if step_int != _last_countdown_int:
		_last_countdown_int = step_int
		if step_int > 0:
			if countdown_label != null:
				countdown_label.text = str(step_int)
			AudioDirector.play_sfx("sfx_countdown", "res://assets/audio/sfx_countdown.ogg")
		else:
			if countdown_label != null:
				countdown_label.text = "BREACH!"
			AudioDirector.play_sfx("sfx_go", "res://assets/audio/sfx_go.ogg")
	if _countdown_remaining <= 0.0:
		if countdown_layer != null:
			countdown_layer.visible = false
		_prepare_active_mode(GameManager.selected_mode)
		GameManager.set_state(GameManager.GameState.PLAYING)
		if active_mode != null:
			active_mode.start_mode(_build_mode_config(true))


func _tick_active_gameplay(real_dt: float) -> void:
	var world_dt: float = GameManager.last_world_dt
	var od_active: bool = GameManager.combat_clock.is_overdrive_active()
	if _last_overdrive_active and not od_active:
		AudioDirector.set_stem_volume(1, -80.0)
		if cyber_hangar != null:
			cyber_hangar.set_overdrive_visual(false)
	_last_overdrive_active = od_active

	if active_mode != null and active_mode.is_running:
		active_mode.tick_mode(real_dt, world_dt)
	sync_hud_ui()


func _prepare_active_mode(mode_id: String) -> void:
	_clear_active_mode()
	if mode_id == "party_blitz":
		active_mode = BlitzCoordinator.new()
	else:
		active_mode = OperationMode.new()
	active_mode.name = "ActiveMode"
	mode_slot.add_child(active_mode)
	active_mode.mode_finished.connect(_on_mode_finished)
	active_mode.announcement_requested.connect(_on_mode_announcement)
	active_mode.vfx_tracer_requested.connect(_on_vfx_tracer_requested)
	active_mode.vfx_shatter_requested.connect(_on_vfx_shatter_requested)
	active_mode.vfx_shockwave_requested.connect(_on_vfx_shockwave_requested)
	active_mode.floating_text_requested.connect(_on_floating_text_requested)
	active_mode.camera_trauma_requested.connect(_on_camera_trauma_requested)
	active_mode.hit_flash_requested.connect(_on_hit_flash_requested)
	active_mode.hitmarker_requested.connect(_on_hitmarker_requested)


func _clear_active_mode() -> void:
	if active_mode != null:
		active_mode.stop_mode()
		if active_mode.get_parent() == mode_slot:
			mode_slot.remove_child(active_mode)
		active_mode.queue_free()
		active_mode = null
	_tracer_pool.release_all()
	_shatter_pool.release_all()
	_shockwave_pool.release_all()


func _build_mode_config(save_on_finish: bool) -> Dictionary:
	var active_pids: Array[String] = []
	for slot: PlayerSlot in GameManager.get_connected_slots():
		active_pids.append(slot.player_id)
	if active_pids.is_empty():
		active_pids.append("P1")
	return {
		"arena": cyber_hangar,
		"player_count": active_pids.size(),
		"active_players": active_pids,
		"difficulty": GameManager.selected_difficulty,
		"save_on_finish": save_on_finish,
	}


func _apply_state_visuals(st: GameManager.GameState) -> void:
	match st:
		GameManager.GameState.LOBBY, GameManager.GameState.BOOT:
			if lobby_3d != null:
				lobby_3d.set_lobby_visible(true)
			if podium_stage != null:
				podium_stage.visible = false
				podium_stage.reset_podium()
			if hud_overlay != null:
				hud_overlay.set_hud_visible(false)
			if round_summary != null:
				round_summary.hide_summary()
			if calibration_overlay != null:
				calibration_overlay.stop_calibration()
			if countdown_layer != null:
				countdown_layer.visible = false
			if crosshair_layer != null:
				crosshair_layer.visible = true
			if cyber_hangar != null:
				cyber_hangar.set_overdrive_visual(false)
			AudioDirector.set_stem_volume(1, -80.0)
		GameManager.GameState.CALIBRATING:
			if lobby_3d != null:
				lobby_3d.set_lobby_visible(false)
			if podium_stage != null:
				podium_stage.visible = false
			if hud_overlay != null:
				hud_overlay.set_hud_visible(false)
			if round_summary != null:
				round_summary.hide_summary()
			if countdown_layer != null:
				countdown_layer.visible = false
			if crosshair_layer != null:
				crosshair_layer.visible = false
		GameManager.GameState.COUNTDOWN:
			if lobby_3d != null:
				lobby_3d.set_lobby_visible(false)
			if podium_stage != null:
				podium_stage.visible = false
			if round_summary != null:
				round_summary.hide_summary()
			if calibration_overlay != null:
				calibration_overlay.stop_calibration()
			if hud_overlay != null:
				hud_overlay.set_hud_visible(true)
			if countdown_layer != null:
				countdown_layer.visible = true
			if crosshair_layer != null:
				crosshair_layer.visible = true
		GameManager.GameState.PLAYING, GameManager.GameState.BLITZ_INTERMISSION:
			if lobby_3d != null:
				lobby_3d.set_lobby_visible(false)
			if podium_stage != null:
				podium_stage.visible = false
			if round_summary != null:
				round_summary.hide_summary()
			if calibration_overlay != null:
				calibration_overlay.stop_calibration()
			if countdown_layer != null:
				countdown_layer.visible = false
			if hud_overlay != null:
				hud_overlay.set_hud_visible(true)
			if crosshair_layer != null:
				crosshair_layer.visible = true
		GameManager.GameState.RESULTS:
			if lobby_3d != null:
				lobby_3d.set_lobby_visible(false)
			if calibration_overlay != null:
				calibration_overlay.stop_calibration()
			if countdown_layer != null:
				countdown_layer.visible = false
			if hud_overlay != null:
				hud_overlay.set_hud_visible(false)
			if crosshair_layer != null:
				crosshair_layer.visible = true


func _on_game_state_changed(_old_state: int, new_state: int) -> void:
	var st: GameManager.GameState = new_state as GameManager.GameState
	if st == GameManager.GameState.COUNTDOWN:
		_countdown_remaining = COUNTDOWN_TOTAL_SEC
		_last_countdown_int = -1
		if camera_rig != null:
			camera_rig.reset_parallax()
	elif st == GameManager.GameState.LOBBY:
		_clear_active_mode()
	_apply_state_visuals(st)


func _on_player_connected(player_id: String, _is_reclaim: bool) -> void:
	AudioDirector.play_sfx("sfx_ui_select", "res://assets/audio/sfx_ui_select.ogg")
	sync_lobby_ui()
	sync_crosshair_ui()
	NetHost.send_hud_sync(player_id)


func _on_player_disconnected(_player_id: String, _in_grace: bool) -> void:
	sync_lobby_ui()
	sync_crosshair_ui()


func _on_player_fire_requested(
	player_id: String,
	weapon_id: String,
	aim_norm: Vector2,
	_shot_seq: int
) -> void:
	if crosshair_layer != null:
		crosshair_layer.trigger_shot(player_id, weapon_id)

	match GameManager.state:
		GameManager.GameState.LOBBY:
			_play_weapon_sfx(weapon_id)
			_emit_aim_tracer(player_id, aim_norm, 22.0)
			if lobby_3d != null:
				lobby_3d.shoot_at_norm(player_id, aim_norm)
		GameManager.GameState.PLAYING:
			if active_mode != null and camera_rig != null:
				var ray: Dictionary = camera_rig.project_aim_ray(aim_norm)
				active_mode.handle_player_shot(
					player_id,
					weapon_id,
					aim_norm,
					ray.get("origin", Vector3.ZERO),
					ray.get("direction", Vector3.FORWARD),
					camera_rig.get_reference_camera()
				)
				NetHost.send_hud_sync(player_id)
		GameManager.GameState.RESULTS:
			_play_weapon_sfx(weapon_id)
			_emit_aim_tracer(player_id, aim_norm, 20.0)
			if round_summary != null:
				round_summary.handle_shot(aim_norm)


func _on_player_reload_requested(player_id: String) -> void:
	AudioDirector.play_sfx("sfx_reload", "res://assets/audio/sfx_reload.ogg")
	NetHost.send_haptic(player_id, "reload")
	NetHost.send_hud_sync(player_id)


func _on_player_weapon_changed(player_id: String, _weapon_id: String) -> void:
	AudioDirector.play_sfx("sfx_ui_select", "res://assets/audio/sfx_ui_select.ogg")
	sync_lobby_ui()
	NetHost.send_hud_sync(player_id)


func _on_overdrive_activated(_duration: float, _time_scale: float) -> void:
	AudioDirector.play_sfx("sfx_overdrive", "res://assets/audio/sfx_overdrive.ogg")
	AudioDirector.queue_announcer("ann_overdrive", "res://assets/audio/ann_overdrive.ogg")
	AudioDirector.set_stem_volume(1, -4.0)
	if cyber_hangar != null:
		cyber_hangar.set_overdrive_visual(true)
	if camera_rig != null:
		camera_rig.add_trauma(0.35)
	if hud_overlay != null:
		hud_overlay.show_banner("OVERDRIVE ACTIVE!", Color("#E879F9"), 1.8)


func _on_calibration_started(player_id: String) -> void:
	if calibration_overlay != null:
		calibration_overlay.start_calibration(player_id, 0)


func _on_calibration_prompt_changed(_player_id: String, step: int, _point: Dictionary) -> void:
	if calibration_overlay != null:
		calibration_overlay.set_step(step)


func _on_calibration_finished(player_id: String, ok: bool, reason: String) -> void:
	if calibration_overlay != null:
		calibration_overlay.show_result(ok, reason)
		calibration_overlay.stop_calibration()
	NetHost.send_haptic(player_id, "crit" if ok else "hazard")
	AudioDirector.play_sfx(
		"sfx_ui_select" if ok else "sfx_empty",
		"res://assets/audio/%s.ogg" % ("sfx_ui_select" if ok else "sfx_empty")
	)


func _on_lobby_operation_selected(_player_id: String) -> void:
	GameManager.selected_mode = "operation"
	GameManager.start_countdown()


func _on_lobby_party_blitz_selected(_player_id: String) -> void:
	GameManager.selected_mode = "party_blitz"
	GameManager.start_countdown()


func _on_lobby_armory_cycled(player_id: String, weapon_id: String) -> void:
	GameManager.handle_controller_action(player_id, "WEAPON_SELECT", {"weapon": weapon_id})
	NetHost.send_hud_sync(player_id)


func _on_lobby_calibration_requested(player_id: String) -> void:
	var res: Dictionary = GameManager.request_calibration_start(player_id)
	if bool(res.get("ok", false)):
		NetHost.send_calib_prompt(player_id, 0)


func _on_lobby_difficulty_changed(difficulty: String) -> void:
	GameManager.selected_difficulty = difficulty.to_lower()


func _on_mode_finished(results: Dictionary) -> void:
	var normalized: Dictionary = results.duplicate(true)
	var mode_name: String = str(normalized.get("mode", normalized.get("mode_id", "operation")))
	normalized["mode"] = mode_name
	_last_results_mode = mode_name

	if GameManager.state != GameManager.GameState.RESULTS:
		GameManager.set_state(GameManager.GameState.RESULTS)

	for slot: PlayerSlot in GameManager.get_connected_slots():
		NetHost.send_hud_sync(slot.player_id)

	if podium_stage != null:
		if mode_name == "party_blitz":
			podium_stage.visible = true
			var standings: Array[Dictionary] = []
			for item: Variant in normalized.get("standings", []):
				if item is Dictionary:
					standings.append(item as Dictionary)
			podium_stage.present_podium(standings)
		else:
			podium_stage.visible = false

	if round_summary != null:
		round_summary.show_results(normalized)


func _on_mode_announcement(text: String, subtext: String, duration: float, color: Color) -> void:
	if hud_overlay != null:
		var banner_txt: String = text if subtext.is_empty() else "%s — %s" % [text, subtext]
		hud_overlay.show_banner(banner_txt, color, duration)


func _on_vfx_tracer_requested(
	player_id: String,
	start_pos: Vector3,
	end_pos: Vector3,
	color: Color
) -> void:
	var tracer: LaserTracer = _tracer_pool.acquire() as LaserTracer
	if tracer == null:
		return
	var origin: Vector3 = _resolve_muzzle_origin(player_id, start_pos)
	tracer.spawn(origin, end_pos, color)


func _on_vfx_shatter_requested(world_pos: Vector3, color: Color) -> void:
	var burst: ShatterBurst = _shatter_pool.acquire() as ShatterBurst
	if burst != null:
		burst.burst(world_pos, color)


func _on_vfx_shockwave_requested(world_pos: Vector3, color: Color, radius: float) -> void:
	var wave: EmpShockwave = _shockwave_pool.acquire() as EmpShockwave
	if wave != null:
		wave.trigger(world_pos, color, radius)
	if cyber_hangar != null:
		cyber_hangar.flash_explosion(world_pos, color, 5.0, maxf(7.0, radius * 1.8), 0.22)


func _on_floating_text_requested(world_pos: Vector3, text: String, color: Color) -> void:
	if crosshair_layer != null:
		var is_crit: bool = text.ends_with("!") or text.begins_with("CROSSFIRE")
		crosshair_layer.spawn_floating_text(world_pos, text, color, is_crit)


func _on_camera_trauma_requested(amount: float) -> void:
	if camera_rig != null:
		camera_rig.add_trauma(amount)


func _on_hit_flash_requested(world_pos: Vector3, color: Color) -> void:
	if cyber_hangar != null:
		cyber_hangar.flash_explosion(world_pos, color, 3.0, 6.5, 0.12)


func _on_hitmarker_requested(player_id: String, is_crit: bool) -> void:
	if crosshair_layer != null:
		crosshair_layer.trigger_hitmarker(player_id, is_crit)


func _on_play_again_requested() -> void:
	_clear_active_mode()
	if podium_stage != null:
		podium_stage.visible = false
		podium_stage.reset_podium()
	if round_summary != null:
		round_summary.hide_summary()
	GameManager.selected_mode = _last_results_mode
	GameManager.set_state(GameManager.GameState.LOBBY)
	if GameManager.get_connected_count() > 0:
		GameManager.start_countdown()


func _on_return_lobby_requested() -> void:
	_return_to_lobby_clean()


func _return_to_lobby_clean() -> void:
	if GameManager.active_calib_player != null:
		GameManager.cancel_calibration(str(GameManager.active_calib_player), "HOST_RETURN_LOBBY")
	_clear_active_mode()
	if round_summary != null:
		round_summary.hide_summary()
	if podium_stage != null:
		podium_stage.visible = false
		podium_stage.reset_podium()
	GameManager.set_state(GameManager.GameState.LOBBY)
	_apply_state_visuals(GameManager.GameState.LOBBY)


func _dev_start_mode(mode_id: String) -> void:
	if GameManager.state != GameManager.GameState.LOBBY:
		_return_to_lobby_clean()
	if GameManager.get_connected_count() == 0:
		var slot: PlayerSlot = GameManager.get_slot("P1")
		if slot != null:
			slot.slot_state = PlayerSlot.SlotState.CONNECTED
			slot.name = "MOUSE PILOT"
			slot.device_id = "local_mouse"
			GameManager.player_connected.emit("P1", false)
	GameManager.selected_mode = mode_id
	GameManager.start_countdown()


func _resolve_desktop_slot_id() -> String:
	for slot: PlayerSlot in GameManager.slots:
		if slot.slot_state == PlayerSlot.SlotState.CONNECTED and (
			slot.device_id == "local_mouse" or slot.device_id == "dev_local_p1"
		):
			return slot.player_id
	var p1: PlayerSlot = GameManager.get_slot("P1")
	if p1 != null and p1.slot_state != PlayerSlot.SlotState.CONNECTED:
		return "P1"
	for slot: PlayerSlot in GameManager.slots:
		if slot.slot_state == PlayerSlot.SlotState.FREE:
			return slot.player_id
	return ""


func _ensure_desktop_mouse_connected() -> String:
	var pid: String = _resolve_desktop_slot_id()
	if pid.is_empty():
		return ""
	var slot: PlayerSlot = GameManager.get_slot(pid)
	if slot == null:
		return ""
	if slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		slot.slot_state = PlayerSlot.SlotState.CONNECTED
		slot.name = "MOUSE PILOT"
		slot.device_id = "local_mouse"
		slot.reconnect_token = ""
		slot.raw_q_valid = true
		GameManager.player_connected.emit(pid, false)
	return pid


func _viewport_pos_to_norm(vp_pos: Vector2) -> Vector2:
	var vp: Viewport = get_viewport()
	var vp_size: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1280.0, 720.0)
	return Vector2(
		clampf(vp_pos.x / maxf(vp_size.x, 1.0), 0.0, 1.0),
		clampf(vp_pos.y / maxf(vp_size.y, 1.0), 0.0, 1.0)
	)


func _apply_desktop_aim(pid: String, aim_norm: Vector2) -> void:
	GameManager.handle_aim(pid, aim_norm, true)
	var slot: PlayerSlot = GameManager.get_slot(pid)
	if slot != null and (slot.device_id == "local_mouse" or slot.device_id == "dev_local_p1"):
		slot.aim_smoothed = aim_norm


func _desktop_action(action: String, payload: Dictionary = {}) -> void:
	var pid: String = _resolve_desktop_slot_id()
	if pid.is_empty():
		return
	var slot: PlayerSlot = GameManager.get_slot(pid)
	if slot == null or slot.slot_state != PlayerSlot.SlotState.CONNECTED:
		pid = _ensure_desktop_mouse_connected()
	if not pid.is_empty():
		GameManager.handle_controller_action(pid, action, payload)


func _resolve_muzzle_origin(player_id: String, fallback_pos: Vector3) -> Vector3:
	if camera_rig == null:
		return fallback_pos
	var ref_cam: Camera3D = camera_rig.get_reference_camera()
	var near_cam: bool = (
		fallback_pos == Vector3.ZERO
		or (ref_cam != null and fallback_pos.distance_to(ref_cam.global_position) < 0.85)
	)
	if not near_cam:
		return fallback_pos
	var slot: PlayerSlot = GameManager.get_slot(player_id)
	var aim: Vector2 = slot.aim_smoothed if slot != null else Vector2(0.5, 0.5)
	var x_off: float = 0.0
	match player_id:
		"P1":
			x_off = -0.35
		"P2":
			x_off = -0.12
		"P3":
			x_off = 0.12
		"P4":
			x_off = 0.35
	return camera_rig.get_player_muzzle_world(aim, x_off)


func _emit_aim_tracer(player_id: String, aim_norm: Vector2, dist: float) -> void:
	if camera_rig == null:
		return
	var ray: Dictionary = camera_rig.project_aim_ray(aim_norm)
	var ray_o: Vector3 = ray.get("origin", Vector3.ZERO)
	var ray_d: Vector3 = ray.get("direction", Vector3.FORWARD)
	var col: Color = Color(str(PlayerSlot.PALETTE.get(player_id, "#22D3EE")))
	_on_vfx_tracer_requested(player_id, ray_o, ray_o + ray_d * dist, col)


func _play_weapon_sfx(weapon_id: String) -> void:
	var sfx_id: String = "sfx_" + weapon_id
	var path: String = "res://assets/audio/%s.ogg" % sfx_id
	AudioDirector.play_sfx(sfx_id, path)
