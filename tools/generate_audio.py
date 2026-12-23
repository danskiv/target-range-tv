#!/usr/bin/env python3
"""Deterministic arcade audio asset generator for PULSE STRIKE v3.0.

Synthesizes punchy arcade SFX, phase-locked 120 BPM cyber-synthwave music
stems, and radio-filtered cyber-tactical announcer callout cues into
`tv-godot/assets/audio/*.ogg` using Python stdlib + `ffmpeg`.
"""

from __future__ import annotations

import math
import os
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
    dur = 0.22
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    sub_ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 160.0 + 1350.0 * math.exp(-t * 48.0)
        ph += freq / SAMPLE_RATE
        sub_ph += (110.0 * math.exp(-t * 16.0) + 55.0) / SAMPLE_RATE
        click = (rng.uniform(-1.0, 1.0)) * math.exp(-t * 180.0)
        body = math.sin(2.0 * math.pi * ph) + 0.45 * saw(ph)
        sub = math.sin(2.0 * math.pi * sub_ph) * math.exp(-t * 20.0)
        env = env_ad(t, 0.002, 0.21)
        out[i] = soft_clip((body * 0.65 + sub * 0.5 + click * 0.7) * env, 1.8) * 0.85
    return out


def synth_sfx_shotgun(rng: random.Random) -> list[float]:
    dur = 0.42
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    lp = 0.0
    sub_ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        noise = rng.uniform(-1.0, 1.0)
        cutoff = 0.35 * math.exp(-t * 7.0) + 0.04
        lp += cutoff * (noise - lp)
        sub_freq = 48.0 + 180.0 * math.exp(-t * 26.0)
        sub_ph += sub_freq / SAMPLE_RATE
        boom = math.sin(2.0 * math.pi * sub_ph) * math.exp(-t * 9.0)
        crack = noise * math.exp(-t * 55.0)
        env = env_ad(t, 0.002, 0.40)
        out[i] = soft_clip((lp * 1.4 + boom * 0.9 + crack * 0.8) * env, 2.2) * 0.88
    return out


def synth_sfx_smg(rng: random.Random) -> list[float]:
    dur = 0.13
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 210.0 + 1600.0 * math.exp(-t * 68.0)
        ph += freq / SAMPLE_RATE
        snap = rng.uniform(-1.0, 1.0) * math.exp(-t * 110.0)
        tone = (0.6 * square(ph, 0.35) + 0.6 * math.sin(2.0 * math.pi * ph)) * env_ad(t, 0.001, 0.12)
        out[i] = soft_clip((tone + snap * 0.75), 1.9) * 0.82
    return out


def synth_sfx_rail(rng: random.Random) -> list[float]:
    dur = 0.68
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph1 = 0.0
    ph2 = 0.0
    sub_ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        f1 = 180.0 + 2800.0 * math.exp(-t * 28.0)
        f2 = 340.0 + 950.0 * math.exp(-t * 9.0)
        ph1 += f1 / SAMPLE_RATE
        ph2 += f2 / SAMPLE_RATE
        sub_ph += (52.0 + 240.0 * math.exp(-t * 18.0)) / SAMPLE_RATE
        zap = (saw(ph1) + 0.5 * square(ph2, 0.25)) * math.exp(-t * 7.5)
        ring = math.sin(2.0 * math.pi * ph2 * 1.5) * math.exp(-t * 4.5) * 0.45
        sub = math.sin(2.0 * math.pi * sub_ph) * math.exp(-t * 6.5)
        crack = rng.uniform(-1.0, 1.0) * math.exp(-t * 42.0) * 0.7
        env = env_ad(t, 0.002, 0.66)
        out[i] = soft_clip((zap * 0.7 + ring + sub * 0.8 + crack) * env, 2.0) * 0.88
    return out


def synth_sfx_hit(rng: random.Random) -> list[float]:
    dur = 0.11
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 1250.0 - 450.0 * (t / dur)
        ph += freq / SAMPLE_RATE
        tick = rng.uniform(-1.0, 1.0) * math.exp(-t * 200.0) * 0.45
        tone = math.sin(2.0 * math.pi * ph) * env_ad(t, 0.001, 0.10)
        out[i] = soft_clip(tone * 0.85 + tick, 1.4) * 0.82
    return out


