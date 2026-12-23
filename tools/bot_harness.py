#!/usr/bin/env python3
"""End-to-end automated QA harness for PULSE STRIKE v3.0.

Zero external dependencies (Python 3 stdlib + minimal RFC6455 asyncio WS client).
Tests:
  1. Headless Godot 4.8 TV Host spawn & port readiness (10s timeout)
  2. UDP LAN Auto-Discovery (:18096 PULSE_DISCOVER -> PULSE_STRIKE_BEACON v3)
  3. 4-Player simultaneous WebSocket connect (P1..P4) + no auto-start check
  4. Calibration single-lock anti-race + 5-point Z-order capture (0..4)
  5. 4-Player 60 Hz AIM stress & action interleaving for 4 seconds
  6. Disconnect & token reclaim test (P2 drops 0.6s while P1/P3/P4 stay active)
"""

from __future__ import annotations

import argparse
import asyncio
import base64
from dataclasses import dataclass, field
import hashlib
import json
import math
import os
import socket
import statistics
import struct
import subprocess
import sys
import time
from typing import Any, Callable


WS_MAGIC_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
EXPECTED_CALIB_POINTS = [
    (0, 0.50, 0.50, "CENTER"),
    (1, 0.05, 0.05, "TOP_LEFT"),
    (2, 0.95, 0.05, "TOP_RIGHT"),
    (3, 0.05, 0.95, "BOTTOM_LEFT"),
    (4, 0.95, 0.95, "BOTTOM_RIGHT"),
]


def now_ms() -> int:
    return int(time.time() * 1000)


class WebSocketClosedError(Exception):
    def __init__(self, code: int = 1000, reason: str = "") -> None:
        super().__init__(f"WebSocket closed ({code}: {reason})")
        self.code = code
        self.reason = reason


