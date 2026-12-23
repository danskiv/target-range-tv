#!/usr/bin/env python3
"""Deterministic fantasy audio asset generator for MONSTER BASTION v4.0.

Synthesizes fantasy weapons & monster SFX, phase-locked 120 BPM
orchestral-fantasy battle stems, and hall-reverberant heroic horn/chime
announcer cues into `tv-godot/assets/audio/*.ogg` using Python stdlib + `ffmpeg`.
"""

from __future__ import annotations

import math
import random
import shutil
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

SAMPLE_RATE = 48000
REPO_ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = REPO_ROOT / "tv-godot" / "assets" / "audio"


def clamp(v: float, lo: float = -1.0, hi: float = 1.0) -> float:
    return lo if v < lo else (hi if v > hi else v)


def soft_clip(v: float, drive: float = 1.5) -> float:
    return math.tanh(v * drive)


def midi_to_hz(note: float) -> float:
    return 440.0 * (2.0 ** ((note - 69.0) / 12.0))


def saw(phase: float) -> float:
    return 2.0 * (phase - math.floor(phase + 0.5))


def square(phase: float, duty: float = 0.5) -> float:
    frac = phase - math.floor(phase)
    return 1.0 if frac < duty else -1.0


def tri(phase: float) -> float:
    return 1.0 - 4.0 * abs((phase - math.floor(phase + 0.25)) - 0.25)


def env_ad(t: float, attack: float, decay: float) -> float:
    if t < 0.0:
        return 0.0
    if t < attack:
        return t / max(attack, 1e-6)
    rel = t - attack
    if rel >= decay:
        return 0.0
    return math.exp(-5.5 * rel / max(decay, 1e-6))


def env_adsr(t: float, dur: float, a: float, d: float, s: float, r: float) -> float:
    if t < 0.0 or t >= dur:
        return 0.0
    if t < a:
        return t / max(a, 1e-6)
    if t < a + d:
        return 1.0 - (1.0 - s) * ((t - a) / max(d, 1e-6))
    if t < dur - r:
        return s
    return s * max(0.0, (dur - t) / max(r, 1e-6))


def write_wav_mono(path: Path, samples: list[float]) -> None:
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        frames = bytearray()
        for s in samples:
            val = int(clamp(s, -0.99, 0.99) * 32767.0)
            frames.extend(struct.pack("<h", val))
        wf.writeframes(bytes(frames))


def write_wav_stereo(path: Path, left: list[float], right: list[float]) -> None:
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        frames = bytearray()
        for l_s, r_s in zip(left, right):
            lv = int(clamp(l_s, -0.99, 0.99) * 32767.0)
            rv = int(clamp(r_s, -0.99, 0.99) * 32767.0)
            frames.extend(struct.pack("<hh", lv, rv))
        wf.writeframes(bytes(frames))


def encode_ogg(wav_path: Path, ogg_path: Path, af_filter: str | None = None, quality: int = 4) -> None:
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-i", str(wav_path)]
    if af_filter:
        cmd.extend(["-af", af_filter])
    cmd.extend(["-c:a", "libvorbis", "-q:a", str(quality), str(ogg_path)])
    subprocess.run(cmd, check=True)


def synth_sfx_pistol(rng: random.Random) -> list[float]:
    """Flintlock sharp crack: flint spark click + black-powder snap + wood thump."""
    dur = 0.25
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_wood = 0.0
    lp = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        flint = rng.uniform(-1.0, 1.0) * math.exp(-t * 260.0)
        crack_noise = rng.uniform(-1.0, 1.0)
        lp += (0.45 * math.exp(-t * 14.0) + 0.05) * (crack_noise - lp)
        powder = lp * math.exp(-t * 24.0)
        wood_f = 135.0 + 420.0 * math.exp(-t * 42.0)
        ph_wood += wood_f / SAMPLE_RATE
        wood = math.sin(2.0 * math.pi * ph_wood) * math.exp(-t * 28.0)
        env = env_ad(t, 0.001, 0.24)
        out[i] = soft_clip((flint * 0.9 + powder * 1.45 + wood * 0.65) * env, 2.1) * 0.86
    return out


