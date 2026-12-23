class_name UdpBeacon
extends RefCounted
## LAN auto-discovery UDP beacon (:8096) with 1Hz broadcast and immediate PULSE_DISCOVER reply.

const DEFAULT_BEACON_PORT: int = 8096
const BROADCAST_INTERVAL_SEC: float = 1.0
const DISCOVER_MAGIC: String = "PULSE_DISCOVER"
const BEACON_MAGIC: String = "PULSE_STRIKE_BEACON"

var _server: UDPServer = UDPServer.new()
var _tx_udp: PacketPeerUDP = PacketPeerUDP.new()
var _beacon_port: int = DEFAULT_BEACON_PORT
var _running: bool = false
var _elapsed: float = 0.0
var _cached_ip: String = ""


func start(port: int = DEFAULT_BEACON_PORT) -> Error:
	stop()
	_beacon_port = port
	_elapsed = 0.0
	_cached_ip = select_lan_ipv4()
	var err: Error = _server.listen(_beacon_port, "*")
	if err != OK:
		return err
	_tx_udp.set_broadcast_enabled(true)
	_running = true
	return OK


func stop() -> void:
	if _running:
		_server.stop()
	_tx_udp.close()
	_running = false


func is_running() -> bool:
	return _running


func get_port() -> int:
	return _beacon_port


func poll(delta: float, beacon_info: Dictionary) -> void:
	if not _running:
		return
	_server.poll()
	while _server.is_connection_available():
		var peer: PacketPeerUDP = _server.take_connection()
		if peer == null:
			continue
		var raw: PackedByteArray = peer.get_packet()
		var text: String = raw.get_string_from_utf8().strip_edges()
		if text == DISCOVER_MAGIC:
			var payload: Dictionary = build_beacon_payload(beacon_info, _cached_ip)
			var bytes: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
			peer.put_packet(bytes)

	_elapsed += maxf(delta, 0.0)
	if _elapsed >= BROADCAST_INTERVAL_SEC:
		_elapsed = fmod(_elapsed, BROADCAST_INTERVAL_SEC)
		broadcast_now(beacon_info)


func broadcast_now(beacon_info: Dictionary) -> Error:
	if not _running:
		return ERR_UNCONFIGURED
	_tx_udp.set_broadcast_enabled(true)
	var err: Error = _tx_udp.set_dest_address("255.255.255.255", _beacon_port)
	if err != OK:
		return err
	if _cached_ip.is_empty() or _cached_ip == "127.0.0.1":
		_cached_ip = select_lan_ipv4()
	var payload: Dictionary = build_beacon_payload(beacon_info, _cached_ip)
	var bytes: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
	return _tx_udp.put_packet(bytes)


static func build_beacon_payload(info: Dictionary, fallback_ip: String = "") -> Dictionary:
	var ip_str: String = str(info.get("tv_ip", ""))
	if ip_str.is_empty():
		ip_str = fallback_ip if not fallback_ip.is_empty() else select_lan_ipv4()
	return {
		"magic": BEACON_MAGIC,
		"v": WsProtocol.PROTOCOL_VERSION,
		"room_code": str(info.get("room_code", "PS01")),
		"host_name": str(info.get("host_name", "PULSE-TV")),
		"tv_ip": ip_str,
		"ws_port": int(info.get("ws_port", 8095)),
		"ws_path": "/ws/ctrl",
		"players_count": int(info.get("players_count", 0)),
		"max_players": 4,
		"room_state": str(info.get("room_state", "LOBBY")),
		"ts": WsProtocol.now_ms(),
	}


static func select_lan_ipv4(interfaces: Array = []) -> String:
	var ifaces: Array = interfaces if not interfaces.is_empty() else IP.get_local_interfaces()
	var preferred: String = ""
	var fallback: String = ""
	for iface_v: Variant in ifaces:
		if typeof(iface_v) != TYPE_DICTIONARY:
			continue
		var iface: Dictionary = iface_v
		var if_name: String = str(iface.get("name", "")).to_lower()
		if _is_excluded_interface(if_name):
			continue
		var addrs: Variant = iface.get("addresses", [])
		for addr_v: Variant in addrs:
			var addr: String = str(addr_v)
			if not _is_valid_lan_ipv4(addr):
				continue
			if _is_preferred_interface(if_name):
				if preferred.is_empty():
					preferred = addr
			elif fallback.is_empty():
				fallback = addr
	if not preferred.is_empty():
		return preferred
	if not fallback.is_empty():
		return fallback
	if interfaces.is_empty():
		for addr: String in IP.get_local_addresses():
			if _is_valid_lan_ipv4(addr):
				return addr
	return "127.0.0.1"


static func _is_excluded_interface(if_name: String) -> bool:
	var excluded: Array[String] = [
		"lo", "tun", "wg", "ppp", "docker", "br-", "veth", "virbr", "tailscale", "utun"
	]
	for prefix: String in excluded:
		if if_name.begins_with(prefix):
			return true
	return false


static func _is_preferred_interface(if_name: String) -> bool:
	for prefix: String in ["wlan", "wlp", "eth", "en", "eno", "enp"]:
		if if_name.begins_with(prefix):
			return true
	return false


static func _is_valid_lan_ipv4(addr: String) -> bool:
	if addr.contains(":") or addr.is_empty():
		return false
	if addr.begins_with("127.") or addr.begins_with("169.254.") or addr == "0.0.0.0":
		return false
	var parts: PackedStringArray = addr.split(".")
	if parts.size() != 4:
		return false
	for p: String in parts:
		if not p.is_valid_int():
			return false
		var n: int = p.to_int()
		if n < 0 or n > 255:
			return false
	return true