class AsyncWsClient:
    """Minimal RFC6455 WebSocket client built purely on Python stdlib asyncio."""

    def __init__(self, host: str, port: int, path: str = "/ws/ctrl") -> None:
        self.host = host
        self.port = port
        self.path = path
        self.reader: asyncio.StreamReader | None = None
        self.writer: asyncio.StreamWriter | None = None
        self._send_lock = asyncio.Lock()
        self._rx_task: asyncio.Task[None] | None = None
        self._cond = asyncio.Condition()
        self.messages: list[dict[str, Any]] = []
        self.closed = False
        self.close_code = 0
        self.close_reason = ""
        self.rx_error: Exception | None = None
        self.seq = 0
        self.msgs_sent = 0
        self.msgs_recv = 0

    async def connect(self, timeout: float = 5.0) -> None:
        self.reader, self.writer = await asyncio.wait_for(
            asyncio.open_connection(self.host, self.port),
            timeout=timeout,
        )
        sock = self.writer.get_extra_info("socket")
        if sock is not None:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        ws_key = base64.b64encode(os.urandom(16)).decode("ascii")
        expected_accept = base64.b64encode(
            hashlib.sha1((ws_key + WS_MAGIC_GUID).encode("ascii")).digest()
        ).decode("ascii")

        req = (
            f"GET {self.path} HTTP/1.1\r\n"
            f"Host: {self.host}:{self.port}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {ws_key}\r\n"
            "Sec-WebSocket-Version: 13\r\n"
            "\r\n"
        )
        self.writer.write(req.encode("ascii"))
        await asyncio.wait_for(self.writer.drain(), timeout=timeout)

        raw_headers = await asyncio.wait_for(self.reader.readuntil(b"\r\n\r\n"), timeout=timeout)
        header_text = raw_headers.decode("iso-8859-1")
        lines = header_text.split("\r\n")
        if not lines or "101" not in lines[0]:
            raise RuntimeError(f"WS handshake failed: {lines[0] if lines else 'empty'}")

        headers: dict[str, str] = {}
        for line in lines[1:]:
            if ":" in line:
                k, v = line.split(":", 1)
                headers[k.strip().lower()] = v.strip()

        if headers.get("sec-websocket-accept", "") != expected_accept:
            raise RuntimeError("WS handshake failed: invalid Sec-WebSocket-Accept")

        self.closed = False
        self._rx_task = asyncio.create_task(self._reader_loop())

    async def send_frame(self, opcode: int, payload: bytes) -> None:
        if self.writer is None or self.closed:
            raise WebSocketClosedError(self.close_code, self.close_reason or "already closed")

        mask_key = os.urandom(4)
        length = len(payload)
        header = bytearray()
        header.append(0x80 | (opcode & 0x0F))
        if length < 126:
            header.append(0x80 | length)
        elif length <= 0xFFFF:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", length))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", length))
        header.extend(mask_key)

        masked = bytes(b ^ mask_key[i & 3] for i, b in enumerate(payload))
        async with self._send_lock:
            if self.writer is None or self.closed:
                raise WebSocketClosedError(self.close_code, self.close_reason)
            self.writer.write(bytes(header) + masked)
            await self.writer.drain()

    async def send_event(
        self,
        ev_type: str,
        player_id: str | None,
        payload: dict[str, Any],
    ) -> int:
        self.seq += 1
        envelope = {
            "v": 3,
            "type": ev_type,
            "ts": now_ms(),
            "seq": self.seq,
            "player_id": player_id,
            "payload": payload,
        }
        raw = json.dumps(envelope, separators=(",", ":")).encode("utf-8")
        await self.send_frame(0x1, raw)
        self.msgs_sent += 1
        return self.seq

    async def close(self, code: int = 1000, reason: str = "bye") -> None:
        if not self.closed:
            try:
                payload = struct.pack("!H", code) + reason.encode("utf-8")
                await self.send_frame(0x8, payload)
            except Exception:
                pass
            self.closed = True
        if self._rx_task is not None and not self._rx_task.done():
            self._rx_task.cancel()
            try:
                await self._rx_task
            except asyncio.CancelledError:
                pass
        if self.writer is not None:
            try:
                self.writer.close()
                await self.writer.wait_closed()
            except Exception:
                pass
            self.writer = None

    def mark_index(self) -> int:
        return len(self.messages)

    async def wait_for(
        self,
        predicate: Callable[[dict[str, Any]], bool],
        timeout: float = 4.0,
        start_idx: int = 0,
    ) -> dict[str, Any]:
        deadline = time.monotonic() + timeout
        idx = start_idx
        async with self._cond:
            while True:
                while idx < len(self.messages):
                    msg = self.messages[idx]
                    idx += 1
                    if predicate(msg):
                        return msg
                if self.closed:
                    raise WebSocketClosedError(self.close_code, self.close_reason)
                if self.rx_error is not None:
                    raise self.rx_error
                rem = deadline - time.monotonic()
                if rem <= 0:
                    raise TimeoutError("Timed out waiting for matching WS message")
                try:
                    await asyncio.wait_for(self._cond.wait(), timeout=rem)
                except asyncio.TimeoutError as exc:
                    raise TimeoutError("Timed out waiting for matching WS message") from exc

    async def _read_one_frame(self) -> tuple[bool, int, bytes]:
        assert self.reader is not None
        b1, b2 = await self.reader.readexactly(2)
        fin = bool(b1 & 0x80)
        opcode = b1 & 0x0F
        masked = bool(b2 & 0x80)
        length = b2 & 0x7F
        if length == 126:
            length = struct.unpack("!H", await self.reader.readexactly(2))[0]
        elif length == 127:
            length = struct.unpack("!Q", await self.reader.readexactly(8))[0]
        mask_key = await self.reader.readexactly(4) if masked else b""
        data = await self.reader.readexactly(length) if length > 0 else b""
        if masked:
            data = bytes(b ^ mask_key[i & 3] for i, b in enumerate(data))
        return fin, opcode, data

    async def _reader_loop(self) -> None:
        fragments: list[bytes] = []
        frag_opcode = 0
        try:
            while not self.closed:
                fin, opcode, data = await self._read_one_frame()
                if opcode == 0x8:  # CLOSE
                    code = struct.unpack("!H", data[:2])[0] if len(data) >= 2 else 1000
                    reason = data[2:].decode("utf-8", errors="replace") if len(data) > 2 else ""
                    self.close_code = code
                    self.close_reason = reason
                    self.closed = True
                    async with self._cond:
                        self._cond.notify_all()
                    return
                if opcode == 0x9:  # PING -> PONG
                    await self.send_frame(0xA, data)
                    continue
                if opcode == 0xA:  # PONG
                    continue

                if opcode != 0x0:
                    frag_opcode = opcode
                    fragments = [data]
                else:
                    fragments.append(data)

                if fin:
                    full = b"".join(fragments)
                    fragments.clear()
                    if frag_opcode == 0x1:
                        obj = json.loads(full.decode("utf-8"))
                        self.msgs_recv += 1
                        async with self._cond:
                            self.messages.append(obj)
                            self._cond.notify_all()
        except asyncio.CancelledError:
            raise
        except (asyncio.IncompleteReadError, ConnectionResetError, BrokenPipeError, EOFError):
            self.closed = True
            async with self._cond:
                self._cond.notify_all()
        except Exception as exc:
            self.rx_error = exc
            self.closed = True
            async with self._cond:
                self._cond.notify_all()


