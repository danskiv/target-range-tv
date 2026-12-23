package com.danskiv.pulsestrike.network

import org.json.JSONArray
import org.json.JSONObject

/**
 * Single-source-of-truth Protocol v3 contract: envelope builder/parser,
 * all 13 Controller -> TV events, all 7 TV -> Controller events,
 * UDP beacon parser, and QR URI parser.
 */
object ProtocolV3 {
    const val PROTOCOL_VERSION = 3
    const val DEFAULT_WS_PORT = 8095
    const val WS_PATH = "/ws/ctrl"
    const val BEACON_PORT = 8096
    const val BEACON_MAGIC = "PULSE_STRIKE_BEACON"
    const val DISCOVER_PROBE = "PULSE_DISCOVER"
    const val BEACON_TTL_MS = 3500L

    val PLAYER_COLORS = mapOf(
        "P1" to "#22D3EE",
        "P2" to "#E879F9",
        "P3" to "#4ADE80",
        "P4" to "#FBBF24"
    )

    val WEAPON_IDS = listOf("pistol", "shotgun", "smg", "rail")

    private val QR_URI_REGEX =
        Regex("^pulsestrike://([0-9]{1,3}(?:\\.[0-9]{1,3}){3}):([0-9]{1,5})\\?room=([A-Z0-9]{4})$")

    data class QrTarget(
        val ip: String,
        val port: Int,
        val roomCode: String
    )

    data class CalibPoint(
        val step: Int,
        val nx: Double,
        val ny: Double,
        val label: String
    )

    val DEFAULT_CALIB_POINTS = listOf(
        CalibPoint(0, 0.50, 0.50, "CENTER"),
        CalibPoint(1, 0.05, 0.05, "TOP_LEFT"),
        CalibPoint(2, 0.95, 0.05, "TOP_RIGHT"),
        CalibPoint(3, 0.05, 0.95, "BOTTOM_LEFT"),
        CalibPoint(4, 0.95, 0.95, "BOTTOM_RIGHT")
    )

    data class DiscoveredHost(
        val roomCode: String,
        val hostName: String,
        val tvIp: String,
        val wsPort: Int,
        val wsPath: String,
        val playersCount: Int,
        val maxPlayers: Int,
        val roomState: String,
        val ts: Long,
        val lastSeenLocalMs: Long
    ) {
        val key: String get() = "$tvIp:$wsPort"
    }

    sealed class TvMessage {
        data class Welcome(
            val playerId: String,
            val colorHex: String,
            val reconnectToken: String,
            val roomCode: String,
            val roomState: String,
            val calibPoints: List<CalibPoint>
        ) : TvMessage()

        data class StateSync(
            val state: String,
            val mode: String,
            val stage: Int,
            val activeCalibPlayer: String?
        ) : TvMessage()

        data class HudSync(
            val weapon: String,
            val ammo: Int,
            val maxAmmo: Int,
            val reloading: Boolean,
            val overdrivePct: Double,
            val shield: Int,
            val score: Int,
            val combo: Int
        ) : TvMessage()

        data class CalibPrompt(
            val step: Int,
            val targetNx: Double,
            val targetNy: Double,
            val label: String
        ) : TvMessage()

        data class CalibResult(
            val ok: Boolean,
            val reason: String
        ) : TvMessage()

        data class Haptic(
            val pattern: String
        ) : TvMessage()

        data class Pong(
            val clientTs: Long,
            val serverTs: Long
        ) : TvMessage()
    }

    data class ParsedEnvelope(
        val v: Int,
        val type: String,
        val ts: Long,
        val seq: Long,
        val playerId: String?,
        val payload: JSONObject
    )

    fun parseQrUri(uri: String?): QrTarget? {
        val trimmed = uri?.trim() ?: return null
        val match = QR_URI_REGEX.matchEntire(trimmed) ?: return null
        val ip = match.groupValues[1]
        val portStr = match.groupValues[2]
        val roomCode = match.groupValues[3]

        val octets = ip.split(".")
        if (octets.size != 4) return null
        for (octet in octets) {
            val value = octet.toIntOrNull() ?: return null
            if (value !in 0..255) return null
        }

        val port = portStr.toIntOrNull() ?: return null
        if (port !in 1..65535) return null

        return QrTarget(ip = ip, port = port, roomCode = roomCode)
    }

    fun parseBeacon(jsonStr: String, localNowMs: Long = System.currentTimeMillis()): DiscoveredHost? {
        return try {
            val obj = JSONObject(jsonStr)
            if (obj.optString("magic", "") != BEACON_MAGIC) return null
            if (obj.optInt("v", -1) != PROTOCOL_VERSION) return null
            val tvIp = optNullableString(obj, "tv_ip")?.takeIf { it.isNotBlank() } ?: return null
            val wsPort = obj.optInt("ws_port", DEFAULT_WS_PORT)
            if (wsPort !in 1..65535) return null

            DiscoveredHost(
                roomCode = optNullableString(obj, "room_code") ?: "----",
                hostName = optNullableString(obj, "host_name") ?: "Pulse TV",
                tvIp = tvIp,
                wsPort = wsPort,
                wsPath = optNullableString(obj, "ws_path") ?: WS_PATH,
                playersCount = obj.optInt("players_count", 0),
                maxPlayers = obj.optInt("max_players", 4),
                roomState = optNullableString(obj, "room_state") ?: "LOBBY",
                ts = obj.optLong("ts", 0L),
                lastSeenLocalMs = localNowMs
            )
        } catch (_: Exception) {
            null
        }
    }