def synth_sfx_shotgun(rng: random.Random) -> list[float]:
    """Blunderbuss deep cannon boom: heavy barrel sub + roaring powder blast."""
    dur = 0.48
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    lp = 0.0
    sub_ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        noise = rng.uniform(-1.0, 1.0)
        cutoff = 0.28 * math.exp(-t * 5.5) + 0.03
        lp += cutoff * (noise - lp)
        sub_f = 42.0 + 165.0 * math.exp(-t * 22.0)
        sub_ph += sub_f / SAMPLE_RATE
        cannon = math.sin(2.0 * math.pi * sub_ph) * math.exp(-t * 7.5)
        scatter = noise * math.exp(-t * 42.0)
        env = env_ad(t, 0.002, 0.46)
        out[i] = soft_clip((lp * 1.55 + cannon * 1.05 + scatter * 0.85) * env, 2.3) * 0.88
    return out


def synth_sfx_smg(rng: random.Random) -> list[float]:
    """Crossbow crisp twang: taut bowstring snap + wooden rail thwack + bolt hiss."""
    dur = 0.16
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_str = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        str_f = 260.0 + 380.0 * math.exp(-t * 36.0)
        ph_str += str_f / SAMPLE_RATE
        twang = (0.65 * tri(ph_str) + 0.35 * math.sin(2.0 * math.pi * ph_str * 2.0)) * math.exp(-t * 26.0)
        latch = rng.uniform(-1.0, 1.0) * math.exp(-t * 160.0)
        wood_thwack = math.sin(2.0 * math.pi * 195.0 * t) * math.exp(-t * 48.0)
        whoosh = rng.uniform(-1.0, 1.0) * env_ad(t, 0.015, 0.09) * 0.28
        out[i] = soft_clip((twang * 0.85 + latch * 0.7 + wood_thwack * 0.55 + whoosh), 1.7) * 0.84
    return out


def synth_sfx_rail(rng: random.Random) -> list[float]:
    """Arcane Ballista resonant beam: heavy torsion snap + arcane chord + deep boom."""
    dur = 0.72
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_sub = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        sub_f = 55.0 + 210.0 * math.exp(-t * 18.0)
        ph_sub += sub_f / SAMPLE_RATE
        sub = math.sin(2.0 * math.pi * ph_sub) * math.exp(-t * 6.0)
        # Arcane resonant chord (D4, A4, D5, F#5 shimmer)
        chord = (
            0.50 * math.sin(2.0 * math.pi * 293.66 * t)
            + 0.40 * math.sin(2.0 * math.pi * 440.00 * t)
            + 0.35 * tri(587.33 * t)
            + 0.25 * math.sin(2.0 * math.pi * 739.99 * t)
        ) * math.exp(-t * 4.8)
        snap = rng.uniform(-1.0, 1.0) * math.exp(-t * 45.0) * 0.75
        env = env_ad(t, 0.002, 0.70)
        out[i] = soft_clip((sub * 0.9 + chord * 0.75 + snap) * env, 1.9) * 0.88
    return out


def synth_sfx_hit(rng: random.Random) -> list[float]:
    """Bone crunch hit: dry double-crack + dull impact thud."""
    dur = 0.14
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        crunch1 = rng.uniform(-1.0, 1.0) * math.exp(-t * 95.0)
        crunch2 = rng.uniform(-1.0, 1.0) * math.exp(-max(0.0, t - 0.025) * 110.0) if t >= 0.025 else 0.0
        thud = math.sin(2.0 * math.pi * (160.0 - 70.0 * t / dur) * t) * math.exp(-t * 32.0)
        out[i] = soft_clip((crunch1 * 0.75 + crunch2 * 0.65 + thud * 0.7) * env_ad(t, 0.001, 0.13), 1.9) * 0.84
    return out


def synth_sfx_crit(_rng: random.Random) -> list[float]:
    """Critical enchanted strike: crystalline fifth chime (A5 -> E6 -> A6)."""
    dur = 0.28
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s1 = math.sin(2.0 * math.pi * 880.0 * t) * math.exp(-t * 14.0)
        s2 = math.sin(2.0 * math.pi * 1318.51 * t) * math.exp(-max(0.0, t - 0.03) * 11.0)
        s3 = tri(1760.0 * t) * math.exp(-max(0.0, t - 0.055) * 10.0) * 0.55
        out[i] = soft_clip((s1 * 0.55 + s2 * 0.65 + s3) * env_ad(t, 0.002, 0.27), 1.35) * 0.85
    return out