@dataclass
class BotSession:
    idx: int
    device_id: str
    name: str
    client: AsyncWsClient
    player_id: str = ""
    color_hex: str = ""
    reconnect_token: str = ""
    rtts_ms: list[float] = field(default_factory=list)


def wait_for_host_ready(
    proc: subprocess.Popen[str],
    host: str,
    ws_port: int,
    beacon_port: int,
    timeout_sec: float = 10.0,
) -> None:
    deadline = time.monotonic() + timeout_sec
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(0.2)
    try:
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                out = proc.stdout.read() if proc.stdout else ""
                raise RuntimeError(f"Godot exited prematurely ({proc.returncode}):\n{out}")
            try:
                sock.sendto(b"PULSE_DISCOVER", (host, beacon_port))
                data, _ = sock.recvfrom(4096)
                info = json.loads(data.decode("utf-8"))
                if info.get("magic") == "PULSE_STRIKE_BEACON" and int(info.get("ws_port", 0)) == ws_port:
                    return
            except (socket.timeout, OSError, json.JSONDecodeError):
                time.sleep(0.1)
        raise TimeoutError(f"Godot host not ready on ports {ws_port}/{beacon_port} within {timeout_sec}s")
    finally:
        sock.close()


def run_udp_discovery_check(host: str, beacon_port: int, expected_ws_port: int) -> dict[str, Any]:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(2.0)
    try:
        sock.sendto(b"PULSE_DISCOVER", (host, beacon_port))
        data, addr = sock.recvfrom(4096)
    finally:
        sock.close()

    beacon = json.loads(data.decode("utf-8"))
    assert beacon.get("magic") == "PULSE_STRIKE_BEACON", f"Bad beacon magic: {beacon}"
    assert beacon.get("v") == 3, f"Bad beacon version: {beacon}"
    assert beacon.get("ws_port") == expected_ws_port, f"Bad ws_port: {beacon}"
    assert beacon.get("ws_path") == "/ws/ctrl", f"Bad ws_path: {beacon}"
    assert beacon.get("max_players") == 4, f"Bad max_players: {beacon}"
    print(
        f"[PASS] Step 2 UDP Discovery from {addr[0]}:{addr[1]} -> "
        f"room={beacon.get('room_code')} ws_port={beacon.get('ws_port')} state={beacon.get('room_state')}"
    )
    return beacon


def assert_calib_points_z_order(points: Any) -> None:
    assert isinstance(points, list) and len(points) == 5, f"calib_points len != 5: {points}"
    for idx, (exp_step, exp_nx, exp_ny, exp_label) in enumerate(EXPECTED_CALIB_POINTS):
        pt = points[idx]
        assert int(pt.get("step", -1)) == exp_step, f"Step mismatch at {idx}: {pt}"
        assert math.isclose(float(pt.get("nx", -1.0)), exp_nx, abs_tol=1e-4), f"nx mismatch: {pt}"
        assert math.isclose(float(pt.get("ny", -1.0)), exp_ny, abs_tol=1e-4), f"ny mismatch: {pt}"
        assert pt.get("label") == exp_label, f"label mismatch: {pt}"