    fun buildEnvelope(
        type: String,
        seq: Long,
        playerId: String?,
        payload: JSONObject = JSONObject(),
        ts: Long = System.currentTimeMillis()
    ): String {
        val root = JSONObject()
        root.put("v", PROTOCOL_VERSION)
        root.put("type", type)
        root.put("ts", ts)
        root.put("seq", seq)
        root.put("player_id", playerId ?: JSONObject.NULL)
        root.put("payload", payload)
        return root.toString()
    }

    // --- 13 Controller -> TV Event Builders ---

    fun buildHello(
        seq: Long,
        name: String,
        deviceId: String,
        reconnectToken: String? = null,
        roomCode: String? = null,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply {
            put("name", name)
            put("device_id", deviceId)
            put("reconnect_token", reconnectToken ?: JSONObject.NULL)
            put("room_code", roomCode ?: JSONObject.NULL)
        }
        return buildEnvelope("HELLO", seq, null, payload, ts)
    }

    fun buildAim(
        seq: Long,
        playerId: String,
        nx: Double,
        ny: Double,
        rawQValid: Boolean,
        ts: Long = System.currentTimeMillis()
    ): String {
        val safeNx = if (nx.isFinite()) nx.coerceIn(0.0, 1.0) else 0.5
        val safeNy = if (ny.isFinite()) ny.coerceIn(0.0, 1.0) else 0.5
        val payload = JSONObject().apply {
            put("nx", safeNx)
            put("ny", safeNy)
            put("raw_q_valid", rawQValid)
        }
        return buildEnvelope("AIM", seq, playerId, payload, ts)
    }

    fun buildFireStart(
        seq: Long,
        playerId: String,
        shotSeq: Long,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply { put("shot_seq", shotSeq) }
        return buildEnvelope("FIRE_START", seq, playerId, payload, ts)
    }

    fun buildFireStop(
        seq: Long,
        playerId: String,
        shotSeq: Long,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply { put("shot_seq", shotSeq) }
        return buildEnvelope("FIRE_STOP", seq, playerId, payload, ts)
    }

    fun buildReload(
        seq: Long,
        playerId: String,
        source: String,
        ts: Long = System.currentTimeMillis()
    ): String {
        val validSource = if (source == "tilt") "tilt" else "button"
        val payload = JSONObject().apply { put("source", validSource) }
        return buildEnvelope("RELOAD", seq, playerId, payload, ts)
    }

    fun buildWeaponSelect(
        seq: Long,
        playerId: String,
        weapon: String,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply { put("weapon", weapon) }
        return buildEnvelope("WEAPON_SELECT", seq, playerId, payload, ts)
    }

    fun buildOverdriveTrigger(
        seq: Long,
        playerId: String,
        ts: Long = System.currentTimeMillis()
    ): String = buildEnvelope("OVERDRIVE_TRIGGER", seq, playerId, JSONObject(), ts)

    fun buildCalibStart(
        seq: Long,
        playerId: String,
        ts: Long = System.currentTimeMillis()
    ): String = buildEnvelope("CALIB_START", seq, playerId, JSONObject(), ts)

    fun buildCalibCapture(
        seq: Long,
        playerId: String,
        step: Int,
        fitOk: Boolean? = null,
        residual: Double? = null,
        reason: String? = null,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply {
            put("step", step)
            if (fitOk != null) put("fit_ok", fitOk)
            if (residual != null && residual.isFinite()) put("residual", residual)
            if (reason != null) put("reason", reason)
        }
        return buildEnvelope("CALIB_CAPTURE", seq, playerId, payload, ts)
    }

    fun buildCalibCancel(
        seq: Long,
        playerId: String,
        reason: String,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply { put("reason", reason) }
        return buildEnvelope("CALIB_CANCEL", seq, playerId, payload, ts)
    }

    fun buildRecenter(
        seq: Long,
        playerId: String,
        ts: Long = System.currentTimeMillis()
    ): String = buildEnvelope("RECENTER", seq, playerId, JSONObject(), ts)

    fun buildSettingsUpdate(
        seq: Long,
        playerId: String,
        sensitivity: Double,
        deadzoneDeg: Double,
        curveGamma: Double,
        tiltReloadEnabled: Boolean,
        hapticsEnabled: Boolean,
        ts: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply {
            put("sensitivity", sensitivity)
            put("deadzone_deg", deadzoneDeg)
            put("curve_gamma", curveGamma)
            put("tilt_reload_enabled", tiltReloadEnabled)
            put("haptics_enabled", hapticsEnabled)
        }
        return buildEnvelope("SETTINGS_UPDATE", seq, playerId, payload, ts)
    }

