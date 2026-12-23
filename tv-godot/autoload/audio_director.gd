extends Node
## Audio manager: 16-player SFX pool, 2 synced music stems, and Dummy-safe FIFO announcer queue.

signal announcer_started(clip_id: String)
signal announcer_dropped(clip_id: String)

const SFX_POOL_SIZE: int = 16
const MUSIC_STEM_COUNT: int = 2
const DEFAULT_TTL_MS: int = 3000

var dropped_announcer_count: int = 0
var played_announcer_ids: Array[String] = []
var last_sfx_id: String = ""

var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_cursor: int = 0
var _music_stems: Array[AudioStreamPlayer] = []
var _announcer_player: AudioStreamPlayer = null
var _announcer_queue: Array[Dictionary] = []
var _announcer_busy: bool = false
var _announcer_timer_remaining: float = 0.0
var _stream_cache: Dictionary = {}


func _ready() -> void:
	_setup_players()


func _process(delta: float) -> void:
	advance_announcer_timer(delta)


func is_dummy_driver() -> bool:
	return AudioServer.get_driver_name() == "Dummy"


func sfx_pool_size() -> int:
	return _sfx_pool.size()


func music_stem_count() -> int:
	return _music_stems.size()


func get_announcer_queue_size() -> int:
	return _announcer_queue.size()


func is_announcer_busy() -> bool:
	return _announcer_busy


func play_sfx(
	sfx_id: String,
	path: String = "",
	volume_db: float = 0.0,
	pitch_scale: float = 1.0
) -> bool:
	last_sfx_id = sfx_id
	if _sfx_pool.is_empty():
		return false
	var player: AudioStreamPlayer = _pick_sfx_player()
	player.volume_db = volume_db
	player.pitch_scale = clampf(pitch_scale, 0.25, 4.0)
	var stream: AudioStream = _load_stream_safe(path)
	if stream == null or is_dummy_driver():
		return true
	player.stream = stream
	player.play()
	return true


func play_music_stems(
	stem0_path: String,
	stem1_path: String = "",
	base_db: float = -6.0
) -> void:
	if _music_stems.size() < MUSIC_STEM_COUNT:
		return
	var s0: AudioStream = _load_stream_safe(stem0_path)
	var s1: AudioStream = _load_stream_safe(stem1_path)
	_music_stems[0].volume_db = base_db
	_music_stems[1].volume_db = -80.0
	if is_dummy_driver():
		return
	if s0 != null:
		_music_stems[0].stream = s0
		_music_stems[0].play(0.0)
	if s1 != null:
		_music_stems[1].stream = s1
		_music_stems[1].play(0.0)


func set_stem_volume(stem_index: int, volume_db: float) -> void:
	if stem_index < 0 or stem_index >= _music_stems.size():
		return
	_music_stems[stem_index].volume_db = volume_db


func stop_music() -> void:
	for stem: AudioStreamPlayer in _music_stems:
		stem.stop()


func queue_announcer(
	clip_id: String,
	path: String = "",
	ttl_ms: int = DEFAULT_TTL_MS,
	duration_sec: float = 1.2,
	now_ms_override: int = -1
) -> void:
	var now_ms: int = now_ms_override if now_ms_override >= 0 else Time.get_ticks_msec()
	_announcer_queue.append({
		"id": clip_id,
		"path": path,
		"queued_at_ms": now_ms,
		"ttl_ms": maxi(0, ttl_ms),
		"duration_sec": maxf(0.05, duration_sec),
	})
	if not _announcer_busy:
		_pump_announcer_queue(now_ms)


func advance_announcer_timer(delta: float, now_ms_override: int = -1) -> void:
	if not _announcer_busy:
		return
	_announcer_timer_remaining -= maxf(delta, 0.0)
	if _announcer_timer_remaining <= 0.0:
		_announcer_busy = false
		_announcer_timer_remaining = 0.0
		var now_ms: int = now_ms_override if now_ms_override >= 0 else Time.get_ticks_msec()
		_pump_announcer_queue(now_ms)


func clear_announcer_queue() -> void:
	_announcer_queue.clear()
	_announcer_busy = false
	_announcer_timer_remaining = 0.0
	if _announcer_player != null:
		_announcer_player.stop()


func reset_for_tests() -> void:
	clear_announcer_queue()
	dropped_announcer_count = 0
	played_announcer_ids.clear()
	last_sfx_id = ""


func _setup_players() -> void:
	for i: int in range(SFX_POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.name = "SFX_%d" % i
		add_child(p)
		_sfx_pool.append(p)
	for i: int in range(MUSIC_STEM_COUNT):
		var m := AudioStreamPlayer.new()
		m.name = "MusicStem_%d" % i
		add_child(m)
		_music_stems.append(m)
	_announcer_player = AudioStreamPlayer.new()
	_announcer_player.name = "Announcer"
	add_child(_announcer_player)


func _pick_sfx_player() -> AudioStreamPlayer:
	for i: int in range(_sfx_pool.size()):
		var idx: int = (_sfx_cursor + i) % _sfx_pool.size()
		var candidate: AudioStreamPlayer = _sfx_pool[idx]
		if not candidate.playing:
			_sfx_cursor = (idx + 1) % _sfx_pool.size()
			return candidate
	var fallback: AudioStreamPlayer = _sfx_pool[_sfx_cursor]
	_sfx_cursor = (_sfx_cursor + 1) % _sfx_pool.size()
	return fallback


func _pump_announcer_queue(now_ms: int) -> void:
	while not _announcer_queue.is_empty():
		var item: Dictionary = _announcer_queue.pop_front()
		var age_ms: int = now_ms - int(item["queued_at_ms"])
		if age_ms > int(item["ttl_ms"]):
			dropped_announcer_count += 1
			announcer_dropped.emit(str(item["id"]))
			continue
		var clip_id: String = str(item["id"])
		var duration: float = float(item["duration_sec"])
		var stream: AudioStream = _load_stream_safe(str(item["path"]))
		if stream != null and not is_dummy_driver():
			_announcer_player.stream = stream
			_announcer_player.play()
			var stream_len: float = stream.get_length()
			if stream_len > 0.0:
				duration = stream_len
		_announcer_busy = true
		_announcer_timer_remaining = duration
		played_announcer_ids.append(clip_id)
		announcer_started.emit(clip_id)
		return


func _load_stream_safe(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if _stream_cache.has(path):
		return _stream_cache[path] as AudioStream
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = ResourceLoader.load(path)
	if res is AudioStream:
		_stream_cache[path] = res
		return res as AudioStream
	return null
