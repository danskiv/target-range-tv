---
name: pulse-strike-v3
description: Mandatory engineering rules, single-source protocol contract, Mali 720p performance budget, and ARM64 build commands for PULSE STRIKE v3.0 rebuild.
---

# PULSE STRIKE v3.0 — Project Engineering Skill

Read `docs/PROTOCOL-v3.md`, `docs/GDD-v3.md`, `docs/TECH-SPEC-v3.md`, and `AUDIT_LOG.md` before writing code.

## Non-Negotiable Rules
1. **Protocol v3 Only**: Use the exact 6-field envelope `{v:3, type, ts, seq, player_id, payload}` and exact event names from `docs/PROTOCOL-v3.md`. Never invent alternate field names or legacy v2 events.
2. **5-Point Calibration Z-Order**: `0: (0.50,0.50)`, `1: (0.05,0.05)`, `2: (0.95,0.05)`, `3: (0.05,0.95)`, `4: (0.95,0.95)`. Never auto-start on player join; lock `CALIBRATING` and hide Lobby/HUD.
3. **Godot 4.8 Strict Typed GDScript**: Always use static types, pass `/home/ubuntu/.local/bin/gdlint`, and run headless tests with `/home/ubuntu/.local/bin/godot4 --headless --audio-driver Dummy --path tv-godot`.
4. **MiTV 720p Mali Budget (60 FPS)**: `gl_compatibility`, `msaa_3d=0`, 0 shadow maps (blob decals), 1 DirectionalLight3D + 1 pooled OmniLight3D, Glow levels 2 & 3 only, `CPUParticles3D` pooled (never `GPUParticles3D`), zero per-frame node allocation, responsive viewport `1280x720` (`canvas_items`/`expand`).
5. **Kotlin Controller ARM64 Build**: Pure JVM `AimMathEngine.kt` (0 `android.*` imports, 11 unit tests passing). Build with:
   ```bash
   export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-arm64
   export ANDROID_HOME=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk
   ```
   and `android.aapt2FromMavenOverride=/home/ubuntu/.local/opt/android-arm64-tools/android-sdk/build-tools/37.0.0/aapt2` in `gradle.properties`.
6. **Pure Integers for Points/HP**: Never use floats for score, HP, damage, or combo.
