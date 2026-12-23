# GDD-v3 — PULSE STRIKE Game Design Document

**Version**: `3.0.0-alpha`  
**Genre**: Stylized Sci-Fi Tactical Light-Gun Arcade (Solo & 2–4P Co-op / Versus)  
**Platform**: Android TV 720p/1080p (Godot 4.8 Native Host) + 1–4 Android Phones (Kotlin Motion Controller)

---

## 1. Core Experience & Visual Direction

- **Visual Theme**: *Stylized Sci-Fi Tactical 3D* (inspired by *Valorant Firing Range / Ghostrunner / Time Crisis*). Deep cyber hangar (`#070B16`), emissive neon trim (`#22D3EE` cyan, `#E879F9` magenta), 3 Z-depth combat lanes, modular tactical cover pillars, dynamic parallax camera, 3D colored laser tracers per player, shatter physics (`CPUParticles3D`), hitstop (`25–35ms` on crit/boss kill), and decoupled micro screen-shake.
- **Console Flow**: Boot TV → live 3D Cyber Hangar Lobby with auto-discovery beacon + QR fallback → open APK on 1–4 phones → crosshairs immediately appear in Lobby → test aim or run 5-point calibration → **Shoot-to-Select** 3D lobby panels (or TV D-pad remote) to pick mode & weapon → start!
- **Scoring Rule**: All scores, HP, damage, and accuracy percentages are pure **integers**.

---

## 2. Arsenal (4 Data-Driven Weapons — `WeaponDef` `.tres`)

| Weapon ID | Display Name | Damage | Weakpoint Mult | Mag | Fire Mode / Rate | Spread / Radius | Special | Reload | Haptic Pattern |
|---|---|---|---|---|---|---|---|---|---|
| `pistol` | **Pulse Pistol** | `40` | `1.5x` (`60`) | `8` | Semi · `5.0 Hz` (`200ms`) | `0.5°` / `18px` | Balanced high precision | `1.1s` | `fire_pistol` |
| `shotgun` | **Scatter Shotgun** | `28 × 5` pellets | `1.25x` | `4` | Semi · `1.4 Hz` (`715ms`) | `6.5°` cone / `14px` | Wide spread, staggers Aegis shield | `1.7s` | `fire_shotgun` |
| `smg` | **Vector SMG** | `22` | `1.3x` | `24` | **Full-Auto** · `11.0 Hz` (`90ms`) | `3.2°` / `20px` | Hold trigger (`FIRE_START`/`FIRE_STOP`) | `1.4s` | `fire_smg` |
| `rail` | **Rail Sniper** | `150` | `2.2x` (`330`) | `3` | Semi · `0.9 Hz` (`1100ms`) | `0.0°` / `12px` | **Pierce 3 + pierces Aegis front shield** | `2.1s` | `fire_rail` |

- Players switch weapons via the Controller APK weapon bar, shooting the **Armory Panel** in Lobby, or shooting floating **Weapon Crates** in Operation.
- Reload via Controller **Reload button** OR **Tilt-Down Flick Gesture** (`θ_elev < -42°` & `ω < -140°/s`).

---

## 3. Mode 1 — OPERATION: Stage 1 "Cyber Hangar" (1–4P Co-op)

