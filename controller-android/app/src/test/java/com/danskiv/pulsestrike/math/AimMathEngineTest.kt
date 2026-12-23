package com.danskiv.pulsestrike.math

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class AimMathEngineTest {

    private fun aimPose(baseRef: Quaternion, yawDeg: Double, pitchDeg: Double, rollDeg: Double = 0.0): Quaternion {
        val qYaw = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(yawDeg))
        val eastInWorld = baseRef.rotateVector(Vec3.UNIT_X)
        val fwdInWorld = baseRef.rotateVector(Vec3.UNIT_Y)
        val qPitch = Quaternion.fromAxisAngle(eastInWorld, Math.toRadians(pitchDeg))
        val qRoll = Quaternion.fromAxisAngle(fwdInWorld, Math.toRadians(rollDeg))
        return (qYaw * qPitch * baseRef * Quaternion.fromAxisAngle(Vec3.UNIT_Y, Math.toRadians(rollDeg))).normalized()
            .let {
                // Keep exact local-roll around device pointer axis + world yaw/pitch
                val qLocalRoll = Quaternion.fromAxisAngle(
                    (baseRef.conjugate().rotateVector(fwdInWorld)).normalized(),
                    Math.toRadians(rollDeg)
                )
                (qYaw * qPitch * baseRef * qLocalRoll).normalized()
            }
    }

    private fun buildZOrderSamples(
        baseRef: Quaternion,
        halfYawDeg: Double = 22.0,
        halfPitchDeg: Double = 14.0
    ): List<Quaternion> {
        // Z-order: 0:CENTER, 1:TOP_LEFT, 2:TOP_RIGHT, 3:BOTTOM_LEFT, 4:BOTTOM_RIGHT
        return listOf(
            aimPose(baseRef, 0.0, 0.0),
            aimPose(baseRef, +halfYawDeg, +halfPitchDeg),
            aimPose(baseRef, -halfYawDeg, +halfPitchDeg),
            aimPose(baseRef, +halfYawDeg, -halfPitchDeg),
            aimPose(baseRef, -halfYawDeg, -halfPitchDeg)
        )
    }

    @Test
    fun test01_quaternionUnitNormAndHemisphereContinuity() {
        val q = Quaternion.fromVector(2.0, 0.0, 2.0, 0.0)
        assertNotNull(q)
        assertEquals(1.0, q!!.norm(), 1e-9)

        val negQ = -q
        val aligned = negQ.alignHemisphere(q)
        assertTrue(aligned.dot(q) > 0.999999)

        val v = Vec3(0.3, -0.7, 0.5)
        val r1 = q.rotateVector(v)
        val r2 = negQ.rotateVector(v)
        assertEquals(r1.x, r2.x, 1e-9)
        assertEquals(r1.y, r2.y, 1e-9)
        assertEquals(r1.z, r2.z, 1e-9)
    }

    @Test
    fun test02_invalidQuaternionRejectedAndDoesNotCorruptState() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val baseRef = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(30.0))
        val validOut = engine.processSample(baseRef, 100L)
        assertTrue(validOut.rawQValid)
        assertEquals(0.5, validOut.nx, 1e-6)
        assertEquals(0.5, validOut.ny, 1e-6)

        val invalidSamples = listOf(
            null,
            Quaternion(Double.NaN, 0.0, 0.0, 0.0),
            Quaternion(1.0, Double.POSITIVE_INFINITY, 0.0, 0.0),
            Quaternion(0.0, 0.0, 0.0, 0.0),
            Quaternion(1e-8, 0.0, 0.0, 0.0)
        )
        for ((idx, bad) in invalidSamples.withIndex()) {
            val out = engine.processSample(bad, 110L + idx * 10L)
            assertFalse(out.rawQValid)
            assertTrue(out.nx.isFinite() && out.ny.isFinite())
            assertEquals(validOut.nx, out.nx, 1e-9)
            assertEquals(validOut.ny, out.ny, 1e-9)
        }
    }

    @Test
    fun test03_noGimbalLockAtSteepPitch() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val baseRef = Quaternion.IDENTITY
        engine.processSample(baseRef, 0L)

        var prevNy = 1.0
        for (step in 0..17) {
            val pitchDeg = -85.0 + step * 10.0 // -85 to +85 deg
            val q = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(pitchDeg))
            val out = engine.processSample(q, (step + 1) * 20L)
            assertTrue(out.rawQValid)
            assertTrue(out.nx.isFinite() && out.ny.isFinite())
            assertTrue(out.ny in 0.0..1.0)
            // As pitch increases upward (-85 -> +85), screen ny decreases monotonically (1 -> 0)
            assertTrue("Expected monotonic ny at pitch=$pitchDeg: prev=$prevNy cur=${out.ny}", out.ny <= prevNy + 1e-9)
            prevNy = out.ny
        }
    }

    @Test
    fun test04_noYawWrapAroundAcrossPlusMinus180Deg() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        // TV is located directly opposite world +Y (yaw = 180 deg)
        val refAt180 = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(180.0))
        engine.processSample(refAt180, 0L)

        val outputs = mutableListOf<Double>()
        // Sweep continuously from +170 deg through +180 / -180 to -170 deg
        val yaws = listOf(170.0, 174.0, 178.0, 180.0, -178.0, -174.0, -170.0)
        for ((idx, yaw) in yaws.withIndex()) {
            val q = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(yaw))
            val out = engine.processSample(q, (idx + 1) * 20L)
            assertTrue(out.rawQValid)
            outputs.add(out.nx)
        }

        // Turning counter-clockwise (+170 -> +180 -> -170 around +Z) moves crosshair smoothly right->left without wrapping jump
        for (i in 1 until outputs.size) {
            val delta = outputs[i] - outputs[i - 1]
            assertTrue("Unexpected jump or reversal at step $i: delta=$delta", delta < 0.0 && delta > -0.25)
        }
    }

    @Test
    fun test05_gripFreeBasisAndWristRollInvariance() {
        // Grip has arbitrary yaw (40 deg) and wrist roll (35 deg) around horizontal pointer (+Y)
        val gripRef = (
            Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(40.0)) *
                Quaternion.fromAxisAngle(Vec3.UNIT_Y, Math.toRadians(35.0))
            ).normalized()
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)

        val samples = buildZOrderSamples(gripRef, halfYawDeg = 20.0, halfPitchDeg = 12.0)
        val fit = engine.calibrateFromSamples(samples)
        assertTrue(fit.ok)

        val targetPoseNoRoll = aimPose(gripRef, yawDeg = 10.0, pitchDeg = 6.0, rollDeg = 0.0)
        val baseOut = engine.processSample(targetPoseNoRoll, 100L)

        for (rollDeg in listOf(-60.0, -30.0, 30.0, 60.0)) {
            val rolled = aimPose(gripRef, yawDeg = 10.0, pitchDeg = 6.0, rollDeg = rollDeg)
            val rolledOut = engine.processSample(rolled, 200L)
            assertEquals("nx drifted under roll=$rollDeg", baseOut.nx, rolledOut.nx, 0.01)
            assertEquals("ny drifted under roll=$rollDeg", baseOut.ny, rolledOut.ny, 0.01)
        }
    }

    @Test
    fun test06_calibration5PointZOrderAccuracy() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val roomGripRef = (
            Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(-115.0)) *
                Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(22.0))
            ).normalized()

        val samples = buildZOrderSamples(roomGripRef, halfYawDeg = 24.0, halfPitchDeg = 15.0)
        samples.forEachIndexed { idx, q ->
            assertTrue(engine.captureCalibrationPoint(idx, q))
        }
        val fit = engine.solveAndCommitCalibration()
        assertTrue("Expected fit OK, got ${fit.reason}", fit.ok)
        assertEquals("OK", fit.reason)
        assertTrue(fit.rmsResidual < 0.01)
        assertTrue(engine.isCalibrated())

        for (i in 0 until 5) {
            val out = engine.processSample(samples[i], 1000L + i * 20L)
            assertEquals(AimMathEngine.CALIB_TARGET_NX[i], out.nx, 0.015)
            assertEquals(AimMathEngine.CALIB_TARGET_NY[i], out.ny, 0.015)
        }
    }

    @Test
    fun test07_calibrationSingularMatrixRejectedWithAtomicRollback() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val goodSamples = buildZOrderSamples(Quaternion.IDENTITY)
        assertTrue(engine.calibrateFromSamples(goodSamples).ok)

        val goodTopLeft = engine.processSample(goodSamples[1], 100L)
        assertEquals(0.05, goodTopLeft.nx, 0.015)
        assertEquals(0.05, goodTopLeft.ny, 0.015)

        // Identical 5 samples -> SINGULAR_MATRIX
        val identical = List(5) { Quaternion.IDENTITY }
        val res1 = engine.calibrateFromSamples(identical)
        assertFalse(res1.ok)
        assertEquals("SINGULAR_MATRIX", res1.reason)

        // Collinear 5 samples -> SINGULAR_MATRIX
        val collinear = listOf(-20.0, -10.0, 0.0, 10.0, 20.0).map { yaw ->
            aimPose(Quaternion.IDENTITY, yawDeg = yaw, pitchDeg = 0.0)
        }
        val res2 = engine.calibrateFromSamples(collinear)
        assertFalse(res2.ok)
        assertEquals("SINGULAR_MATRIX", res2.reason)

        // Atomic rollback: previous valid calibration must still work identically
        val afterFail = engine.processSample(goodSamples[1], 200L)
        assertEquals(0.05, afterFail.nx, 0.015)
        assertEquals(0.05, afterFail.ny, 0.015)
    }

    @Test
    fun test08_calibrationHighResidualRejectedWithAtomicRollback() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val goodSamples = buildZOrderSamples(Quaternion.IDENTITY)
        assertTrue(engine.calibrateFromSamples(goodSamples).ok)

        // Corrupt step 4 (BOTTOM_RIGHT) with large error (>0.12) while keeping full-rank geometry
        val badSamples = listOf(
            goodSamples[0],
            goodSamples[1],
            goodSamples[2],
            goodSamples[3],
            aimPose(Quaternion.IDENTITY, yawDeg = -6.0, pitchDeg = -4.0)
        )
        val res = engine.calibrateFromSamples(badSamples)
        assertFalse(res.ok)
        assertEquals("HIGH_RESIDUAL", res.reason)

        // Atomic rollback preserved prior calibration
        val checkCorner = engine.processSample(goodSamples[4], 300L)
        assertEquals(0.95, checkCorner.nx, 0.015)
        assertEquals(0.95, checkCorner.ny, 0.015)
    }

    @Test
    fun test09_calibrationJsonRoundTripAndCorruptionGuard() {
        val engine1 = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val samples = buildZOrderSamples(
            Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(65.0))
        )
        assertTrue(engine1.calibrateFromSamples(samples).ok)
        val json = engine1.exportCalibrationJson()
        assertNotNull(json)

        val engine2 = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        assertTrue(engine2.importCalibrationJson(json))
        assertTrue(engine2.isCalibrated())

        for (i in 0 until 5) {
            val o1 = engine1.processSample(samples[i], 100L + i * 20L)
            val o2 = engine2.processSample(samples[i], 100L + i * 20L)
            assertEquals(o1.nx, o2.nx, 1e-6)
            assertEquals(o1.ny, o2.ny, 1e-6)
        }

        // Corrupted / degenerate JSON must be rejected without losing existing calibration
        assertFalse(engine2.importCalibrationJson("{bad json"))
        assertFalse(engine2.importCalibrationJson("{\"a\":[0.5,0,0],\"b\":[0.5,0,0],\"u\":[1,0,0],\"v_loc\":[0,0,1],\"f\":[0,1,0],\"q_ref\":[1,0,0,0],\"rms\":0}"))
        val preserved = engine2.processSample(samples[1], 500L)
        assertEquals(0.05, preserved.nx, 0.015)
        assertEquals(0.05, preserved.ny, 0.015)
    }

    @Test
    fun test10_recenterAndAutoDriftDampingPreservesCornerAim() {
        val engine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        val samples = buildZOrderSamples(Quaternion.IDENTITY, halfYawDeg = 22.0, halfPitchDeg = 14.0)
        assertTrue(engine.calibrateFromSamples(samples).ok)

        // Part A: Quick Re-Center at shifted yaw (+15 deg) snaps to (0.50, 0.50) and preserves scale
        val shiftedRef = aimPose(Quaternion.IDENTITY, yawDeg = 15.0, pitchDeg = 0.0)
        engine.processSample(shiftedRef, 100L)
        assertTrue(engine.recenter())
        val centeredOut = engine.processSample(shiftedRef, 120L)
        assertEquals(0.50, centeredOut.nx, 1e-6)
        assertEquals(0.50, centeredOut.ny, 1e-6)

        val shiftedRight = aimPose(shiftedRef, yawDeg = -22.0, pitchDeg = 0.0)
        val rightOut = engine.processSample(shiftedRight, 140L)
        assertEquals(0.95, rightOut.nx, 0.02)

        // Part B: Auto Drift-Damping at TOP_LEFT corner (0.05, 0.05)
        val cornerEngine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0)
        assertTrue(cornerEngine.calibrateFromSamples(samples).ok)
        val cornerStart = samples[1] // (0.05, 0.05)
        var t = 1000L
        val initCorner = cornerEngine.processSample(cornerStart, t)
        assertEquals(0.05, initCorner.nx, 0.015)
        assertEquals(0.05, initCorner.ny, 0.015)

        // Simulate 4 seconds of slow constant gyro drift (0.20 deg/s around Z) while aiming at corner
        val dtMs = 20L
        val totalSteps = 200 // 4000 ms
        var latestOut = initCorner
        for (step in 1..totalSteps) {
            t += dtMs
            val driftDeg = 0.20 * (step * dtMs / 1000.0) // 0.20 deg/s -> 0.80 deg total drift
            val driftedQ = (Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(driftDeg)) * cornerStart).normalized()
            latestOut = cornerEngine.processSample(driftedQ, t)
        }
        // Corner aim must stay near TOP_LEFT (never creep toward 0.50, 0.50)
        assertTrue("Corner nx crept too far from 0.05: ${latestOut.nx}", abs(latestOut.nx - 0.05) < 0.05)
        assertTrue("Corner ny crept too far from 0.05: ${latestOut.ny}", abs(latestOut.ny - 0.05) < 0.05)
    }

    @Test
    fun test11_deadzoneHysteresisSensitivityClampAndTiltReload() {
        // 1. Angular deadzone hysteresis (<0.10 deg locked, <0.06 deg for >=80ms re-locks)
        val dzEngine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.10, curveGamma = 1.0, tiltReloadEnabled = false)
        dzEngine.processSample(Quaternion.IDENTITY, 0L)
        // Hold still for 100ms to enter LOCKED state
        dzEngine.processSample(Quaternion.IDENTITY, 50L)
        val lockedOut = dzEngine.processSample(Quaternion.IDENTITY, 100L)
        assertTrue(lockedOut.deadzoneLocked)

        // Micro-jitter 0.05 deg (< 0.10 deg) stays LOCKED
        val microQ = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(0.05))
        val stillLocked = dzEngine.processSample(microQ, 120L)
        assertTrue(stillLocked.deadzoneLocked)
        assertEquals(lockedOut.nx, stillLocked.nx, 1e-9)

        // Intentional motion 0.25 deg (>= 0.10 deg) unlocks to TRACKING
        val moveQ = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(-0.25))
        val unlocked = dzEngine.processSample(moveQ, 140L)
        assertFalse(unlocked.deadzoneLocked)
        assertTrue(unlocked.nx > 0.505)

        // Hold still < 0.06 deg for >= 80ms -> re-locks
        dzEngine.processSample(moveQ, 180L)
        val relocked = dzEngine.processSample(moveQ, 230L)
        assertTrue(relocked.deadzoneLocked)

        // 2. Sensitivity curve & [0, 1] clamp
        val curveEngine = AimMathEngine(sensitivity = 1.5, deadzoneDeg = 0.0, curveGamma = 1.15, tiltReloadEnabled = false)
        curveEngine.processSample(Quaternion.IDENTITY, 0L)
        val extremeRight = Quaternion.fromAxisAngle(Vec3.UNIT_Z, Math.toRadians(-60.0))
        val clampedOut = curveEngine.processSample(extremeRight, 20L)
        assertEquals(1.0, clampedOut.nx, 1e-9)
        assertTrue(clampedOut.ny in 0.0..1.0)

        // 3. Tilt-down reload gesture (elev < -42 deg AND omega_elev < -140 deg/s, cooldown 1200ms, re-arm > -25 deg)
        val tiltEngine = AimMathEngine(sensitivity = 1.0, deadzoneDeg = 0.0, curveGamma = 1.0, tiltReloadEnabled = true)
        tiltEngine.processSample(Quaternion.IDENTITY, 0L)

        // Slow tilt to -45 deg (omega = -45 deg/s > -140 deg/s) -> must NOT trigger
        val slowDown = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(-45.0))
        assertFalse(tiltEngine.processSample(slowDown, 1000L).tiltReloadTriggered)

        // Bring back to horizontal (-10 deg) to reset
        val level = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(-10.0))
        assertFalse(tiltEngine.processSample(level, 1500L).tiltReloadTriggered)

        // Fast flick to -48 deg in 100ms (omega = -380 deg/s < -140 deg/s) -> TRIGGERS
        val fastDown = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(-48.0))
        assertTrue(tiltEngine.processSample(fastDown, 1600L).tiltReloadTriggered)

        // Stay below -25 deg (-30 deg), wait past 1200ms cooldown, flick down again -> must NOT trigger (not re-armed!)
        val midLow = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(-30.0))
        assertFalse(tiltEngine.processSample(midLow, 2900L).tiltReloadTriggered)
        assertFalse(tiltEngine.processSample(fastDown, 2950L).tiltReloadTriggered)

        // Rise above -25 deg (-15 deg) to re-arm, then fast flick down -> TRIGGERS!
        val rearmed = Quaternion.fromAxisAngle(Vec3.UNIT_X, Math.toRadians(-15.0))
        assertFalse(tiltEngine.processSample(rearmed, 3100L).tiltReloadTriggered)
        assertTrue(tiltEngine.processSample(fastDown, 3200L).tiltReloadTriggered)
    }
}
