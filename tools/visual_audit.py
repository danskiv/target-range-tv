#!/usr/bin/env python3
"""Automated 720p visual audit for PULSE STRIKE v3.0 under Xvfb + Mesa llvmpipe.

Captures and verifies 5 key game states:
  1. 01_lobby_3d.png
  2. 02_calibration_dot1.png  (bright yellow dot near (64, 36) = 0.05, 0.05)
  3. 03_calibration_dot4.png  (bright yellow dot near (1216, 684) = 0.95, 0.95)
  4. 04_operation_combat.png
  5. 05_party_blitz_podium.png

Uses pure Python stdlib PNG decoding (zlib + struct) with no external dependencies.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import math
import os
import shutil
import struct
import subprocess
import sys
import zlib


EXPECTED_WIDTH = 1280
EXPECTED_HEIGHT = 720
MIN_LUMINANCE_STDDEV = 8.0
CALIB_RADIUS_PX = 30

EXPECTED_FILES = [
    "01_lobby_3d.png",
    "02_calibration_dot1.png",
    "03_calibration_dot4.png",
    "04_operation_combat.png",
    "05_party_blitz_podium.png",
]

CALIB_CORNER_TARGETS = {
    "02_calibration_dot1.png": (64, 36),
    "03_calibration_dot4.png": (1216, 684),
}


@dataclass
class PngImage:
    width: int
    height: int
    channels: int  # 3 (RGB) or 4 (RGBA) or 1 (G) or 2 (GA)
    pixels: bytes  # top-to-bottom raw unpacked scanlines, width * height * channels bytes

    def get_rgb(self, x: int, y: int) -> tuple[int, int, int]:
        idx = (y * self.width + x) * self.channels
        if self.channels >= 3:
            return self.pixels[idx], self.pixels[idx + 1], self.pixels[idx + 2]
        g = self.pixels[idx]
        return g, g, g


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png(path: str) -> PngImage:
    with open(path, "rb") as fh:
        data = fh.read()

    if len(data) < 8 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Invalid PNG signature in {path}")

    pos = 8
    width = 0
    height = 0
    bit_depth = 0
    color_type = -1
    idat_chunks: list[bytes] = []

    while pos + 8 <= len(data):
        length, ctype = struct.unpack("!I4s", data[pos : pos + 8])
        pos += 8
        chunk_data = data[pos : pos + length]
        pos += length + 4  # skip chunk data + CRC32

        if ctype == b"IHDR":
            width, height, bit_depth, color_type, comp, flt, interlace = struct.unpack(
                "!IIBBBBB", chunk_data
            )
            if bit_depth != 8:
                raise ValueError(f"Unsupported PNG bit depth {bit_depth} in {path}")
            if comp != 0 or flt != 0 or interlace != 0:
                raise ValueError(f"Unsupported PNG compression/filter/interlace in {path}")
        elif ctype == b"IDAT":
            idat_chunks.append(chunk_data)
        elif ctype == b"IEND":
            break

    channels_by_type = {0: 1, 2: 3, 4: 2, 6: 4}
    if color_type not in channels_by_type:
        raise ValueError(f"Unsupported PNG color_type {color_type} in {path}")
    bpp = channels_by_type[color_type]

    raw = zlib.decompress(b"".join(idat_chunks))
    stride = width * bpp
    expected_len = (stride + 1) * height
    if len(raw) != expected_len:
        raise ValueError(f"Decompressed PNG size mismatch: got {len(raw)}, expected {expected_len}")

    out = bytearray(width * height * bpp)
    prev_row = bytearray(stride)

    for y in range(height):
        src_start = y * (stride + 1)
        ftype = raw[src_start]
        row = bytearray(raw[src_start + 1 : src_start + 1 + stride])

        if ftype == 0:
            pass
        elif ftype == 1:  # Sub
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:  # Up
            for i in range(stride):
                row[i] = (row[i] + prev_row[i]) & 0xFF
        elif ftype == 3:  # Average
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev_row[i]) >> 1)) & 0xFF
        elif ftype == 4:  # Paeth
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev_row[i]
                c = prev_row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + _paeth_predictor(a, b, c)) & 0xFF
        else:
            raise ValueError(f"Unknown PNG filter type {ftype} at row {y}")

        dst_start = y * stride
        out[dst_start : dst_start + stride] = row
        prev_row = row

    return PngImage(width=width, height=height, channels=bpp, pixels=bytes(out))


def compute_luminance_stddev(img: PngImage) -> float:
    n = img.width * img.height
    if n == 0:
        return 0.0
    buf = img.pixels
    bpp = img.channels
    sum_l = 0.0
    sum_l2 = 0.0
    if bpp >= 3:
        rs = buf[0::bpp]
        gs = buf[1::bpp]
        bs = buf[2::bpp]
        for r, g, b in zip(rs, gs, bs):
            lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sum_l += lum
            sum_l2 += lum * lum
    else:
        for lum in buf[0::bpp]:
            sum_l += lum
            sum_l2 += lum * lum
    mean = sum_l / n
    variance = max(0.0, (sum_l2 / n) - (mean * mean))
    return math.sqrt(variance)


def count_yellow_pixels_near(
    img: PngImage,
    cx: int,
    cy: int,
    radius: int = CALIB_RADIUS_PX,
) -> int:
    hits = 0
    r2 = radius * radius
    x_min = max(0, cx - radius)
    x_max = min(img.width - 1, cx + radius)
    y_min = max(0, cy - radius)
    y_max = min(img.height - 1, cy + radius)
    for y in range(y_min, y_max + 1):
        dy = y - cy
        for x in range(x_min, x_max + 1):
            dx = x - cx
            if dx * dx + dy * dy > r2:
                continue
            r, g, b = img.get_rgb(x, y)
            if r > 180 and g > 160 and b < 120:
                hits += 1
    return hits


def run_capture(args: argparse.Namespace) -> None:
    os.makedirs(args.out_dir, exist_ok=True)
    for name in EXPECTED_FILES:
        stale = os.path.join(args.out_dir, name)
        if os.path.exists(stale):
            os.remove(stale)

    xvfb = shutil.which("xvfb-run")
    if not xvfb:
        raise RuntimeError("xvfb-run not found in PATH")

    cmd = [
        xvfb,
        "-a",
        "-s",
        "-screen 0 1280x720x24",
        args.godot_bin,
        "--rendering-driver",
        "opengl3",
        "--audio-driver",
        "Dummy",
        "--path",
        args.project_path,
        "--",
        f"--visual-audit-out={args.out_dir}",
    ]
    print(f"[INFO] Running visual audit capture: {' '.join(cmd)}")
    proc = subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=args.timeout,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"Godot visual audit exited with {proc.returncode}:\n{proc.stdout}")


def verify_outputs(out_dir: str) -> bool:
    all_ok = True
    rows: list[tuple[str, str, str, str, str]] = []

    for name in EXPECTED_FILES:
        path = os.path.join(out_dir, name)
        if not os.path.isfile(path) or os.path.getsize(path) == 0:
            rows.append((name, "MISSING", "-", "-", "FAIL"))
            all_ok = False
            continue

        try:
            img = decode_png(path)
        except Exception as exc:
            rows.append((name, f"ERR:{exc}", "-", "-", "FAIL"))
            all_ok = False
            continue

        dims = f"{img.width}x{img.height}"
        dims_ok = img.width == EXPECTED_WIDTH and img.height == EXPECTED_HEIGHT
        stddev = compute_luminance_stddev(img)
        lum_ok = stddev > MIN_LUMINANCE_STDDEV

        special_str = "n/a"
        special_ok = True
        if name in CALIB_CORNER_TARGETS:
            cx, cy = CALIB_CORNER_TARGETS[name]
            yellow_hits = count_yellow_pixels_near(img, cx, cy, CALIB_RADIUS_PX)
            special_ok = yellow_hits > 0
            special_str = f"yellow@{cx},{cy}: {yellow_hits}px"

        passed = dims_ok and lum_ok and special_ok
        if not passed:
            all_ok = False
        rows.append((name, dims, f"{stddev:.2f}", special_str, "PASS" if passed else "FAIL"))

    print("\n=== PULSE STRIKE v3.0 Visual Audit Report ===")
    print(f"{'Screenshot':<28} {'Size':<11} {'LumStd':<8} {'CornerCheck':<24} {'Result'}")
    print("-" * 82)
    for name, dims, lum, special, status in rows:
        print(f"{name:<28} {dims:<11} {lum:<8} {special:<24} {status}")
    print("-" * 82)
    print(f"Overall: {'PASS' if all_ok else 'FAIL'} (out_dir={out_dir})")
    return all_ok


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="PULSE STRIKE v3.0 Visual Audit Runner")
    parser.add_argument("--godot-bin", default="/home/ubuntu/.local/bin/godot4")
    parser.add_argument("--project-path", default="/home/ubuntu/target-range-tv/tv-godot")
    parser.add_argument("--out-dir", default="/tmp/pulse_visual_audit")
    parser.add_argument("--timeout", type=int, default=90)
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Skip spawning Godot and verify existing PNGs in --out-dir",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        if not args.verify_only:
            run_capture(args)
        return 0 if verify_outputs(args.out_dir) else 1
    except Exception as exc:
        print(f"[FAIL] Visual audit failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
