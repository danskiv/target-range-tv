# MONSTER BASTION v4.0

**Stylized Sunset Castle Fantasy Light-Gun Arcade for Laptop (Mouse & Keyboard) and Android TV + 1–4 Smartphones**  
*Version: `v4.0.0-alpha` · Direct TV/Desktop Host (Godot 4.8) + Native Motion Controller (`Monster Bastion Controller` Kotlin APK)*

---

## Ringkasan Arsitektur

**MONSTER BASTION v4.0** berevolusi dari *PULSE STRIKE v3.0* menjadi game light-gun arcade fantasi **tanpa server hub eksternal**:

- **TV & Desktop Host (`tv-godot/` — Godot 4.8 GLES3 Compatibility)**: Android TV maupun desktop Linux ARM64 langsung bertindak sebagai host otoritatif yang merender arena 3D **Sunset Castle** (`#1B1325` twilight sky, obor emas `#F59E0B`, aset **KayKit Dungeon Remastered** & **KayKit/Quaternius CC0** beranimasi) pada **60 FPS** (dioptimalkan untuk GPU Mali 720p/1080p) sekaligus menjalankan embedded WebSocket server (`:8095/ws/ctrl`) dan UDP discovery beacon (`:8096`).
- **Mobile Controller (`controller-android/` — `Monster Bastion Controller` Kotlin + OkHttp)**: Aplikasi Android native untuk **1–4 pemain** (`P1` Cyan, `P2` Magenta, `P3` Emerald, `P4` Amber) bertema fantasi hangat (`#1A1228` / `#261C38` / emas `#F59E0B` / crimson `#EF4444` / es `#38BDF8`) dengan pelacakan gerak **Quaternion 3D Raycast** (`TYPE_GAME_ROTATION_VECTOR` 100 Hz, bebas gimbal lock), kalibrasi affine 5-titik, auto drift-damping, tilt-down reload, dan 11 pola haptik.
- **Konektivitas 1-Hop Wi-Fi LAN (Protocol v3)**: Auto-discovery otomatis via UDP broadcast `:8096` (`PULSE_STRIKE_BEACON`) dengan fallback QR (`pulsestrike://<tv-ip>:8095?room=<XXXX>`) dan input IP:Port manual. Seluruh wire contract Protocol v3 (`v:3`, `/ws/ctrl`, weapon IDs `"pistol"`, `"shotgun"`, `"smg"`, `"rail"`) tetap 100% terjaga.

---

## Konsep & Fitur Utama v4.0

### Dunia & Visual: Sunset Castle + Animated 3D Monsters (CC0)
- **Sunset Castle Courtyard**: Dinding batu kastil, gerbang benteng, banner, pilar, peti harta, dan obor bernyala dari **KayKit Dungeon Remastered (CC0)** dengan langit senja ungu-twilight (`#1B1325`).
- **Animated 3D Monsters & Heroes (KayKit / Quaternius CC0)**: Pasukan tengkorak (`Skeleton_Warrior`, `Skeleton_Mage`, `Skeleton_Rogue`, `Skeleton_Minion`), makhluk dungeon (`Spider`, `Wasp`, `Frog`, `Bomb`, `FrostCrystal`), serta karakter hero (`Knight`, `Mage`, `Rogue`, `Barbarian`) di `tv-godot/assets/models/`.
- **Splitting Slime**: Slime benteng yang **membelah diri** menjadi slime kecil ketika ditembak hancur, menuntut prioritas tembakan dan kontrol kerumunan.
- **Frost & Fire Traps**: Jebakan elemen **Es (Frost)** yang memperlambat gerak monster dan **Api (Fire)** yang membakar gelombang musuh di koridor kastil.

### 4 Senjata Fantasy (Data-Driven `.tres` + Protocol v3 IDs)
| Nama UI Controller | Protocol ID | Gaya Tembak & Peran |
|---|---|---|
| **FLINTLOCK** | `pistol` | Semi-auto presisi tinggi dengan bonus weakpoint/headshot |
| **BLUNDER** | `shotgun` | Blunderbuss semburan multi-pellet jarak dekat; efektif menghancurkan perisai & kawanan slime |
| **CROSSBOW** | `smg` | Repeater Crossbow full-auto saat pelatuk ditahan (`FIRE_START`/`FIRE_STOP`) |
| **BALLISTA** | `rail` | Siege Ballista penembus baris monster & perisai berat |