def synth_sfx_shield_block(rng: random.Random) -> list[float]:
    """Iron/stone shield parry clang: metallic bell partials + stone scrape."""
    dur = 0.30
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        clang = (
            0.55 * math.sin(2.0 * math.pi * 620.0 * t)
            + 0.45 * math.sin(2.0 * math.pi * 987.0 * t)
            + 0.30 * math.sin(2.0 * math.pi * 1540.0 * t)
        ) * math.exp(-t * 11.0)
        spark = rng.uniform(-1.0, 1.0) * math.exp(-t * 95.0) * 0.55
        out[i] = soft_clip((clang + spark) * env_ad(t, 0.001, 0.29), 1.65) * 0.84
    return out


def synth_sfx_emp_blast(rng: random.Random) -> list[float]:
    """Fire keg explosion: deep oak barrel boom + crackling fire & debris."""
    dur = 0.82
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_sub = 0.0
    lp = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        sub_f = 36.0 + 230.0 * math.exp(-t * 11.0)
        ph_sub += sub_f / SAMPLE_RATE
        boom = math.sin(2.0 * math.pi * ph_sub) * math.exp(-t * 4.2)
        noise = rng.uniform(-1.0, 1.0)
        lp += (0.25 * math.exp(-t * 3.8) + 0.025) * (noise - lp)
        crackle = noise * math.exp(-t * 6.5) * (0.95 if (i % 37) < 4 else 0.12)
        env = env_ad(t, 0.004, 0.80)
        out[i] = soft_clip((boom * 0.95 + lp * 1.45 + crackle * 0.45) * env, 2.0) * 0.88
    return out


def synth_sfx_reload(rng: random.Random) -> list[float]:
    """Flintlock/crossbow mechanical crank & powder ram."""
    dur = 0.48
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        if t < 0.09:
            s += (tri(380.0 * t) + 0.4 * rng.uniform(-1.0, 1.0)) * math.exp(-t * 70.0) * 0.65
        if 0.16 <= t < 0.28:
            dt = t - 0.16
            s += (math.sin(2.0 * math.pi * 560.0 * dt) + 0.35 * rng.uniform(-1.0, 1.0)) * math.exp(-dt * 55.0) * 0.75
        if t >= 0.28:
            dt = t - 0.28
            s += (math.sin(2.0 * math.pi * 780.0 * dt) + 0.4 * tri(1170.0 * dt)) * math.exp(-dt * 38.0) * 0.75
        out[i] = soft_clip(s, 1.35) * 0.82
    return out


def synth_sfx_empty(_rng: random.Random) -> list[float]:
    """Dry flintlock click."""
    dur = 0.11
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = (tri(1100.0 * t) + 0.4 * math.sin(2.0 * math.pi * 2200.0 * t)) * math.exp(-t * 95.0)
        out[i] = soft_clip(s, 1.4) * 0.75
    return out


def synth_sfx_lockon(_rng: random.Random) -> list[float]:
    """Frost crystal shatter / arcane ward chime."""
    dur = 0.34
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        if t < 0.14:
            s += math.sin(2.0 * math.pi * 1174.66 * t) * env_ad(t, 0.004, 0.13)
        if t >= 0.12:
            dt = t - 0.12
            s += (math.sin(2.0 * math.pi * 1760.0 * dt) + 0.35 * tri(2637.0 * dt)) * env_ad(dt, 0.004, 0.21)
        out[i] = soft_clip(s * 0.75, 1.25) * 0.80
    return out


def synth_sfx_damage(rng: random.Random) -> list[float]:
    """Castle gate heavy slam impact."""
    dur = 0.42
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        ph += (95.0 - 50.0 * (t / dur)) / SAMPLE_RATE
        thud = math.sin(2.0 * math.pi * ph) * math.exp(-t * 8.5)
        timber = math.sin(2.0 * math.pi * 145.0 * t) * math.exp(-t * 14.0) * 0.45
        splinter = rng.uniform(-1.0, 1.0) * math.exp(-t * 28.0) * 0.55
        out[i] = soft_clip((thud * 0.95 + timber + splinter) * env_ad(t, 0.003, 0.40), 2.0) * 0.86
    return out


def synth_sfx_countdown(_rng: random.Random) -> list[float]:
    """Forge anvil / war-bell countdown strike."""
    dur = 0.30
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        bell = 0.65 * math.sin(2.0 * math.pi * 587.33 * t) + 0.35 * tri(1174.66 * t)
        out[i] = soft_clip(bell * env_ad(t, 0.003, 0.28), 1.25) * 0.80
    return out


