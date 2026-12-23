# PROTOCOL-v3 — PULSE STRIKE Single-Source-of-Truth Network Contract

**Version**: `3.0.0`  
**Topology**: Direct **Android TV (Godot 4.8 Authoritative Host)** ↔ **1–4 Android Phone Controllers (Kotlin Native)** over local Wi-Fi LAN (1-hop, target 1–4 ms). Zero external hub server.

---

## 1. LAN Auto-Discovery (UDP Broadcast Beacon + QR Fallback)

### 1.1. UDP Broadcast Beacon
- **Port**: UDP `8096` (`BEACON_PORT`)
- **Direction**: TV Host broadcasts to `255.255.255.255:8096` (and active WLAN subnet broadcast) every **`1000 ms`** (`1 Hz`), and also replies unicast immediately upon receiving a probe datagram `"PULSE_DISCOVER"` on `:8096`.
- **Interface Selection (TV Host)**: Prefer active IPv4 WLAN/Ethernet interface (`wlan0`/`eth0`); exclude `127.0.0.1`, link-local `169.254.x.x`, and VPN/tunnel interfaces (`tun*`/`wg*`/`ppp*`).
- **Controller Listener**: Acquire `WifiManager.MulticastLock` while on discovery screen; bind UDP `8096` with `SO_REUSEADDR = true`; deduplicate hosts by `(tv_ip, ws_port)` with expiry TTL **`3500 ms`**.

```json
{
  "magic": "PULSE_STRIKE_BEACON",
  "v": 3,
  "room_code": "PS42",
  "host_name": "LivingRoom-TV",
  "tv_ip": "192.168.1.50",
  "ws_port": 8095,
  "ws_path": "/ws/ctrl",
  "players_count": 1,
  "max_players": 4,
  "room_state": "LOBBY",
  "ts": 1734938900123
}
```

### 1.2. QR Code & Manual Fallback
- **QR URI**: `pulsestrike://<tv-ip>:<ws_port>?room=<XXXX>` (e.g., `pulsestrike://192.168.1.50:8095?room=PS42`).
- **Regex**: `^pulsestrike://([0-9]{1,3}(?:\.[0-9]{1,3}){3}):([0-9]{1,5})\?room=([A-Z0-9]{4})$`
- **Manual Input**: Editable `IP:Port` (default `8095`) + `Room Code` persisted in `SharedPreferences`.

---

## 2. WebSocket Transport & Uniform Envelope

- **Endpoint**: `ws://<tv-ip>:8095/ws/ctrl` (Godot `TCPServer` accepts raw stream → `WebSocketPeer.accept_stream()`).
- **Socket Option**: `TCP_NODELAY = true` on both TV Host and Android Controller.
- **Format**: UTF-8 JSON text frame with mandatory 6-field envelope:

```json
{
  "v": 3,
  "type": "AIM",
  "ts": 1734938908123,
  "seq": 1042,
  "player_id": "P1",
  "payload": {}
}
```

| Field | Type | Rule |
|---|---|---|
| `v` | `int` | Must be `3`. Mismatch closes with WS code `4003`. |
| `type` | `string` | `UPPER_SNAKE_CASE` event name. |
| `ts` | `int64` | Sender epoch milliseconds. |
| `seq` | `uint64` | Monotonically increasing per connection starting at `1`. Out-of-order `AIM` (`seq <= last_aim_seq`) is dropped. |
| `player_id` | `string \| null` | `"P1" \| "P2" \| "P3" \| "P4"` after `WELCOME`; `null` on `HELLO` and global `STATE_SYNC`. |
| `payload` | `object` | Always a JSON object (`{}` if empty, never `null`). |

---

## 3. Event Catalog

### 3.1. Controller → TV Host (13 Events)

| `type` | Channel | Payload Schema | Validation & Behavior |
|---|---|---|---|
| `HELLO` | Reliable FIFO | `{"name": string, "device_id": string, "reconnect_token": string?, "room_code": string?}` | Mandatory first frame within `3000 ms`. Host assigns/reclaims slot and replies `WELCOME` + `STATE_SYNC` + `HUD_SYNC`. |
| `AIM` | Conflated (1-slot) | `{"nx": float, "ny": float, "raw_q_valid": bool}` | Sent at **60 Hz** (`16.67 ms`). Host rejects `NaN`/`Inf`, clamps `nx, ny` to `[0.0, 1.0]`. |
| `FIRE_START` | Reliable FIFO | `{"shot_seq": uint32}` | Trigger pressed (`ACTION_DOWN`). Single-shot fires once; `smg` enters continuous auto-fire loop on Host until `FIRE_STOP`. |
| `FIRE_STOP` | Reliable FIFO | `{"shot_seq": uint32}` | Trigger released (`ACTION_UP` / `ACTION_CANCEL` / `onPause`). Stops `smg` auto-fire. |
| `RELOAD` | Reliable FIFO | `{"source": "button" \| "tilt"}` | Starts weapon reload cycle on Host for `player_id`. |
| `WEAPON_SELECT` | Reliable FIFO | `{"weapon": "pistol" \| "shotgun" \| "smg" \| "rail"}` | Switches weapon (valid in `LOBBY`, `PLAYING`, `BLITZ_INTERMISSION`). |
| `OVERDRIVE_TRIGGER` | Reliable FIFO | `{}` | Activates Shared Overdrive (Bullet Time `0.4x`, `5.0s`) when `overdrive_pct >= 100.0`. |
| `CALIB_START` | Reliable FIFO | `{}` | Requests Single Calibration Lock. Valid only in `LOBBY` when `active_calib_player == null`. |
| `CALIB_CAPTURE` | Reliable FIFO | `{"step": int, "fit_ok": bool?, "residual": float?, "reason": string?}` | Sent when player shoots active calibration dot `0..4`. On `step == 4`, controller includes affine fit result so Host publishes `CALIB_RESULT`. |
| `CALIB_CANCEL` | Reliable FIFO | `{"reason": "user_abort" \| "backgrounded" \| "timeout"}` | Releases calibration lock and returns TV to `LOBBY`. |
| `RECENTER` | Reliable FIFO | `{}` | Notifies Host of 1-tap quick re-center; Host snaps crosshair to `(0.5, 0.5)` immediately without LERP lag. |
| `SETTINGS_UPDATE` | Reliable FIFO | `{"sensitivity": float, "deadzone_deg": float, "curve_gamma": float, "tilt_reload_enabled": bool, "haptics_enabled": bool}` | Stores per-player preferences. |
| `PING` | Reliable FIFO | `{"client_ts": int64}` | Sent every `2000 ms`. |