async def connect_and_hello(host: str, ws_port: int, idx: int) -> BotSession:
    client = AsyncWsClient(host, ws_port, "/ws/ctrl")
    await client.connect(timeout=5.0)
    dev_id = f"bot-device-{idx}"
    name = f"Bot{idx}"
    await client.send_event(
        "HELLO",
        None,
        {"name": name, "device_id": dev_id, "reconnect_token": None},
    )
    welcome = await client.wait_for(lambda m: m.get("type") == "WELCOME", timeout=4.0)
    state_sync = await client.wait_for(lambda m: m.get("type") == "STATE_SYNC", timeout=4.0)
    hud_sync = await client.wait_for(lambda m: m.get("type") == "HUD_SYNC", timeout=4.0)

    wp = welcome["payload"]
    pid = str(wp.get("player_id", ""))
    color = str(wp.get("color_hex", ""))
    token = str(wp.get("reconnect_token", ""))
    assert pid in {"P1", "P2", "P3", "P4"}, f"Unexpected player_id: {pid}"
    assert color.startswith("#") and len(color) == 7, f"Invalid color_hex: {color}"
    assert len(token) > 0, "Empty reconnect_token"
    assert_calib_points_z_order(wp.get("calib_points"))
    assert state_sync["payload"].get("state") == "LOBBY", f"Unexpected state on join: {state_sync}"
    assert hud_sync["payload"].get("weapon") in {"pistol", "shotgun", "smg", "rail"}

    return BotSession(
        idx=idx,
        device_id=dev_id,
        name=name,
        client=client,
        player_id=pid,
        color_hex=color,
        reconnect_token=token,
    )


async def run_stress_bot(bot: BotSession, duration_sec: float = 4.0) -> None:
    weapons = ["pistol", "shotgun", "smg", "rail"]
    start = time.monotonic()
    tick = 0
    shot_seq = 0
    firing = False
    ping_times: dict[int, float] = {}

    async def sender() -> None:
        nonlocal tick, shot_seq, firing
        interval = 1.0 / 60.0
        next_tick = start
        while True:
            now = time.monotonic()
            elapsed = now - start
            if elapsed >= duration_sec:
                if firing:
                    shot_seq += 1
                    await bot.client.send_event("FIRE_STOP", bot.player_id, {"shot_seq": shot_seq})
                    firing = False
                break

            phase = elapsed * 2.0 + bot.idx * 1.1
            nx = 0.5 + 0.38 * math.sin(phase)
            ny = 0.5 + 0.32 * math.cos(phase * 0.8)
            await bot.client.send_event(
                "AIM",
                bot.player_id,
                {"nx": round(nx, 4), "ny": round(ny, 4), "raw_q_valid": True},
            )

            if tick == 10:
                w = weapons[bot.idx % len(weapons)]
                await bot.client.send_event("WEAPON_SELECT", bot.player_id, {"weapon": w})
            elif tick in (30, 95, 160):
                shot_seq += 1
                await bot.client.send_event("FIRE_START", bot.player_id, {"shot_seq": shot_seq})
                firing = True
            elif tick in (42, 110, 175) and firing:
                shot_seq += 1
                await bot.client.send_event("FIRE_STOP", bot.player_id, {"shot_seq": shot_seq})
                firing = False
            elif tick == 130:
                await bot.client.send_event("RELOAD", bot.player_id, {"source": "button"})

            if tick % 30 == 0:
                cts = now_ms()
                ping_times[cts] = time.perf_counter()
                await bot.client.send_event("PING", bot.player_id, {"client_ts": cts})

            tick += 1
            next_tick += interval
            sleep_for = next_tick - time.monotonic()
            if sleep_for > 0:
                await asyncio.sleep(sleep_for)

    mark = bot.client.mark_index()
    await sender()
    await asyncio.sleep(0.25)

    assert not bot.client.closed, f"{bot.player_id} disconnected unexpectedly during 60Hz stress"
    assert bot.client.rx_error is None, f"{bot.player_id} rx error: {bot.client.rx_error}"

    saw_pong = False
    saw_hud = False
    for msg in bot.client.messages[mark:]:
        mtype = msg.get("type")
        if mtype == "PONG":
            saw_pong = True
            cts = int(msg["payload"].get("client_ts", 0))
            if cts in ping_times:
                rtt = (time.perf_counter() - ping_times[cts]) * 1000.0
                bot.rtts_ms.append(rtt)
        elif mtype == "HUD_SYNC":
            saw_hud = True

    assert saw_pong, f"{bot.player_id} did not receive PONG during 4s stress"
    assert saw_hud, f"{bot.player_id} did not receive HUD_SYNC during 4s stress"