    fun buildPing(
        seq: Long,
        playerId: String?,
        clientTs: Long = System.currentTimeMillis()
    ): String {
        val payload = JSONObject().apply { put("client_ts", clientTs) }
        return buildEnvelope("PING", seq, playerId, payload, clientTs)
    }

    // --- Envelope & 7 TV -> Controller Event Parsers ---

    fun parseEnvelope(jsonStr: String): ParsedEnvelope? {
        return try {
            val root = JSONObject(jsonStr)
            if (!root.has("v") || !root.has("type") || !root.has("ts") || !root.has("seq") || !root.has("payload")) {
                return null
            }
            val v = root.getInt("v")
            if (v != PROTOCOL_VERSION) return null
            val type = root.getString("type")
            val ts = root.getLong("ts")
            val seq = root.getLong("seq")
            val playerId = optNullableString(root, "player_id")
            val payload = root.optJSONObject("payload") ?: return null
            ParsedEnvelope(v, type, ts, seq, playerId, payload)
        } catch (_: Exception) {
            null
        }
    }

    fun parseTvMessage(jsonStr: String): TvMessage? {
        val env = parseEnvelope(jsonStr) ?: return null
        val p = env.payload
        return try {
            when (env.type) {
                "WELCOME" -> {
                    val playerId = optNullableString(p, "player_id") ?: return null
                    val colorHex = optNullableString(p, "color_hex")
                        ?: (PLAYER_COLORS[playerId] ?: "#22D3EE")
                    val reconnectToken = optNullableString(p, "reconnect_token") ?: ""
                    val roomCode = optNullableString(p, "room_code") ?: ""
                    val roomState = optNullableString(p, "room_state") ?: "LOBBY"
                    val pointsArr = p.optJSONArray("calib_points")
                    val calibPoints = parseCalibPoints(pointsArr)
                    TvMessage.Welcome(
                        playerId = playerId,
                        colorHex = colorHex,
                        reconnectToken = reconnectToken,
                        roomCode = roomCode,
                        roomState = roomState,
                        calibPoints = calibPoints
                    )
                }

                "STATE_SYNC" -> {
                    val state = optNullableString(p, "state") ?: return null
                    val mode = optNullableString(p, "mode") ?: "operation"
                    val stage = p.optInt("stage", 1)
                    val activeCalib = optNullableString(p, "active_calib_player")
                    TvMessage.StateSync(
                        state = state,
                        mode = mode,
                        stage = stage,
                        activeCalibPlayer = activeCalib
                    )
                }

                "HUD_SYNC" -> {
                    TvMessage.HudSync(
                        weapon = optNullableString(p, "weapon") ?: "pistol",
                        ammo = p.optInt("ammo", 0),
                        maxAmmo = p.optInt("max_ammo", 8),
                        reloading = p.optBoolean("reloading", false),
                        overdrivePct = p.optDouble("overdrive_pct", 0.0),
                        shield = p.optInt("shield", 100),
                        score = p.optInt("score", 0),
                        combo = p.optInt("combo", 0)
                    )
                }

                "CALIB_PROMPT" -> {
                    TvMessage.CalibPrompt(
                        step = p.getInt("step"),
                        targetNx = p.getDouble("target_nx"),
                        targetNy = p.getDouble("target_ny"),
                        label = optNullableString(p, "label") ?: "CENTER"
                    )
                }

                "CALIB_RESULT" -> {
                    TvMessage.CalibResult(
                        ok = p.getBoolean("ok"),
                        reason = optNullableString(p, "reason") ?: "OK"
                    )
                }

                "HAPTIC" -> {
                    val pattern = optNullableString(p, "pattern") ?: return null
                    TvMessage.Haptic(pattern = pattern)
                }

                "PONG" -> {
                    TvMessage.Pong(
                        clientTs = p.getLong("client_ts"),
                        serverTs = p.getLong("server_ts")
                    )
                }

                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun parseCalibPoints(arr: JSONArray?): List<CalibPoint> {
        if (arr == null || arr.length() == 0) return DEFAULT_CALIB_POINTS
        val out = ArrayList<CalibPoint>(arr.length())
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            out.add(
                CalibPoint(
                    step = item.optInt("step", i),
                    nx = item.optDouble("nx", 0.5),
                    ny = item.optDouble("ny", 0.5),
                    label = optNullableString(item, "label") ?: "CENTER"
                )
            )
        }
        return if (out.size == 5) out else DEFAULT_CALIB_POINTS
    }

    private fun optNullableString(obj: JSONObject, key: String): String? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val value = obj.opt(key) ?: return null
        if (value === JSONObject.NULL) return null
        return value.toString()
    }
}