### 3.1. Enemy Roster (6 Entities)
1. **`ScoutDrone`** (`40 HP`, `+100`): Fast sine/figure-8 flier across mid/upper Z-lanes.
2. **`CoverStriker`** (`80 HP`, `+180`, `+50` Interrupt): Peeks from behind physical cover pillars and projects a shrinking **red Lock-On Ring (`2.6s`)**. If not interrupted (`>= 30 dmg`), deals **`-15 Team Shield`**.
3. **`AegisHeavy`** (`180 HP`, `+300`): Advances down center lane behind a physical **Front Energy Shield** that blocks non-piercing shots. Exposes a glowing **Shoulder Weak Point (`2.0x`)**; shield drops `2.0s` on `Shotgun` stagger, `Rail Sniper` pierce, or `EMP Core` stun.
4. **`EmpCore`** (`35 HP`, `+150`): Floating volatile core. Explodes in `4.0m` AoE (`120 dmg`, `2.5s` stun, auto-interrupts Strikers, chains to nearby `EmpCore`).
5. **`DecoyBot`** (`1 HP`, `-150` & personal combo reset): Friendly hologram (`ALLY`) crossing fire lanes — rewards trigger discipline.
6. **Boss: `ValkyrieMech`** (`1400 HP` base 1P, `+1500` clear):
   - **3 Weak Points**: Left Pod (`250 HP`), Right Pod (`250 HP`), Chest Core (`2.0x` exposed).
   - **Phase 1 (`100%–50%`)**: Fires **Destructible Rockets** (`+80` when shot down mid-air; `-12 Team Shield` if impacting camera) + summons `ScoutDrone` escorts.
   - **Phase 2 (`<50%`)**: Opens chest armor, fires dual rocket salvos + Lock-On Barrage.

### 3.2. Wave Director (~165s) & Co-op Mechanics
- **Wave 1 (`0:00–0:35`)**: Outer Breach (`ScoutDrone` + `CoverStriker` ×2 + `EmpCore` ×1).
- **Wave 2 (`0:35–1:15`)**: Armored Push (`AegisHeavy` + `CoverStriker` + `DecoyBot` + Weapon Crate).
- **Wave 3 (`1:15–1:55`)**: Cyber Swarm (`AegisHeavy` ×2 + `CoverStriker` ×3 + `EmpCore` chain ×2 + `ScoutDrone`).
- **Boss (`1:55–2:45+`)**: `ValkyrieMech` Phase 1 → Phase 2 until defeated or Team Shield hits `0`.
- **Player Count Scaling**:
  - `1P`: HP `1.0x`, Max Concurrent `5`, Team Shield `100`
  - `2P`: HP `1.6x`, Max Concurrent `7`, Team Shield `120`
  - `3P`: HP `2.2x`, Max Concurrent `9`, Team Shield `140`
  - `4P`: HP `2.8x`, Max Concurrent `11`, Team Shield `160`
- **Crossfire Bonus**: 2+ players hitting the same enemy within `0.85s` grants `+50%` score, neon link beam VFX, `+12%` Overdrive charge, and `"CROSSFIRE!"` callout.
- **Shared Overdrive (Bullet Time)**: Team meter `0..100` (fills on kills/interrupts/crossfire/rockets). Triggerable via `OVERDRIVE_TRIGGER` (or auto-trigger at `100%` if configured) → sets `CombatClock.world_time_scale = 0.4` for **`5.0s` real-time** while player aim, fire rate, and HUD remain `1.0x` real-time!

---

## 4. Mode 2 — PARTY BLITZ (Solo & 2–4P Versus, 3×25s)

Sequence: `Intro Card (3s)` → `Mini-Game (25s)` → `Mini Scoreboard (4s)` × 3 → **3D Podium Ceremony**.

1. **`Color Clash` (25s)**: Colored cubes/drones match active player colors (`P1–P4`) + Gold neutral (`+250`). Hit own color = `+100` (`+25` combo). Hit opponent's color = `-50` shooter & `+50` owner! (Solo: avoid non-P1 red glitch targets).
2. **`Quick Draw` (25s, ~5–6 showdowns)**: `"HOLD FIRE..."` random `1.0–2.6s` wait. Early shot = **FALSE START** (`1.5s` lock, `-100`). On `"DRAW!"`, holographic target pops — fastest hit gets `+400` (`#2` gets `+200`) + reaction time display in `ms`.
3. **`Missile Rain` (25s)**: Accelerating waves of falling missiles toward the cyber deck. Standard missile `+100`; Golden Warhead (2 hits / Rail instant) `+300`.
4. **3D Podium & Unique Titles**: `APEX MARKSMAN` (#1 score), `DEADEYE` (highest accuracy `>=75%`, min 10 shots), `TRIGGER HAPPY` (most shots fired), `SPEED DEMON` (fastest Quick Draw `ms`), `MISSILE BUSTER` (most missiles intercepted), `PACIFIST` (funny fallback for lowest hits).
