# AGENTS.md — MONSTER BASTION v4.0 (sebelumnya PULSE STRIKE / Target Range TV)

Selamat datang, engineer/agent. Ini proyek **MONSTER BASTION v4.0** — game light-gun arcade 3D bergenre *Stylized Sunset Castle Fantasy* dengan arsitektur **Direct TV/Desktop-as-Host (Godot 4.8 GLES3 di Android TV & Linux ARM64)** ↔ **1–4 Mobile Motion Controllers (Kotlin Native APK)** plus dukungan **Mouse & Keyboard**. Tidak ada external hub server Python.

## Aturan Dasar (Non-Negotiable)

1. **Dokumen kontrak + Skill adalah sumber kebenaran tertinggi.** Wajib baca sebelum menyentuh kode:
   - `.agents/skills/pulse-strike-v3/SKILL.md`
   - `docs/PROTOCOL-v3.md`
   - `docs/GDD-v3.md`
   - `docs/TECH-SPEC-v3.md`
   - `AUDIT_LOG.md` (12 pelajaran historis yang TIDAK BOLEH diulang)
2. **Protocol v3 Only**: Seluruh komunikasi TV ↔ HP wajib memakai envelope 6-field `{v:3, type, ts, seq, player_id, payload}` dan daftar event eksak di `docs/PROTOCOL-v3.md` (UDP beacon `:8096`, WS `:8095/ws/ctrl`, weapon IDs `"pistol"`, `"shotgun"`, `"smg"`, `"rail"`). Dilarang mengarang field baru atau menghidupkan event legacy v1/v2.
3. **Kalibrasi 5-Titik Z-Order & Anti-Race**:
   - Koordinat baku: `0: (0.50,0.50)`, `1: (0.05,0.05)`, `2: (0.95,0.05)`, `3: (0.05,0.95)`, `4: (0.95,0.95)`.
   - **Jangan pernah auto-start** saat pemain join (`HELLO`).
   - `CALIB_START` mengunci `active_calib_player` secara eksklusif dan menyembunyikan Lobby/HUD (`CanvasLayer 100`).
4. **MiTV 720p Mali Performance Budget (60 FPS)**:
   - Viewport `1280×720` (`stretch/mode="canvas_items"`, `aspect="expand"`), renderer `gl_compatibility`, `msaa_3d=0`.
   - **0 shadow maps** (gunakan blob decal), maksimal **1 `DirectionalLight3D`** + **1 pooled `OmniLight3D`**, glow hanya level 2 & 3, `CPUParticles3D` pooled (hindari `GPUParticles3D`), dan nol alokasi node per-frame.
5. **Strict Typed GDScript & Pure Integers**:
   - Semua kode `tv-godot/` wajib strict static typing dan lolos `/home/ubuntu/.local/bin/gdlint`.
   - Skor, Gate HP, damage, combo, dan akurasi persen wajib **integer murni** (`int`).
6. **Controller Kotlin & ARM64 Build**:
   - `AimMathEngine.kt` wajib pure JVM (`0` import `android.*`) dengan seluruh unit test lulus (`AimMathEngineTest.kt`, `ProtocolV3Test.kt` — 14/14 PASS).
   - Pertahankan package Java/Kotlin `com.danskiv.pulsestrike` agar sinkron dengan kontrak Protocol v3.
   - Gunakan `android.aapt2FromMavenOverride` di `controller-android/gradle.properties` untuk build di Linux ARM64.
7. **Konsistensi adalah hukum**: Setiap perubahan kode/arsitektur harus sinkron dengan dokumentasi (`CHANGELOG.md`, `AUDIT_LOG.md`, `README.md`, `docs/*-v3.md`).

## Panduan Navigasi Dokumen

| # | Dokumen | Isi Utama |
|---|---|---|
| 1 | `.agents/skills/pulse-strike-v3/SKILL.md` | Aturan inti engineering, Mali budget, perintah build ARM64 |
| 2 | `docs/PROTOCOL-v3.md` | Kontrak tunggal UDP `:8096`, WS `:8095/ws/ctrl`, event catalog, slot lifecycle |
| 3 | `docs/GDD-v3.md` | Desain dasar mode, 4 senjata `.tres`, dan sistem gelombang |
| 4 | `docs/TECH-SPEC-v3.md` | Arsitektur Godot 4.8, autoload order, matematika quaternion, layout Kotlin |
| 5 | `AUDIT_LOG.md` | 12 pelajaran historis v1 (AP isolation, kalibrasi, responsivitas, executor terpisah) |
| 6 | `CHANGELOG.md` | Riwayat versi dari v1.0.0 hingga v4.0.0-alpha |
| 7 | `README.md` | Panduan quick start, build, QA, dan cara main (Desktop M&K + Android TV & 1–4 HP) |

## Struktur Direktori v4

- `tv-godot/` — Proyek Godot 4.8 Sunset Castle Host (`autoload/`, `core/`, `network/`, `entities/`, `modes/`, `weapons/`, `scenes/`, `ui/`, `assets/models/` KayKit & Quaternius CC0, `tests/`)
- `controller-android/` — Aplikasi Kotlin Android `Monster Bastion Controller` (`app/src/main/java/com/danskiv/pulsestrike/{math,network,sensor,haptic,ui}/`)
- `tools/` — Otomasi QA, visual audit, audio generator, dan build pipeline (`bot_harness.py`, `visual_audit.py`, `build_all.sh`, `generate_audio.py`)
- `dist/` — Output artefak (`MonsterBastionTV-v4.0-alpha.apk`, `MonsterBastionController-v4.0-alpha.apk`, opsional `MonsterBastion-linux-arm64`)
- `docs/` — Spesifikasi protokol & arsitektur (`PROTOCOL-v3.md`, `GDD-v3.md`, `TECH-SPEC-v3.md`, `adr/`)

## Bahasa

- **Kode, commit, dokumentasi teknis**: English
- **UI in-game & announcer**: English
- **Interaksi dengan user**: Bahasa Indonesia

## Perintah Build, Test, & QA v4

```bash
# Lint GDScript
/home/ubuntu/.local/bin/gdlint tv-godot

# Unit test Godot (headless)
/home/ubuntu/.local/bin/godot4 --headless --audio-driver Dummy --path tv-godot -s res://tests/run_tests.gd

# E2E Bot Harness (UDP + 4P 60Hz WS + Calib + Reconnect)
python3 tools/bot_harness.py

# Visual Audit 720p (Xvfb + Mesa llvmpipe + PNG pixel check)
python3 tools/visual_audit.py

# Build & Verifikasi Semua Deliverable (TV APK + Controller APK)
./tools/build_all.sh

# Build + Export Linux ARM64 Desktop Executable (opsional)
./tools/build_all.sh --linux

# Build Controller APK saja (ARM64 Linux)
cd controller-android
JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64 \
ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk \
./gradlew testDebugUnitTest assembleDebug --no-daemon
```