def synth_sfx_go(_rng: random.Random) -> list[float]:
    """Heroic war-horn fanfare (D major triad)."""
    dur = 0.55
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    freqs = (293.66, 369.99, 440.00, 587.33)
    for i in range(n):
        t = i / SAMPLE_RATE
        horn = sum((0.65 * saw(f * t) + 0.35 * math.sin(2.0 * math.pi * f * t)) for f in freqs) * 0.24
        out[i] = soft_clip(horn * env_adsr(t, dur, 0.025, 0.08, 0.72, 0.18), 1.4) * 0.85
    return out


def synth_sfx_overdrive(_rng: random.Random) -> list[float]:
    """Time Freeze arcane spell cast: crystalline chime swell + deep sub pulse."""
    dur = 0.88
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_down = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        f_down = 360.0 * math.exp(-t * 3.5) + 42.0
        ph_down += f_down / SAMPLE_RATE
        sub = math.sin(2.0 * math.pi * ph_down) * 0.75
        chime = (
            0.5 * math.sin(2.0 * math.pi * (880.0 - 220.0 * t) * t)
            + 0.4 * math.sin(2.0 * math.pi * (1318.5 - 300.0 * t) * t)
            + 0.25 * tri(1760.0 * t)
        ) * 0.55
        env = env_adsr(t, dur, 0.015, 0.18, 0.68, 0.36)
        out[i] = soft_clip((sub + chime) * env, 1.6) * 0.86
    return out


def synth_sfx_ui_hover(_rng: random.Random) -> list[float]:
    """Soft oak/parchment tick."""
    dur = 0.07
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = math.sin(2.0 * math.pi * (740.0 + 220.0 * t / dur) * t) * env_ad(t, 0.002, 0.065)
        out[i] = s * 0.52
    return out


def synth_sfx_ui_select(_rng: random.Random) -> list[float]:
    """Crisp guild crest chime."""
    dur = 0.20
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        f = 587.33 if t < 0.065 else 880.00
        s = (0.7 * math.sin(2.0 * math.pi * f * t) + 0.3 * tri(f * 2.0 * t)) * env_ad(t, 0.002, 0.19)
        out[i] = soft_clip(s, 1.2) * 0.76
    return out


def synth_sfx_decoy_penalty(_rng: random.Random) -> list[float]:
    """Low dissonant goblin horn jeer."""
    dur = 0.40
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        f1 = 196.0 if t < 0.18 else 146.83
        f2 = 207.65 if t < 0.18 else 155.56
        s = (saw(f1 * t) + tri(f2 * t)) * 0.45 * env_adsr(t, dur, 0.008, 0.06, 0.75, 0.09)
        out[i] = soft_clip(s, 1.45) * 0.80
    return out