def synth_sfx_crit(_rng: random.Random) -> list[float]:
    dur = 0.26
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        f1 = 1567.98  # G6
        f2 = 2093.00 if t > 0.045 else 1567.98  # C7
        s1 = math.sin(2.0 * math.pi * f1 * t) * math.exp(-t * 14.0)
        s2 = math.sin(2.0 * math.pi * f2 * t) * math.exp(-max(0.0, t - 0.045) * 11.0)
        shimmer = tri(f2 * 1.5 * t) * math.exp(-t * 18.0) * 0.3
        out[i] = soft_clip((s1 * 0.6 + s2 * 0.75 + shimmer) * env_ad(t, 0.002, 0.25), 1.4) * 0.85
    return out


def synth_sfx_shield_block(rng: random.Random) -> list[float]:
    dur = 0.28
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 540.0 + 320.0 * math.exp(-t * 25.0)
        ph += freq / SAMPLE_RATE
        fm = math.sin(2.0 * math.pi * ph + 2.2 * math.sin(2.0 * math.pi * (freq * 1.41) * t))
        buzz = square(110.0 * t, 0.5) * math.exp(-t * 16.0) * 0.3
        noise = rng.uniform(-1.0, 1.0) * math.exp(-t * 80.0) * 0.4
        out[i] = soft_clip((fm * 0.75 + buzz + noise) * env_ad(t, 0.002, 0.27), 1.6) * 0.82
    return out


def synth_sfx_emp_blast(rng: random.Random) -> list[float]:
    dur = 0.75
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_sub = 0.0
    ph_z = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        sub_f = 38.0 + 260.0 * math.exp(-t * 10.0)
        z_f = 180.0 + 1800.0 * math.exp(-t * 7.0) + 120.0 * math.sin(2.0 * math.pi * 24.0 * t)
        ph_sub += sub_f / SAMPLE_RATE
        ph_z += z_f / SAMPLE_RATE
        sub = math.sin(2.0 * math.pi * ph_sub) * math.exp(-t * 4.5)
        zap = (saw(ph_z) * 0.5 + math.sin(2.0 * math.pi * ph_z) * 0.5) * math.exp(-t * 5.5)
        crackle = rng.uniform(-1.0, 1.0) * math.exp(-t * 9.0) * (1.0 if (i % 19) < 5 else 0.2)
        env = env_ad(t, 0.004, 0.73)
        out[i] = soft_clip((sub * 0.85 + zap * 0.65 + crackle * 0.5) * env, 1.9) * 0.88
    return out


def synth_sfx_reload(_rng: random.Random) -> list[float]:
    dur = 0.46
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        # Click 1: mag out at 0.0s
        if t < 0.09:
            s += square(420.0 * t, 0.3) * math.exp(-t * 65.0) * 0.6
        # Click 2: mag lock at 0.16s
        if 0.16 <= t < 0.28:
            dt = t - 0.16
            s += (math.sin(2.0 * math.pi * 680.0 * dt) + 0.5 * square(920.0 * dt)) * math.exp(-dt * 45.0) * 0.7
        # Charge slide at 0.26..0.45s
        if t >= 0.26:
            dt = t - 0.26
            freq = 440.0 + 720.0 * (dt / 0.20)
            s += math.sin(2.0 * math.pi * freq * dt) * env_ad(dt, 0.01, 0.18) * 0.65
        out[i] = soft_clip(s, 1.3) * 0.82
    return out


def synth_sfx_empty(_rng: random.Random) -> list[float]:
    dur = 0.12
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = (square(950.0 * t, 0.25) + 0.5 * math.sin(2.0 * math.pi * 1900.0 * t)) * math.exp(-t * 90.0)
        out[i] = soft_clip(s, 1.5) * 0.75
    return out