async def run_harness_async(args: argparse.Namespace) -> int:
    if os.path.exists(args.save_path):
        os.remove(args.save_path)

    cmd = [
        args.godot_bin,
        "--headless",
        "--audio-driver",
        "Dummy",
        "--path",
        args.project_path,
        "--",
        f"--ws-port={args.ws_port}",
        f"--beacon-port={args.beacon_port}",
        f"--save-path={args.save_path}",
    ]
    print(f"[INFO] Spawning Godot TV Host: {' '.join(cmd)}")
    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    sessions: list[BotSession] = []
    try:
        wait_for_host_ready(proc, "127.0.0.1", args.ws_port, args.beacon_port, timeout_sec=10.0)
        print(f"[PASS] Step 1 Headless TV Host ready on WS :{args.ws_port} / UDP :{args.beacon_port}")

        # Step 2: UDP Discovery
        run_udp_discovery_check("127.0.0.1", args.beacon_port, args.ws_port)

        # Step 3: 4-Player Simultaneous Connect
        sessions = await asyncio.gather(
            *(connect_and_hello("127.0.0.1", args.ws_port, i) for i in range(1, 5))
        )
        pids = {s.player_id for s in sessions}
        colors = {s.color_hex for s in sessions}
        assert pids == {"P1", "P2", "P3", "P4"}, f"Expected P1..P4, got {pids}"
        assert len(colors) == 4, f"Duplicate colors assigned: {colors}"

        # Verify no auto-start (still in LOBBY after 250ms)
        await asyncio.sleep(0.25)
        for s in sessions:
            non_lobby = [
                m for m in s.client.messages
                if m.get("type") == "STATE_SYNC" and m["payload"].get("state") != "LOBBY"
            ]
            assert not non_lobby, f"{s.player_id} saw unexpected auto-start state: {non_lobby}"

        bots = {s.player_id: s for s in sessions}
        print("[PASS] Step 3 4-Player simultaneous connect (P1..P4 unique, Z-order 5-pt, NO auto-start)")

        # Step 4: Calibration Single-Lock Check
        p1 = bots["P1"]
        p2 = bots["P2"]
        marks = {pid: b.client.mark_index() for pid, b in bots.items()}

        await p1.client.send_event("CALIB_START", "P1", {})
        prompt0 = await p1.client.wait_for(
            lambda m: m.get("type") == "CALIB_PROMPT" and m["payload"].get("step") == 0,
            timeout=3.0,
            start_idx=marks["P1"],
        )
        assert math.isclose(float(prompt0["payload"]["target_nx"]), 0.50, abs_tol=1e-4)
        assert math.isclose(float(prompt0["payload"]["target_ny"]), 0.50, abs_tol=1e-4)

        for pid, b in bots.items():
            st = await b.client.wait_for(
                lambda m: m.get("type") == "STATE_SYNC"
                and m["payload"].get("state") == "CALIBRATING",
                timeout=3.0,
                start_idx=marks[pid],
            )
            assert st["payload"].get("active_calib_player") == "P1"

        p2_mark = p2.client.mark_index()
        await p2.client.send_event("CALIB_START", "P2", {})
        busy_res = await p2.client.wait_for(
            lambda m: m.get("type") == "CALIB_RESULT",
            timeout=3.0,
            start_idx=p2_mark,
        )
        assert busy_res["payload"].get("ok") is False, f"Expected CALIB_BUSY failure: {busy_res}"
        assert busy_res["payload"].get("reason") == "CALIB_BUSY_OTHER_PLAYER", busy_res

        for step in range(5):
            cap_mark = p1.client.mark_index()
            if step < 4:
                await p1.client.send_event("CALIB_CAPTURE", "P1", {"step": step})
                nxt = await p1.client.wait_for(
                    lambda m, expected=step + 1: m.get("type") == "CALIB_PROMPT"
                    and m["payload"].get("step") == expected,
                    timeout=3.0,
                    start_idx=cap_mark,
                )
                assert nxt["payload"]["step"] == step + 1
            else:
                all_marks = {pid: b.client.mark_index() for pid, b in bots.items()}
                await p1.client.send_event(
                    "CALIB_CAPTURE",
                    "P1",
                    {"step": 4, "fit_ok": True, "residual": 0.01},
                )
                res = await p1.client.wait_for(
                    lambda m: m.get("type") == "CALIB_RESULT",
                    timeout=3.0,
                    start_idx=all_marks["P1"],
                )
                assert res["payload"].get("ok") is True, f"Step 4 calib failed: {res}"
                for pid, b in bots.items():
                    back = await b.client.wait_for(
                        lambda m: m.get("type") == "STATE_SYNC"
                        and m["payload"].get("state") == "LOBBY",
                        timeout=3.0,
                        start_idx=all_marks[pid],
                    )
                    assert back["payload"].get("active_calib_player") is None

        print("[PASS] Step 4 Calibration single-lock anti-race + 5-point capture -> LOBBY")

        # Step 5: 60 Hz Stress & Action Interleaving (4s)
        await asyncio.gather(*(run_stress_bot(bots[pid], duration_sec=4.0) for pid in ["P1", "P2", "P3", "P4"]))
        print("[PASS] Step 5 4-player 60Hz AIM stress + actions + PONG/HUD_SYNC (4.0s)")

        # Step 6: Disconnect & Reclaim Test (P2 drops 0.6s, P1/P3/P4 stay active)
        p2_device = p2.device_id
        p2_token = p2.reconnect_token
        p2_name = p2.name
        old_sent = p2.client.msgs_sent
        old_recv = p2.client.msgs_recv
        await p2.client.close()

        # Keep P1, P3, P4 active during the 0.6s window
        for pid in ("P1", "P3", "P4"):
            await bots[pid].client.send_event("PING", pid, {"client_ts": now_ms()})
        await asyncio.sleep(0.6)

        new_p2 = AsyncWsClient("127.0.0.1", args.ws_port, "/ws/ctrl")
        await new_p2.connect(timeout=4.0)
        await new_p2.send_event(
            "HELLO",
            None,
            {
                "name": p2_name,
                "device_id": p2_device,
                "reconnect_token": p2_token,
            },
        )
        reclaim_welcome = await new_p2.wait_for(lambda m: m.get("type") == "WELCOME", timeout=3.0)
        assert reclaim_welcome["payload"].get("player_id") == "P2", reclaim_welcome
        assert reclaim_welcome["payload"].get("reconnect_token") == p2_token, reclaim_welcome
        await new_p2.wait_for(lambda m: m.get("type") == "STATE_SYNC", timeout=3.0)
        await new_p2.wait_for(lambda m: m.get("type") == "HUD_SYNC", timeout=3.0)

        p2.client = new_p2
        p2.client.msgs_sent += old_sent
        p2.client.msgs_recv += old_recv

        # Verify all 4 players respond to PING after reclaim
        for pid in ("P1", "P2", "P3", "P4"):
            b = bots[pid]
            m = b.client.mark_index()
            cts = now_ms()
            t0 = time.perf_counter()
            await b.client.send_event("PING", pid, {"client_ts": cts})
            await b.client.wait_for(
                lambda msg, expected=cts: msg.get("type") == "PONG"
                and int(msg["payload"].get("client_ts", 0)) == expected,
                timeout=3.0,
                start_idx=m,
            )
            b.rtts_ms.append((time.perf_counter() - t0) * 1000.0)

        print("[PASS] Step 6 Disconnect (0.6s) & P2 reclaim while P1/P3/P4 remain active")

        # Step 7: Metrics summary
        total_sent = sum(s.client.msgs_sent for s in sessions)
        total_recv = sum(s.client.msgs_recv for s in sessions)
        all_rtts = [r for s in sessions for r in s.rtts_ms]
        avg_rtt = statistics.mean(all_rtts) if all_rtts else 0.0
        max_rtt = max(all_rtts) if all_rtts else 0.0
        print(
            "=== PULSE STRIKE v3.0 Bot Harness Summary ===\n"
            f"  Players        : 4 (P1..P4)\n"
            f"  Total Sent     : {total_sent} msgs\n"
            f"  Total Received : {total_recv} msgs\n"
            f"  Avg RTT        : {avg_rtt:.2f} ms (max {max_rtt:.2f} ms, samples={len(all_rtts)})\n"
            "  Errors         : 0\n"
            "  Status         : PASS"
        )
        return 0
    finally:
        for s in sessions:
            try:
                await s.client.close()
            except Exception:
                pass
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=4.0)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=2.0)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="PULSE STRIKE v3.0 Automated Bot Harness")
    parser.add_argument("--godot-bin", default="/home/ubuntu/.local/bin/godot4")
    parser.add_argument("--project-path", default="/home/ubuntu/target-range-tv/tv-godot")
    parser.add_argument("--ws-port", type=int, default=18095)
    parser.add_argument("--beacon-port", type=int, default=18096)
    parser.add_argument("--save-path", default="/tmp/pulse_bot_save.json")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        return asyncio.run(run_harness_async(args))
    except Exception as exc:
        print(f"[FAIL] Bot harness failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
