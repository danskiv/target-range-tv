# TECH-SPEC-v3 — PULSE STRIKE Architecture & Build Specification

**Version**: `3.0.0-alpha`  
**Build Host Verified**: Linux ARM64 (`aarch64`), Ubuntu 24.04, JDK 17 (`/usr/lib/jvm/java-17-openjdk-arm64`), Godot `4.8.stable` (`/home/ubuntu/.local/bin/godot4`), Native ARM64 Android SDK (`/home/ubuntu/.local/opt/android-arm64-tools/android-sdk`), `aapt2` ARM64 (`/home/ubuntu/.local/bin/aapt2-arm64`), `gdlint 4.8.0`, `xvfb-run` + Mesa `llvmpipe`.

---

## 1. TV Host Engine (`tv-godot/` — Godot 4.8)

### 1.1. Directory Layout & Autoload Order
Autoload order in `project.godot`:
1. `SaveStore` (`res://autoload/save_store.gd`) — Atomic JSON persistence at `user://save.json` (overridable via `--save-path=...` for tests).
2. `GameManager` (`res://autoload/game_manager.gd`) — Authoritative global state machine (`BOOT`, `LOBBY`, `CALIBRATING`, `COUNTDOWN`, `PLAYING`, `BLITZ_INTERMISSION`, `RESULTS`), roster `P1..P4`, weapon registry, calibration lock, overdrive meter.
3. `AudioDirector` (`res://autoload/audio_director.gd`) — 16× pooled SFX players, 2× synced music stems, FIFO announcer queue with TTL drop, `--audio-driver Dummy` safe (timer-driven queue, never deadlocks headless).
4. `NetHost` (`res://autoload/net_host.gd`) — Embedded `TCPServer` + `WebSocketPeer` on `:8095` (`/ws/ctrl`), `UDPServer`/broadcast beacon on `:8096`, `ws_protocol.gd` strict v3 parser/builder, slot lifecycle & heartbeat timeout.

Core modules:
- `core/combat_clock.gd`: `world_time_scale` (`1.0` normal, `0.4` Overdrive) decoupled from UI/aim `real_dt`.
- `core/object_pool.gd`: Pre-warmed node pools (`LaserTracerPool:32`, `ShatterParticlePool:24`, `FloatingDamagePool:32`, `ProjectilePool:24`, `DecalFlashPool:16`).
- `core/hit_resolver.gd`: Screen-space + 3D raycast hit resolver supporting pellet spread, weakpoint multipliers, front-shield blocking, pierce counts, and cover occlusion.
- `core/camera_rig.gd`: Parallax camera following mean connected player aim + decoupled `ShakePivot` trauma shake (shake never biases aim raycast).
- `core/player_slot.gd`: Per-player runtime state (ammo, reload timer, SMG auto-fire state, score, combo, stats).

### 1.2. Android TV 720p Mali GPU Hard Budget (60 FPS Mandatory)
- Viewport `1280×720`, stretch mode `canvas_items`, aspect `expand` (fully responsive 720p/1080p).
- Renderer: `gl_compatibility` (GLES3), `msaa_3d = 0`.
- **0 real-time shadow maps** (use blob shadow quads beneath enemies/boss).
- Max **1 `DirectionalLight3D`** + **1 pooled `OmniLight3D`** for explosions (no shadows).
- `WorldEnvironment` glow enabled ONLY on levels `2` and `3`; `ssao`, `ssr`, `sdfgi`, `volumetric_fog` strictly OFF.
- Use `CPUParticles3D` (pooled, `amount <= 14`) — avoid `GPUParticles3D` to prevent GLES3 shader stalls on older MiTV Mali drivers.
- Draw calls `<= 75`, triangles `<= 35,000`, active physics bodies `<= 25`, raycast ONLY on shot event (never per frame).

### 1.3. Export Preset & Verification
- `tv-godot/export_presets.cfg`: Android preset with `architectures/arm64-v8a=true` and `architectures/armeabi-v7a=true`, `gradle_build/use_gradle_build=false`, `permissions/internet=true`, `permissions/access_wifi_state=true`, `permissions/change_wifi_multicast_state=true`, Leanback TV compatibility.
- **3-Layer Automated Verification**:
  1. `godot4 --headless --audio-driver Dummy --path tv-godot -s res://tests/run_tests.gd` (exit code 0/1).
  2. `python3 tools/bot_harness.py` (spawns headless Godot + UDP discovery check + 4 async WS clients at 60 Hz + calibration + reconnect stress).
  3. `python3 tools/visual_audit.py` (`xvfb-run` 1280×720 capture of 5 key states + automated pixel/calibration corner check).

---

## 2. Mobile Controller APK (`controller-android/` — Kotlin + Gradle)