def synth_sfx_lockon(_rng: random.Random) -> list[float]:
    dur = 0.36
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        if t < 0.12:
            s = math.sin(2.0 * math.pi * 980.0 * t) * env_adsr(t, 0.12, 0.005, 0.03, 0.7, 0.03)
        elif 0.16 <= t < 0.34:
            dt = t - 0.16
            s = math.sin(2.0 * math.pi * 1320.0 * dt) * env_adsr(dt, 0.18, 0.005, 0.04, 0.75, 0.05)
        out[i] = soft_clip(s * 0.8, 1.3) * 0.8
    return out


def synth_sfx_damage(rng: random.Random) -> list[float]:
    dur = 0.38
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        ph += (115.0 - 65.0 * (t / dur)) / SAMPLE_RATE
        thud = math.sin(2.0 * math.pi * ph) * math.exp(-t * 10.0)
        buzz = saw(145.0 * t) * math.exp(-t * 8.0) * 0.45
        noise = rng.uniform(-1.0, 1.0) * math.exp(-t * 24.0) * 0.5
        out[i] = soft_clip((thud * 0.85 + buzz + noise) * env_ad(t, 0.003, 0.36), 2.0) * 0.86
    return out


def synth_sfx_countdown(_rng: random.Random) -> list[float]:
    dur = 0.28
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        tone = 0.7 * math.sin(2.0 * math.pi * 880.0 * t) + 0.3 * tri(1760.0 * t)
        out[i] = soft_clip(tone * env_ad(t, 0.004, 0.26), 1.2) * 0.8
    return out


def synth_sfx_go(_rng: random.Random) -> list[float]:
    dur = 0.48
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    freqs = (523.25, 659.25, 783.99, 1046.50)
    for i in range(n):
        t = i / SAMPLE_RATE
        s = sum(math.sin(2.0 * math.pi * f * t) for f in freqs) * 0.26
        s += 0.25 * saw(523.25 * t) * math.exp(-t * 6.0)
        out[i] = soft_clip(s * env_ad(t, 0.004, 0.46), 1.4) * 0.85
    return out


def synth_sfx_overdrive(_rng: random.Random) -> list[float]:
    dur = 0.85
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    ph_down = 0.0
    ph_up = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        f_down = 480.0 * math.exp(-t * 3.2) + 45.0
        f_up = 220.0 + 880.0 * (t / dur)
        ph_down += f_down / SAMPLE_RATE
        ph_up += f_up / SAMPLE_RATE
        sub = math.sin(2.0 * math.pi * ph_down) * 0.7
        swell = (saw(ph_up) + math.sin(2.0 * math.pi * ph_up * 1.5)) * 0.4
        env = env_adsr(t, dur, 0.02, 0.2, 0.65, 0.35)
        out[i] = soft_clip((sub + swell) * env, 1.7) * 0.86
    return out


def synth_sfx_ui_hover(_rng: random.Random) -> list[float]:
    dur = 0.07
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        s = math.sin(2.0 * math.pi * (1100.0 + 300.0 * t / dur) * t) * env_ad(t, 0.002, 0.065)
        out[i] = s * 0.55
    return out


def synth_sfx_ui_select(_rng: random.Random) -> list[float]:
    dur = 0.18
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        f = 880.0 if t < 0.06 else 1318.5
        s = (0.7 * math.sin(2.0 * math.pi * f * t) + 0.3 * tri(f * 2.0 * t)) * env_ad(t, 0.002, 0.17)
        out[i] = soft_clip(s, 1.2) * 0.75
    return out


def synth_sfx_decoy_penalty(_rng: random.Random) -> list[float]:
    dur = 0.40
    n = int(dur * SAMPLE_RATE)
    out = [0.0] * n
    for i in range(n):
        t = i / SAMPLE_RATE
        f1 = 220.0 if t < 0.18 else 155.0
        f2 = 233.0 if t < 0.18 else 165.0
        s = (saw(f1 * t) + square(f2 * t, 0.4)) * 0.45 * env_adsr(t, dur, 0.005, 0.05, 0.75, 0.08)
        out[i] = soft_clip(s, 1.5) * 0.80
    return out