### Mode 1 — SIEGE DEFENSE (`operation`, Solo & 2–4P Co-op)
- Pertahankan **GATE HP** (kesehatan gerbang benteng) dari gelombang monster 3D, Splitting Slime, dan Boss pengepungan.
- Manfaatkan **Frost & Fire Traps**, **Crossfire Bonus** saat 2+ pemain menghantam target yang sama, dan aktifkan **TIME FREEZE** (`OVERDRIVE_TRIGGER`) pada `100%` untuk memperlambat waktu monster (`CombatClock` `0.4x`) sementara bidikan pemain tetap `1.0x` real-time.

### Mode 2 — GOBLIN CARNIVAL (`party_blitz`, Solo & 2–4P Versus)
- Kompetisi cepat 3 ronde beruntun (**Color Clash**, **Quick Draw**, **Missile/Bomb Rain**) ditutup **3D Podium** pemenang dengan gelar unik (`APEX MARKSMAN`, `DEADEYE`, `TRIGGER HAPPY`, `SPEED DEMON`, `MISSILE BUSTER`, `PACIFIST`).

---

## Build di Linux ARM64 (`aarch64`)

### Prasyarat Toolchain
- Godot `4.8.stable` (`/home/ubuntu/.local/bin/godot4`) + export templates `4.8.stable` (Android + Linux ARM64)
- `gdlint` (`/home/ubuntu/.local/bin/gdlint`)
- OpenJDK 17 (`JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64`)
- Native ARM64 Android SDK (`ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk`) dengan `android.aapt2FromMavenOverride` di `controller-android/gradle.properties`
- `xvfb-run` + Mesa `llvmpipe` (untuk visual audit headless)

### Build & Validasi Satu Perintah
```bash
# Build TV APK + Controller APK
./tools/build_all.sh

# Build TV APK + Controller APK + Linux ARM64 Desktop Executable (opsional)
./tools/build_all.sh --linux
# atau: EXPORT_LINUX=1 ./tools/build_all.sh
```
Pipeline ini menjalankan:
1. `gdlint tv-godot`
2. Unit test Godot headless (`res://tests/run_tests.gd`)
3. Export & verifikasi tanda tangan `dist/MonsterBastionTV-v4.0-alpha.apk`
4. *(Opsional `--linux` / `EXPORT_LINUX=1`)* Export executable desktop `dist/MonsterBastion-linux-arm64`
5. Unit test JVM (`14/14` tests) + build Gradle `controller-android` (`testDebugUnitTest assembleDebug`) + salin & verifikasi `dist/MonsterBastionController-v4.0-alpha.apk`
6. Cetak ukuran dan checksum SHA256 seluruh artefak di `dist/`

### Build Manual Per Komponen
```bash
# 1. Lint & test Godot Host
/home/ubuntu/.local/bin/gdlint tv-godot
/home/ubuntu/.local/bin/godot4 --headless --audio-driver Dummy --path tv-godot -s res://tests/run_tests.gd

# 2. Export TV APK & Linux ARM64 Desktop
/home/ubuntu/.local/bin/godot4 --headless --path tv-godot --export-debug "Android" ../dist/MonsterBastionTV-v4.0-alpha.apk
/home/ubuntu/.local/bin/godot4 --headless --path tv-godot --export-debug "Linux ARM64" ../dist/MonsterBastion-linux-arm64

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

# 2. Visual Audit 720p via Xvfb + verifikasi screenshot & titik kalibrasi pojok
python3 tools/visual_audit.py
```

---

## Cara Bermain