### 2.1. Module Layout
```text
controller-android/
├── settings.gradle.kts
├── build.gradle.kts
├── gradle.properties                 # android.aapt2FromMavenOverride=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk/build-tools/37.0.0/aapt2
├── app/
│   ├── build.gradle.kts              # Kotlin + OkHttp 4.12 + Coroutines + JUnit4
│   └── src/
│       ├── main/
│       │   ├── AndroidManifest.xml   # INTERNET, ACCESS_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE, VIBRATE (NO CAMERA unless QR scanner added)
│       │   └── java/com/danskiv/pulsestrike/
│       │       ├── math/AimMathEngine.kt       # Pure Kotlin JVM (0 android.* imports)
│       │       ├── math/Quaternion.kt          # Immutable unit quaternion & Vec3 math
│       │       ├── network/ProtocolV3.kt       # Exact v3 envelope & DTOs
│       │       ├── network/DiscoveryClient.kt  # UDP :8096 listener + MulticastLock + TTL 3.5s
│       │       ├── network/PulseWsClient.kt    # OkHttp WS + conflated 60Hz AIM + FIFO actions + backoff
│       │       ├── sensor/SensorTracker.kt     # TYPE_GAME_ROTATION_VECTOR (100Hz) -> AimMathEngine
│       │       ├── haptic/HapticEngine.kt      # 11 distinct VibrationEffect patterns
│       │       └── ui/TacticalGunActivity.kt   # Lobby discovery, 5-pt Calib UI, Tactical Gun HUD
│       └── test/
│           └── java/com/danskiv/pulsestrike/math/
│               └── AimMathEngineTest.kt        # 11 mandatory JVM unit tests
```

### 2.2. Quaternion 3D Raycast Math (`AimMathEngine.kt`)
1. **Sensor**: `TYPE_GAME_ROTATION_VECTOR` primary (6-axis, magnetometer-free), fallback `TYPE_ROTATION_VECTOR`.
2. **Validity & Hemisphere**: Reject `!isFinite()` or `||q|| < 1e-6` (`rawQValid = false`). Align sign: `if (qPrev.dot(qCurr) < 0) qCurr = -qCurr`.
3. **Relative Rotation & Grip-Free Local Basis**:
   - $q_{rel} = q_{ref}^{-1} \cdot q_{curr}$.
   - Local world-up $\hat{g}_{loc} = q_{ref}^{-1} \cdot (0, 0, 1) \cdot q_{ref}$.
   - From 5-point calibration (`step 0..4`), derive horizontal TV pitch axis $\vec{h}_{raw} = \frac{1}{2}((r_1+r_2)-(r_3+r_4))$, orthogonalize $\hat{u}_{loc} = \text{norm}(\vec{h}_{raw} - (\vec{h}_{raw}\cdot\hat{g}_{loc})\hat{g}_{loc})$, set $\hat{v}_{loc} = \hat{g}_{loc}$, $\hat{f}_{loc} = \text{norm}(\hat{u}_{loc} \times \hat{v}_{loc})$.
   - Rotate forward pointer $\vec{p} = q_{rel} \cdot \hat{f}_{loc} \cdot q_{rel}^{-1}$; gnomonic projection $u = \frac{\vec{p}\cdot\hat{u}_{loc}}{\max(\vec{p}\cdot\hat{f}_{loc}, 0.15)}$, $v = \frac{\vec{p}\cdot\hat{v}_{loc}}{\max(\vec{p}\cdot\hat{f}_{loc}, 0.15)}$.
   - Result: **0% gimbal lock**, **0% yaw ±180° wrap-around**, **wrist-roll invariant**.
4. **5-Point 2D Affine Least Squares (`Double`)**:
   - Solve $M = X^T X$ ($3\times 3$) with partial-pivoting Gaussian elimination.
   - Guards: all finite, $|\det(M)| \ge 10^{-6}$ (`SINGULAR_MATRIX`), $\max e_i \le 0.12$ & $\text{RMS}(e) \le 0.08$ (`HIGH_RESIDUAL`). Atomic commit preserves previous good calibration on failure.
5. **Filters & Gestures**:
   - **Auto Drift-Damping**: Active when `0.005°/s < ω < 0.35°/s` continuously for `>= 1200 ms`; gently slews $q_{ref}$ ($\tau \approx 4.0s$) so corner aim never creeps to center.
   - **Angular Deadzone**: Hysteresis `LOCKED` (`< 0.10°` locked) ↔ `TRACKING` (re-locks after `>= 80 ms` below `0.06°`).
   - **Quick Re-Center**: Resets $q_{ref} \leftarrow q_{curr}$ and offsets $(a_0, b_0)$ cleanly to `(0.50, 0.50)` without losing calibration scale.
   - **Sensitivity Curve**: Symmetric around `0.5`, default `sensitivity = 1.0`, `gamma = 1.15`, final clamp `[0.0, 1.0]`.
   - **Tilt-Down Reload**: Requires $\theta_{elev} < -42^\circ$ AND $\omega_{elev} < -140^\circ/\text{s}$, cooldown `1200 ms`, re-arm only after rising above `-25°`.

### 2.3. ARM64 Linux Gradle Build Configuration
- Always run with:
  ```bash
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64
  export ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk
  ```
- `gradle.properties` MUST set:
  ```properties
  android.aapt2FromMavenOverride=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk/build-tools/37.0.0/aapt2
  ```
