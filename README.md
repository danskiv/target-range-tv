# PULSE STRIKE v3.0

**Stylized Sci-Fi Tactical Light-Gun Arcade for Android TV & 1–4 Smartphones**  
*Version: `v3.0.0-alpha` · Direct TV-as-Host (Godot 4.8) + Native Motion Controller (Kotlin APK)*

---

## Ringkasan Arsitektur

**PULSE STRIKE v3.0** adalah rebuild total dari v1/v2 menjadi game light-gun arcade 3D **tanpa server hub eksternal**:

- **TV Host (`tv-godot/` — Godot 4.8 GLES3 Compatibility)**: Android TV langsung bertindak sebagai host otoritatif yang merender arena 3D *Cyber Hangar* pada **60 FPS** (dioptimalkan untuk GPU Mali 720p/1080p) sekaligus menjalankan embedded WebSocket server (`:8095/ws/ctrl`) dan UDP discovery beacon (`:8096`).
- **Mobile Controller (`controller-android/` — Kotlin + OkHttp)**: Aplikasi Android native untuk **1–4 pemain** (`P1` Cyan, `P2` Magenta, `P3` Emerald, `P4` Amber) dengan pelacakan gerak **Quaternion 3D Raycast** (`TYPE_GAME_ROTATION_VECTOR` 100 Hz, bebas gimbal lock), kalibrasi affine 5-titik, auto drift-damping, tilt-down reload, dan 11 pola haptik.
- **Konektivitas 1-Hop Wi-Fi LAN**: Auto-discovery otomatis via UDP broadcast `:8096` (`PULSE_STRIKE_BEACON`) dengan fallback QR (`pulsestrike://<tv-ip>:8095?room=<XXXX>`) dan input IP:Port manual.

---

## Fitur Utama

### Mode 1 — OPERATION: Stage 1 "Cyber Hangar" (Solo & 2–4P Co-op)
- **4 Senjata Data-Driven (`.tres`)**:
  - **Pulse Pistol** (`40` dmg, `1.5x` weakpoint, 8 mag, semi `5.0 Hz`)
  - **Scatter Shotgun** (`28×5` pellets, 4 mag, stagger perisai Aegis)
  - **Vector SMG** (`22` dmg, 24 mag, full-auto `11.0 Hz` tahan pelatuk)
  - **Rail Sniper** (`150` dmg, `2.2x` weakpoint, 3 mag, pierce 3 target + tembus perisai Aegis)
- **6 Entitas Musuh & Boss**: `ScoutDrone`, `CoverStriker` (Lock-On Ring interupsi), `AegisHeavy` (Front Energy Shield + Shoulder Weak Point), `EmpCore` (AoE chain blast + stun), `DecoyBot` (hologram `ALLY`, penalti bila tertembak), dan Boss **`ValkyrieMech`** (3 weak point, roket destruktibel, 2 fase).
- **Mekanik Co-op**: Scaling HP & Team Shield (`100/120/140/160` untuk `1P..4P`), **Crossfire Bonus** (`+50%` skor + `+12%` Overdrive saat 2+ pemain mengenai target sama), dan **Shared Overdrive** (Bullet Time `0.4x` selama `5.0s` sementara bidikan & laju tembak pemain tetap `1.0x` real-time).

### Mode 2 — PARTY BLITZ (Solo & 2–4P Versus, 3×25s)
1. **Color Clash (25s)**: Tembak target warna slot sendiri (`+100`) atau Gold neutral (`+250`); hindari warna lawan (`-50` penembak, `+50` pemilik) atau Red Glitch saat Solo.
2. **Quick Draw (25s)**: Tahan pelatuk saat `"HOLD FIRE..."` (tembak dini = `FALSE START` lock `1.5s`, `-100`), lalu adu refleks saat `"DRAW!"` (`+400` tercepat + tampilan waktu reaksi `ms`).
3. **Missile Rain (25s)**: Hujan roket menuju cyber deck (`+100` standar, `+300` Golden Warhead).
4. **3D Podium & Gelar Unik**: `APEX MARKSMAN`, `DEADEYE`, `TRIGGER HAPPY`, `SPEED DEMON`, `MISSILE BUSTER`, `PACIFIST`.

---

## Build di Linux ARM64 (`aarch64`)

### Prasyarat Toolchain
- Godot `4.8.stable` (`/home/ubuntu/.local/bin/godot4`) + Android export templates `4.8.stable`
- `gdlint` (`/home/ubuntu/.local/bin/gdlint`)
- OpenJDK 17 (`JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64`)
- Native ARM64 Android SDK (`ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk`) dengan `android.aapt2FromMavenOverride` di `controller-android/gradle.properties`
- `xvfb-run` + Mesa `llvmpipe` (untuk visual audit headless)