### Opsi A — Laptop / Desktop (Mouse & Keyboard)
1. Export executable dengan `./tools/build_all.sh --linux` (atau jalankan langsung via `/home/ubuntu/.local/bin/godot4 --path tv-godot`).
2. Jalankan `./dist/MonsterBastion-linux-arm64`.
3. **Kontrol Mouse & Keyboard**:
   - **Gerakkan Mouse**: Bidik crosshair di arena Sunset Castle.
   - **Klik Kiri**: Tembak (tahan untuk full-auto **Crossbow**).
   - **Tombol `1`–`4`**: Ganti senjata (**Flintlock**, **Blunder**, **Crossbow**, **Ballista**).
   - **Tombol `R`**: Isi ulang (*Reload*).
   - **Tombol `Space` / Klik Kanan**: Aktifkan **Time Freeze** saat meter `100%`.
   - Tembak kartu di Lobby untuk memilih **Siege Defense** atau **Goblin Carnival**, lalu tembak **START**!

### Opsi B — Android TV + 1–4 HP (`Monster Bastion Controller`)
1. **Install APK ke Android TV & HP Android**:
   ```bash
   # Android TV via ADB (ganti IP TV sesuai LAN)
   adb connect <TV-IP>:5555
   adb -s <TV-IP>:5555 install -r dist/MonsterBastionTV-v4.0-alpha.apk
   adb -s <TV-IP>:5555 shell am start -n com.danskiv.pulsestrike.tv/com.godot.game.GodotApp

   # HP Controller (1–4 perangkat)
   adb install -r dist/MonsterBastionController-v4.0-alpha.apk
   ```
   *(Atau transfer `dist/MonsterBastionController-v4.0-alpha.apk` ke HP dan install langsung.)*
2. **Alur Bermain**:
   - Pastikan TV dan semua HP berada di **jaringan Wi-Fi LAN yang sama** dan **AP Isolation router nonaktif** (`AUDIT_LOG.md` #9).
   - Buka **MONSTER BASTION** di Android TV — TV masuk ke Sunset Castle Lobby dan menyiarkan beacon UDP `:8096`.
   - Buka **Monster Bastion Controller** di 1–4 HP — pilih host TV dari daftar auto-discovery (atau scan QR / ketik `IP:8095`). Crosshair masing-masing pemain langsung aktif di Lobby tanpa auto-start.
   - *(Opsional/Disarankan)* Tekan **CALIBRATE** di salah satu HP untuk kalibrasi **5-titik Z-order** (`CENTER` → `TOP_LEFT` → `TOP_RIGHT` → `BOTTOM_LEFT` → `BOTTOM_RIGHT`).
   - Tembak panel di Lobby untuk memilih **Siege Defense** / **Goblin Carnival** dan senjata (**FLINTLOCK**, **BLUNDER**, **CROSSBOW**, **BALLISTA**), lalu mulai ronde.
   - Kontrol di HP: tahan/ketuk **FIRE TRIGGER** untuk menembak, ketuk **RELOAD** atau lakukan gerakan **Tilt-Down Flick**, pantau **GATE HP** di HUD atas, dan tekan **TIME FREEZE** saat meter mencapai `100%`.

---

## Dokumentasi Teknis

| Dokumen | Isi |
|---|---|
| [`docs/PROTOCOL-v3.md`](docs/PROTOCOL-v3.md) | Kontrak tunggal jaringan: UDP `:8096`, WS `:8095/ws/ctrl`, envelope 6-field `v:3`, 20 event, kalibrasi 5-titik |
| [`docs/GDD-v3.md`](docs/GDD-v3.md) | Desain dasar game & mode (referensi sistem inti dari v3) |
| [`docs/TECH-SPEC-v3.md`](docs/TECH-SPEC-v3.md) | Arsitektur Godot 4.8, budget performa Mali 720p, matematika quaternion Kotlin, konfigurasi build ARM64 |
| [`AUDIT_LOG.md`](AUDIT_LOG.md) | 12 temuan historis & pelajaran abadi yang wajib dipatuhi |
| [`CHANGELOG.md`](CHANGELOG.md) | Riwayat perubahan dari v1.0.0 hingga v4.0.0-alpha |
| [`AGENTS.md`](AGENTS.md) | Panduan aturan engineering untuk agent & kontributor |
