package com.danskiv.pulsestrike.network

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolV3Test {

    @Test
    fun testAll13ControllerToTvEnvelopeBuilders() {
        val frames = listOf(
            ProtocolV3.buildHello(1L, "Danas", "dev-123", "tok-1", "PS42", 1000L),
            ProtocolV3.buildAim(2L, "P1", 0.42, 0.73, true, 1001L),
            ProtocolV3.buildFireStart(3L, "P1", 11L, 1002L),
            ProtocolV3.buildFireStop(4L, "P1", 11L, 1003L),
            ProtocolV3.buildReload(5L, "P1", "tilt", 1004L),
            ProtocolV3.buildWeaponSelect(6L, "P1", "rail", 1005L),
            ProtocolV3.buildOverdriveTrigger(7L, "P1", 1006L),
            ProtocolV3.buildCalibStart(8L, "P1", 1007L),
            ProtocolV3.buildCalibCapture(9L, "P1", 4, fitOk = true, residual = 0.012, reason = "OK", ts = 1008L),
            ProtocolV3.buildCalibCancel(10L, "P1", "user_abort", 1009L),
            ProtocolV3.buildRecenter(11L, "P1", 1010L),
            ProtocolV3.buildSettingsUpdate(12L, "P1", 1.2, 0.1, 1.15, true, false, 1011L),
            ProtocolV3.buildPing(13L, "P1", 1012L)
        )

        val expectedTypes = listOf(
            "HELLO", "AIM", "FIRE_START", "FIRE_STOP", "RELOAD",
            "WEAPON_SELECT", "OVERDRIVE_TRIGGER", "CALIB_START", "CALIB_CAPTURE",
            "CALIB_CANCEL", "RECENTER", "SETTINGS_UPDATE", "PING"
        )

        assertEquals(13, frames.size)
        for ((idx, raw) in frames.withIndex()) {
            val env = ProtocolV3.parseEnvelope(raw)
            assertNotNull("Failed parsing frame $idx", env)
            assertEquals(3, env!!.v)
            assertEquals(expectedTypes[idx], env.type)
            assertEquals((idx + 1).toLong(), env.seq)
            if (idx == 0) {
                assertNull(env.playerId)
            } else {
                assertEquals("P1", env.playerId)
            }
            assertNotNull(env.payload)
        }

        val aimObj = JSONObject(frames[1]).getJSONObject("payload")
        assertEquals(0.42, aimObj.getDouble("nx"), 1e-6)
        assertEquals(0.73, aimObj.getDouble("ny"), 1e-6)
        assertTrue(aimObj.getBoolean("raw_q_valid"))
    }

    @Test
    fun testAll7TvToControllerParsersAndVersionGuard() {
        val welcomeJson = """
            {
              "v": 3, "type": "WELCOME", "ts": 100, "seq": 1, "player_id": "P2",
              "payload": {
                "player_id": "P2", "color_hex": "#E879F9", "reconnect_token": "abc",
                "room_code": "PS42", "room_state": "LOBBY",
                "calib_points": [
                  {"step":0,"nx":0.50,"ny":0.50,"label":"CENTER"},
                  {"step":1,"nx":0.05,"ny":0.05,"label":"TOP_LEFT"},
                  {"step":2,"nx":0.95,"ny":0.05,"label":"TOP_RIGHT"},
                  {"step":3,"nx":0.05,"ny":0.95,"label":"BOTTOM_LEFT"},
                  {"step":4,"nx":0.95,"ny":0.95,"label":"BOTTOM_RIGHT"}
                ]
              }
            }
        """.trimIndent()
        val welcome = ProtocolV3.parseTvMessage(welcomeJson) as ProtocolV3.TvMessage.Welcome
        assertEquals("P2", welcome.playerId)
        assertEquals("#E879F9", welcome.colorHex)
        assertEquals(5, welcome.calibPoints.size)
        assertEquals(0.95, welcome.calibPoints[4].nx, 1e-6)

        val stateJson = """
            {"v":3,"type":"STATE_SYNC","ts":101,"seq":2,"player_id":null,
             "payload":{"state":"PLAYING","mode":"operation","stage":1,"active_calib_player":null}}
        """.trimIndent()
        val state = ProtocolV3.parseTvMessage(stateJson) as ProtocolV3.TvMessage.StateSync
        assertEquals("PLAYING", state.state)
        assertNull(state.activeCalibPlayer)

        val hudJson = """
            {"v":3,"type":"HUD_SYNC","ts":102,"seq":3,"player_id":"P2",
             "payload":{"weapon":"smg","ammo":24,"max_ammo":24,"reloading":false,"overdrive_pct":100.0,"shield":120,"score":1500,"combo":8}}
        """.trimIndent()
        val hud = ProtocolV3.parseTvMessage(hudJson) as ProtocolV3.TvMessage.HudSync
        assertEquals("smg", hud.weapon)
        assertEquals(24, hud.ammo)
        assertEquals(100.0, hud.overdrivePct, 1e-6)
        assertEquals(1500, hud.score)

        val promptJson = """
            {"v":3,"type":"CALIB_PROMPT","ts":103,"seq":4,"player_id":"P2",
             "payload":{"step":2,"target_nx":0.95,"target_ny":0.05,"label":"TOP_RIGHT"}}
        """.trimIndent()
        val prompt = ProtocolV3.parseTvMessage(promptJson) as ProtocolV3.TvMessage.CalibPrompt
        assertEquals(2, prompt.step)
        assertEquals("TOP_RIGHT", prompt.label)

        val resultJson = """
            {"v":3,"type":"CALIB_RESULT","ts":104,"seq":5,"player_id":"P2",
             "payload":{"ok":false,"reason":"HIGH_RESIDUAL"}}
        """.trimIndent()
        val result = ProtocolV3.parseTvMessage(resultJson) as ProtocolV3.TvMessage.CalibResult
        assertFalse(result.ok)
        assertEquals("HIGH_RESIDUAL", result.reason)

        val hapticJson = """
            {"v":3,"type":"HAPTIC","ts":105,"seq":6,"player_id":"P2",
             "payload":{"pattern":"fire_rail"}}
        """.trimIndent()
        val haptic = ProtocolV3.parseTvMessage(hapticJson) as ProtocolV3.TvMessage.Haptic
        assertEquals("fire_rail", haptic.pattern)

        val pongJson = """
            {"v":3,"type":"PONG","ts":106,"seq":7,"player_id":"P2",
             "payload":{"client_ts":500,"server_ts":502}}
        """.trimIndent()
        val pong = ProtocolV3.parseTvMessage(pongJson) as ProtocolV3.TvMessage.Pong
        assertEquals(500L, pong.clientTs)
        assertEquals(502L, pong.serverTs)

        // Protocol version mismatch must be rejected
        val v2Json = """{"v":2,"type":"PONG","ts":106,"seq":7,"player_id":"P2","payload":{"client_ts":500,"server_ts":502}}"""
        assertNull(ProtocolV3.parseTvMessage(v2Json))
    }

    @Test
    fun testQrUriRegexValidAndInvalidAndBeaconParser() {
        val valid = ProtocolV3.parseQrUri("pulsestrike://192.168.1.50:8095?room=PS42")
        assertNotNull(valid)
        assertEquals("192.168.1.50", valid!!.ip)
        assertEquals(8095, valid.port)
        assertEquals("PS42", valid.roomCode)

        val invalids = listOf(
            null,
            "",
            "http://192.168.1.50:8095?room=PS42",
            "pulsestrike://999.168.1.50:8095?room=PS42",
            "pulsestrike://192.168.1.50:0?room=PS42",
            "pulsestrike://192.168.1.50:70000?room=PS42",
            "pulsestrike://192.168.1.50:8095?room=ps42",
            "pulsestrike://192.168.1.50:8095?room=PS420",
            "pulsestrike://192.168.1.50?room=PS42"
        )
        for (bad in invalids) {
            assertNull("Expected null for '$bad'", ProtocolV3.parseQrUri(bad))
        }

        val beacon = """
            {
              "magic": "PULSE_STRIKE_BEACON",
              "v": 3,
              "room_code": "PS42",
              "host_name": "LivingRoom-TV",
              "tv_ip": "192.168.1.50",
              "ws_port": 8095,
              "ws_path": "/ws/ctrl",
              "players_count": 1,
              "max_players": 4,
              "room_state": "LOBBY",
              "ts": 1734938900123
            }
        """.trimIndent()
        val host = ProtocolV3.parseBeacon(beacon, 5000L)
        assertNotNull(host)
        assertEquals("LivingRoom-TV", host!!.hostName)
        assertEquals("192.168.1.50:8095", host.key)
    }
}