### Build & Validasi Satu Perintah
```bash
./tools/build_all.sh
```
Pipeline ini menjalankan:
1. `gdlint tv-godot`
2. Unit test Godot headless (`res://tests/run_tests.gd`)
3. Export & verifikasi tanda tangan `dist/PulseStrikeTV-v3.0-alpha.apk`
4. Unit test JVM + build Gradle `controller-android` (`testDebugUnitTest assembleDebug`) + salin & verifikasi `dist/PulseStrikeController-v3.0-alpha.apk`
5. Cetak ukuran dan checksum SHA256 kedua APK di `dist/`

### Build Manual Per Komponen
```bash
# 1. Lint & test Godot TV Host
/home/ubuntu/.local/bin/gdlint tv-godot
/home/ubuntu/.local/bin/godot4 --headless --audio-driver Dummy --path tv-godot -s res://tests/run_tests.gd

# 2. Export TV APK
/home/ubuntu/.local/bin/godot4 --headless --path tv-godot --export-debug "Android" ../dist/PulseStrikeTV-v3.0-alpha.apk

# 3. Test & build Kotlin Controller APK
cd controller-android
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64
export ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk
./gradlew testDebugUnitTest assembleDebug --no-daemon
```

---

## Pengujian Otomatis (QA Harness & Visual Audit)

```bash
# 1. E2E Network & Stress Test (UDP discovery, 4 bot 60Hz, calibration lock, reconnect)
python3 tools/bot_harness.py

# 2. Visual Audit 720p via Xvfb + verifikasi 5 screenshot & titik kalibrasi pojok
python3 tools/visual_audit.py
```

---

## Cara Install & Bermain

### 1. Install APK ke Android TV & HP Android
```bash
# Android TV via ADB (ganti IP TV sesuai LAN)
adb connect <TV-IP>:5555
adb -s <TV-IP>:5555 install -r dist/PulseStrikeTV-v3.0-alpha.apk
adb -s <TV-IP>:5555 shell am start -n com.danskiv.pulsestrike.tv/com.godot.game.GodotApp

# HP Controller (1–4 perangkat)
adb install -r dist/PulseStrikeController-v3.0-alpha.apk
```
*(Atau transfer `dist/PulseStrikeController-v3.0-alpha.apk` ke HP dan install langsung.)*

### 2. Alur Bermain
1. Pastikan TV dan semua HP berada di **jaringan Wi-Fi LAN yang sama** dan **AP Isolation router nonaktif** (`AUDIT_LOG.md` #9).
2. Buka **PULSE STRIKE** di Android TV — TV langsung masuk ke 3D Cyber Hangar Lobby dan menyiarkan beacon UDP `:8096`.
3. Buka **PULSE STRIKE Controller** di 1–4 HP — pilih host TV dari daftar auto-discovery (atau scan QR / ketik `IP:8095`). Crosshair masing-masing pemain langsung aktif di Lobby tanpa auto-start.
4. *(Opsional/Disarankan)* Tekan **CALIBRATE** di salah satu HP untuk kalibrasi **5-titik Z-order** (`CENTER` → `TOP_LEFT` → `TOP_RIGHT` → `BOTTOM_LEFT` → `BOTTOM_RIGHT`).
5. **Tembak panel 3D di Lobby** (atau pakai D-pad remote TV) untuk memilih mode (**Operation** / **Party Blitz**) dan senjata, lalu tembak **START MISSION**!
6. Kontrol di HP: tahan/ketuk pelatuk untuk menembak, ketuk tombol **Reload** atau lakukan gerakan **Tilt-Down Flick** untuk isi ulang, dan tekan **Overdrive** saat meter mencapai `100%`.

---

## Dokumentasi Teknis

| Dokumen | Isi |
|---|---|
| [`docs/PROTOCOL-v3.md`](docs/PROTOCOL-v3.md) | Kontrak tunggal jaringan: UDP `:8096`, WS `:8095/ws/ctrl`, envelope 6-field `v:3`, 20 event, kalibrasi 5-titik |
| [`docs/GDD-v3.md`](docs/GDD-v3.md) | Desain game: 4 senjata, Operation Stage 1 (6 entitas), Party Blitz (3 mini-game + podium) |
| [`docs/TECH-SPEC-v3.md`](docs/TECH-SPEC-v3.md) | Arsitektur Godot 4.8, budget performa Mali 720p, matematika quaternion Kotlin, konfigurasi build ARM64 |
| [`AUDIT_LOG.md`](AUDIT_LOG.md) | 12 temuan historis & pelajaran abadi yang wajib dipatuhi |
| [`CHANGELOG.md`](CHANGELOG.md) | Riwayat perubahan dari v1.0.0 hingga v3.0.0-alpha |
| [`AGENTS.md`](AGENTS.md) | Panduan aturan engineering untuk agent & kontributor |