def synth_music_stems(rng: random.Random) -> tuple[list[float], list[float], list[float], list[float]]:
    """Synthesize phase-locked 16.0s (120 BPM, 8 bars) orchestral-fantasy stems in D minor."""
    dur = 16.0
    n = int(dur * SAMPLE_RATE)
    base_l = [0.0] * n
    base_r = [0.0] * n
    comb_l = [0.0] * n
    comb_r = [0.0] * n

    # Heroic D minor progression (2 bars each: Dm, Bb, Gm, A7)
    bass_roots = [38, 38, 34, 34, 31, 31, 33, 33]
    lute_chords = [
        (62, 65, 69, 74),  # Dm
        (62, 65, 69, 72),  # Dm7
        (58, 62, 65, 70),  # Bb
        (58, 62, 65, 69),  # Bbmaj7
        (55, 58, 62, 67),  # Gm
        (55, 58, 62, 65),  # Gm7
        (57, 61, 64, 69),  # A
        (57, 61, 64, 67),  # A7
    ]
    step_dur = 0.125
    total_steps = 128

    cello_lp = 0.0
    brass_lp = 0.0

    for i in range(n):
        t = i / SAMPLE_RATE
        step_idx = min(total_steps - 1, int(t / step_dur))
        bar_idx = step_idx // 16
        step_in_bar = step_idx % 16
        step_t = t - step_idx * step_dur

        # Driving war-cello / contrabass ostinato
        root_midi = bass_roots[bar_idx]
        bass_midi = root_midi + (7 if (step_in_bar % 4 == 2) else 0)
        bass_hz = midi_to_hz(bass_midi)
        cello_raw = 0.65 * saw(bass_hz * t) + 0.35 * tri(bass_hz * 0.5 * t)
        cello_env = env_ad(step_t, 0.008, 0.115)
        cello_lp += 0.18 * (cello_raw * cello_env - cello_lp)

        # Plucked medieval lute/harp arpeggio + warm string pad in base stem
        chord = lute_chords[bar_idx]
        lute_note = chord[(step_in_bar * 3) % 4]
        lute_hz = midi_to_hz(lute_note)
        lute = (0.7 * tri(lute_hz * t) + 0.3 * math.sin(2.0 * math.pi * lute_hz * 2.0 * t)) * env_ad(step_t, 0.003, 0.11)

        pad = 0.0
        for c_idx, n_midi in enumerate(chord[:3]):
            hz = midi_to_hz(n_midi - 12)
            pad += math.sin(2.0 * math.pi * hz * t + 0.25 * c_idx)
        pad *= 0.09 * (0.85 + 0.15 * math.sin(2.0 * math.pi * 0.25 * t))

        b_sample = soft_clip(cello_lp * 0.85 + lute * 0.22 + pad, 1.2) * 0.65
        base_l[i] = b_sample + 0.05 * lute
        base_r[i] = b_sample - 0.05 * lute

        # Combat stem: heroic brass ostinato + war drums (taiko/timpani + marching snare + tambourine)
        brass_note = chord[(step_in_bar // 2) % 4] + 12
        brass_hz = midi_to_hz(brass_note)
        brass_raw = 0.65 * saw(brass_hz * t) + 0.35 * saw(brass_hz * 1.004 * t)
        brass_env = env_ad(step_t, 0.006, 0.115)
        brass_lp += 0.24 * (brass_raw * brass_env - brass_lp)
        pan = 0.5 + 0.3 * math.sin(2.0 * math.pi * 0.5 * t)

        # Taiko/Timpani on beats
        beat_t = t % 0.5
        taiko_f = 52.0 + 95.0 * math.exp(-beat_t * 28.0)
        taiko = math.sin(2.0 * math.pi * taiko_f * beat_t) * math.exp(-beat_t * 11.0) * 0.62

        # Marching snare on beats 2 & 4
        snare_cycle_t = (t - 0.5) % 1.0 if t >= 0.5 else 1.0
        snare = rng.uniform(-1.0, 1.0) * math.exp(-snare_cycle_t * 24.0) * 0.28

        # Tambourine / shaker on off-beats
        shaker = 0.0
        if step_in_bar % 2 == 1:
            shaker = rng.uniform(-1.0, 1.0) * math.exp(-step_t * 65.0) * 0.14

        comb_l[i] = soft_clip(brass_lp * (0.95 - pan * 0.5) + taiko + snare + shaker, 1.3) * 0.72
        comb_r[i] = soft_clip(brass_lp * (0.45 + pan * 0.5) + taiko + snare - shaker * 0.7, 1.3) * 0.72

    return base_l, base_r, comb_l, comb_r


def synth_announcer_cue(notes_hz: list[tuple[float, float, float]]) -> list[float]:
    """Synthesize a heroic brass/chime fantasy fanfare cue."""
    total_dur = sum(d for _, d, _ in notes_hz) + 0.14
    n = int(total_dur * SAMPLE_RATE)
    out = [0.0] * n
    cursor = 0.0
    for freq, dur, _mod_hz in notes_hz:
        start_i = int(cursor * SAMPLE_RATE)
        seg_n = int(dur * SAMPLE_RATE)
        for j in range(seg_n):
            idx = start_i + j
            if idx >= n:
                break
            t = j / SAMPLE_RATE
            env = env_adsr(t, dur, 0.014, 0.04, 0.78, 0.06)
            brass = 0.55 * saw(freq * t) + 0.45 * tri(freq * t)
            octave_chime = math.sin(2.0 * math.pi * freq * 2.0 * t) * 0.35
            out[idx] += soft_clip((brass * 0.75 + octave_chime) * env, 1.35) * 0.78
        cursor += dur * 0.88
    return out


def main() -> None:
    if shutil.which("ffmpeg") is None:
        raise RuntimeError("ffmpeg is required in PATH to encode .ogg assets")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    rng = random.Random(202604)

    sfx_specs = {
        "sfx_pistol.ogg": synth_sfx_pistol,
        "sfx_shotgun.ogg": synth_sfx_shotgun,
        "sfx_smg.ogg": synth_sfx_smg,
        "sfx_rail.ogg": synth_sfx_rail,
        "sfx_hit.ogg": synth_sfx_hit,
        "sfx_crit.ogg": synth_sfx_crit,
        "sfx_shield_block.ogg": synth_sfx_shield_block,
        "sfx_emp_blast.ogg": synth_sfx_emp_blast,
        "sfx_reload.ogg": synth_sfx_reload,
        "sfx_empty.ogg": synth_sfx_empty,
        "sfx_lockon.ogg": synth_sfx_lockon,
        "sfx_damage.ogg": synth_sfx_damage,
        "sfx_countdown.ogg": synth_sfx_countdown,
        "sfx_go.ogg": synth_sfx_go,
        "sfx_overdrive.ogg": synth_sfx_overdrive,
        "sfx_ui_hover.ogg": synth_sfx_ui_hover,
        "sfx_ui_select.ogg": synth_sfx_ui_select,
        "sfx_decoy_penalty.ogg": synth_sfx_decoy_penalty,
    }

    ann_specs: dict[str, list[tuple[float, float, float]]] = {
        "ann_breach.ogg": [(293.66, 0.14, 12.0), (440.00, 0.14, 14.0), (587.33, 0.28, 10.0)],
        "ann_headshot.ogg": [(587.33, 0.11, 18.0), (880.00, 0.24, 14.0)],
        "ann_crossfire.ogg": [(440.00, 0.12, 16.0), (587.33, 0.12, 16.0), (739.99, 0.26, 12.0)],
        "ann_overdrive.ogg": [(392.00, 0.13, 12.0), (493.88, 0.13, 14.0), (587.33, 0.15, 16.0), (783.99, 0.34, 10.0)],
        "ann_boss.ogg": [(146.83, 0.24, 6.0), (138.59, 0.24, 6.0), (130.81, 0.40, 5.0)],
        "ann_victory.ogg": [(293.66, 0.14, 10.0), (369.99, 0.14, 10.0), (440.00, 0.16, 10.0), (587.33, 0.44, 8.0)],
        "ann_gameover.ogg": [(293.66, 0.20, 8.0), (261.63, 0.20, 8.0), (220.00, 0.22, 6.0), (196.00, 0.40, 5.0)],
        "ann_draw.ogg": [(440.00, 0.10, 20.0), (659.25, 0.24, 16.0)],
        "ann_false_start.ogg": [(220.00, 0.16, 14.0), (164.81, 0.26, 12.0)],
    }

    hall_af = "highpass=f=120,lowpass=f=4800,aecho=0.8:0.5:65:0.30,compand=attacks=0.01:decays=0.12:points=-80/-80|-20/-12|0/-2"

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)

        for filename, fn in sfx_specs.items():
            wav_p = tmp / f"{filename}.wav"
            ogg_p = OUT_DIR / filename
            write_wav_mono(wav_p, fn(rng))
            encode_ogg(wav_p, ogg_p, quality=4)

        for filename, spec in ann_specs.items():
            wav_p = tmp / f"{filename}.wav"
            ogg_p = OUT_DIR / filename
            write_wav_mono(wav_p, synth_announcer_cue(spec))
            encode_ogg(wav_p, ogg_p, af_filter=hall_af, quality=4)

        base_l, base_r, comb_l, comb_r = synth_music_stems(rng)
        base_wav = tmp / "bgm_base.wav"
        comb_wav = tmp / "bgm_combat.wav"
        write_wav_stereo(base_wav, base_l, base_r)
        write_wav_stereo(comb_wav, comb_l, comb_r)
        encode_ogg(base_wav, OUT_DIR / "bgm_base.ogg", quality=4)
        encode_ogg(comb_wav, OUT_DIR / "bgm_combat.ogg", quality=4)

    generated = sorted(OUT_DIR.glob("*.ogg"))
    print(f"Generated {len(generated)} fantasy audio files in {OUT_DIR}:")
    for p in generated:
        size = p.stat().st_size
        print(f"  {p.name}: {size} bytes")
        if size <= 1024:
            raise RuntimeError(f"Generated audio too small ({size} bytes): {p}")


if __name__ == "__main__":
    main()