def synth_music_stems(rng: random.Random) -> tuple[list[float], list[float], list[float], list[float]]:
    """Synthesize phase-locked 16.0s (120 BPM, 8 bars) base & combat stereo stems."""
    dur = 16.0  # 32 beats at 120 BPM -> 0.5s/beat, 0.125s per 16th note
    n = int(dur * SAMPLE_RATE)
    base_l = [0.0] * n
    base_r = [0.0] * n
    comb_l = [0.0] * n
    comb_r = [0.0] * n

    # Minor cyber-synthwave chord progression (2 bars each: Cm, Ab, Fm, G)
    bass_roots = [36, 36, 32, 32, 29, 29, 31, 31]  # MIDI notes
    arp_chords = [
        (60, 63, 67, 72),  # Cm
        (60, 63, 67, 70),  # Cm7
        (56, 60, 63, 68),  # Ab
        (56, 60, 63, 67),  # Abmaj7
        (53, 56, 60, 65),  # Fm
        (53, 56, 60, 63),  # Fm7
        (55, 59, 62, 67),  # G
        (55, 59, 62, 65),  # G7
    ]
    step_dur = 0.125  # 16th note
    total_steps = 128

    bass_lp = 0.0
    arp_lp = 0.0

    for i in range(n):
        t = i / SAMPLE_RATE
        step_idx = min(total_steps - 1, int(t / step_dur))
        bar_idx = step_idx // 16
        step_in_bar = step_idx % 16
        step_t = t - step_idx * step_dur

        # Driving 16th-note octave synthwave bassline (always in base stem)
        root_midi = bass_roots[bar_idx]
        bass_midi = root_midi + (12 if (step_in_bar % 4 == 2) else 0)
        bass_hz = midi_to_hz(bass_midi)
        bass_raw = 0.65 * saw(bass_hz * t) + 0.35 * square(bass_hz * 0.5 * t, 0.5)
        bass_env = env_ad(step_t, 0.004, 0.115)
        # Filter sweep over 4 bars
        cutoff = 0.14 + 0.10 * math.sin(2.0 * math.pi * (t / 8.0))
        bass_lp += cutoff * (bass_raw * bass_env - bass_lp)

        # Warm cyber pad in base stem
        chord = arp_chords[bar_idx]
        pad = 0.0
        for c_idx, n_midi in enumerate(chord[:3]):
            hz = midi_to_hz(n_midi)
            pad += math.sin(2.0 * math.pi * hz * t + 0.3 * c_idx)
        pad *= 0.08 * (0.85 + 0.15 * math.sin(2.0 * math.pi * 0.25 * t))

        b_sample = soft_clip(bass_lp * 0.95 + pad, 1.2) * 0.65
        base_l[i] = b_sample + 0.05 * math.sin(2.0 * math.pi * midi_to_hz(chord[1]) * t)
        base_r[i] = b_sample - 0.05 * math.sin(2.0 * math.pi * midi_to_hz(chord[2]) * t)

        # Combat stem: 16th-note stereo arpeggio + punchy kick + snare + hi-hat
        arp_note = chord[(step_in_bar * 3 + (step_in_bar // 4)) % 4]
        arp_hz = midi_to_hz(arp_note + 12)
        arp_raw = 0.6 * saw(arp_hz * t) + 0.4 * square(arp_hz * t, 0.3)
        arp_env = env_ad(step_t, 0.003, 0.11)
        arp_lp += 0.28 * (arp_raw * arp_env - arp_lp)
        pan = 0.5 + 0.35 * math.sin(2.0 * math.pi * 0.5 * t)

        # Kick on beats (step % 4 == 0)
        beat_t = t % 0.5
        kick_f = 46.0 + 115.0 * math.exp(-beat_t * 36.0)
        kick = math.sin(2.0 * math.pi * kick_f * beat_t) * math.exp(-beat_t * 14.0) * 0.55

        # Snare on beats 2 & 4 (step % 8 == 4)
        snare_cycle_t = (t - 0.5) % 1.0 if t >= 0.5 else 1.0
        snare = rng.uniform(-1.0, 1.0) * math.exp(-snare_cycle_t * 22.0) * 0.28

        # Off-beat closed hat
        hat = 0.0
        if step_in_bar % 2 == 1:
            hat = rng.uniform(-1.0, 1.0) * math.exp(-step_t * 70.0) * 0.16

        comb_l[i] = soft_clip(arp_lp * (1.0 - pan * 0.6) + kick + snare + hat, 1.3) * 0.72
        comb_r[i] = soft_clip(arp_lp * (0.4 + pan * 0.6) + kick + snare - hat * 0.8, 1.3) * 0.72

    return base_l, base_r, comb_l, comb_r


def synth_announcer_cue(notes_hz: list[tuple[float, float, float]]) -> list[float]:
    """Synthesize a distinct multi-syllable cyber-tactical vocoder/chime cue."""
    total_dur = sum(d for _, d, _ in notes_hz) + 0.12
    n = int(total_dur * SAMPLE_RATE)
    out = [0.0] * n
    cursor = 0.0
    for freq, dur, mod_hz in notes_hz:
        start_i = int(cursor * SAMPLE_RATE)
        seg_n = int(dur * SAMPLE_RATE)
        for j in range(seg_n):
            idx = start_i + j
            if idx >= n:
                break
            t = j / SAMPLE_RATE
            env = env_adsr(t, dur, 0.008, 0.03, 0.75, 0.04)
            carrier = 0.6 * saw(freq * t) + 0.4 * square(freq * 0.5 * t, 0.4)
            formant = 0.55 + 0.45 * math.sin(2.0 * math.pi * mod_hz * t)
            chime = math.sin(2.0 * math.pi * freq * 2.0 * t) * 0.35
            out[idx] += soft_clip((carrier * formant + chime) * env, 1.5) * 0.78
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
        "ann_breach.ogg": [(523.25, 0.14, 18.0), (659.25, 0.14, 22.0), (783.99, 0.28, 12.0)],
        "ann_headshot.ogg": [(783.99, 0.11, 28.0), (1046.50, 0.24, 16.0)],
        "ann_crossfire.ogg": [(587.33, 0.12, 24.0), (783.99, 0.12, 24.0), (987.77, 0.26, 18.0)],
        "ann_overdrive.ogg": [(440.0, 0.13, 14.0), (554.37, 0.13, 18.0), (659.25, 0.15, 22.0), (880.0, 0.34, 10.0)],
        "ann_boss.ogg": [(220.0, 0.22, 8.0), (207.65, 0.22, 8.0), (196.0, 0.38, 6.0)],
        "ann_victory.ogg": [(523.25, 0.14, 14.0), (659.25, 0.14, 14.0), (783.99, 0.16, 14.0), (1046.50, 0.42, 10.0)],
        "ann_gameover.ogg": [(392.0, 0.20, 9.0), (349.23, 0.20, 9.0), (311.13, 0.22, 8.0), (261.63, 0.40, 6.0)],
        "ann_draw.ogg": [(659.25, 0.09, 32.0), (987.77, 0.24, 24.0)],
        "ann_false_start.ogg": [(293.66, 0.16, 20.0), (220.0, 0.26, 16.0)],
    }

    radio_af = "highpass=f=320,lowpass=f=3400,aecho=0.8:0.5:45:0.25,compand=attacks=0.01:decays=0.1:points=-80/-80|-20/-12|0/-2"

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
            encode_ogg(wav_p, ogg_p, af_filter=radio_af, quality=4)

        base_l, base_r, comb_l, comb_r = synth_music_stems(rng)
        base_wav = tmp / "bgm_base.wav"
        comb_wav = tmp / "bgm_combat.wav"
        write_wav_stereo(base_wav, base_l, base_r)
        write_wav_stereo(comb_wav, comb_l, comb_r)
        encode_ogg(base_wav, OUT_DIR / "bgm_base.ogg", quality=4)
        encode_ogg(comb_wav, OUT_DIR / "bgm_combat.ogg", quality=4)

    generated = sorted(OUT_DIR.glob("*.ogg"))
    print(f"Generated {len(generated)} audio files in {OUT_DIR}:")
    for p in generated:
        size = p.stat().st_size
        print(f"  {p.name}: {size} bytes")
        if size <= 1024:
            raise RuntimeError(f"Generated audio too small ({size} bytes): {p}")


if __name__ == "__main__":
    main()