### 3.2. TV Host → Controller (7 Events)

| `type` | Target | Payload Schema | Behavior |
|---|---|---|---|
| `WELCOME` | Unicast | `{"player_id": "P1"\|"P2"\|"P3"\|"P4", "color_hex": string, "reconnect_token": string, "room_code": string, "room_state": string, "calib_points": [{"step":0,"nx":0.50,"ny":0.50,"label":"CENTER"}, ...]}` | Authoritative slot assignment, neon color, reconnect token, and 5-point calibration table. |
| `STATE_SYNC` | Broadcast (`player_id: null`) | `{"state": "LOBBY"\|"CALIBRATING"\|"COUNTDOWN"\|"PLAYING"\|"BLITZ_INTERMISSION"\|"RESULTS", "mode": "operation"\|"party_blitz", "stage": int, "active_calib_player": string?}` | Broadcast on every global state transition and unicast after `WELCOME`. |
| `HUD_SYNC` | Unicast | `{"weapon": "pistol"\|"shotgun"\|"smg"\|"rail", "ammo": int, "max_ammo": int, "reloading": bool, "overdrive_pct": float, "shield": int, "score": int, "combo": int}` | Authoritative controller HUD state; sent on-change (max `10 Hz` during SMG auto-fire). |
| `CALIB_PROMPT` | Unicast | `{"step": int, "target_nx": float, "target_ny": float, "label": string}` | Guides controller UI in lockstep with TV calibration target `0..4`. |
| `CALIB_RESULT` | Unicast | `{"ok": bool, "reason": string}` | `"OK"`, `"CALIB_BUSY_OTHER_PLAYER"`, `"INVALID_STATE"`, `"STEP_MISMATCH"`, `"SINGULAR_MATRIX"`, `"HIGH_RESIDUAL"`, `"NON_FINITE_INPUT"`, `"ABORTED_BY_HOST"`. |
| `HAPTIC` | Unicast | `{"pattern": "fire_pistol"\|"fire_shotgun"\|"fire_smg"\|"fire_rail"\|"hit"\|"crit"\|"hazard"\|"damage"\|"empty"\|"reload_done"\|"overdrive"}` | Triggers device `VibrationEffect`. |
| `PONG` | Unicast | `{"client_ts": int64, "server_ts": int64}` | Immediate reply to `PING`. |

---

## 4. Official 5-Point Calibration Coordinates (Row-Major Z-Order)

Sent authoritatively by TV Host inside `WELCOME.payload.calib_points`:

| `step` | `label` | `nx` | `ny` |
|---|---|---|---|
| `0` | `CENTER` | `0.50` | `0.50` |
| `1` | `TOP_LEFT` | `0.05` | `0.05` |
| `2` | `TOP_RIGHT` | `0.95` | `0.05` |
| `3` | `BOTTOM_LEFT` | `0.05` | `0.95` |
| `4` | `BOTTOM_RIGHT` | `0.95` | `0.95` |

---

## 5. Slot Lifecycle, Reconnect & Concurrency Safety

1. **Fixed 4-Player Palette**:
   - `P1`: `#22D3EE` (Cyan) · `P2`: `#E879F9` (Magenta) · `P3`: `#4ADE80` (Emerald) · `P4`: `#FBBF24` (Amber Gold)
2. **Slot States**: `FREE` | `CONNECTED` | `DISCONNECTED_GRACE`.
   - Reclaim via matching `(reconnect_token, device_id)` preserves score, weapon, ammo, combo.
   - Duplicate `device_id` on an active slot evicts the old peer with WS close code **`4002`** (`SESSION_REPLACED`) and increments `session_epoch`.
   - Full room rejects with WS close code **`4001`** (`ROOM_FULL`).
   - Grace window: **`3000 ms`** in `LOBBY`/`RESULTS`, **`15000 ms`** in `PLAYING`/`COUNTDOWN`/`BLITZ_INTERMISSION`.
3. **Heartbeat & Fail-Safe Firing**:
   - Host disconnects silent peer after **`5000 ms`** (`4004 HEARTBEAT_TIMEOUT`) and synthesizes internal `FIRE_STOP` so SMG never jams firing.
   - Controller closes half-open socket after **`6000 ms`** without frames, resets local `isFiring = false`, and reconnects with exponential backoff (`250ms → 500ms → 1s → 2s → 4s`).
4. **Anti-Race Calibration Lock**:
   - **Never auto-start on `HELLO` / player join.**
   - `CALIB_START` locks `active_calib_player` and hides Lobby/HUD (`CanvasLayer 100`).
   - `COUNTDOWN` cannot start while `active_calib_player != null`.
   - If `active_calib_player` disconnects, lock is released automatically and TV returns to `LOBBY`.
