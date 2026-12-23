package com.danskiv.pulsestrike.math

import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sign

/**
 * Pure-JVM quaternion 3D raycast, 5-point affine calibration, drift-damping,
 * angular deadzone hysteresis, sensitivity curve, and tilt-down reload engine.
 *
 * Strictly zero `android.*` imports.
 */
class AimMathEngine(
    sensitivity: Double = DEFAULT_SENSITIVITY,
    deadzoneDeg: Double = DEFAULT_DEADZONE_DEG,
    curveGamma: Double = DEFAULT_CURVE_GAMMA,
    tiltReloadEnabled: Boolean = true
) {
    data class AimSettings(
        val sensitivity: Double = DEFAULT_SENSITIVITY,
        val deadzoneDeg: Double = DEFAULT_DEADZONE_DEG,
        val curveGamma: Double = DEFAULT_CURVE_GAMMA,
        val tiltReloadEnabled: Boolean = true
    )

    data class AimOutput(
        val nx: Double,
        val ny: Double,
        val rawQValid: Boolean,
        val tiltReloadTriggered: Boolean,
        val elevationDeg: Double,
        val deadzoneLocked: Boolean
    )

    data class CalibFitResult(
        val ok: Boolean,
        val reason: String,
        val rmsResidual: Double = Double.NaN,
        val maxResidual: Double = Double.NaN
    )

    data class CalibrationData(
        val a0: Double,
        val a1: Double,
        val a2: Double,
        val b0: Double,
        val b1: Double,
        val b2: Double,
        val uLoc: Vec3,
        val vLoc: Vec3,
        val fLoc: Vec3,
        val qRef: Quaternion,
        val rmsResidual: Double
    )

    private var settings = AimSettings(
        sensitivity = sensitivity.coerceIn(0.2, 3.0),
        deadzoneDeg = deadzoneDeg.coerceIn(0.0, 1.0),
        curveGamma = curveGamma.coerceIn(0.5, 2.5),
        tiltReloadEnabled = tiltReloadEnabled
    )

    private var hasLastQ = false
    private var lastQ: Quaternion = Quaternion.IDENTITY
    private var lastTimestampMs: Long = 0L

    private var hasRef = false
    private var qRef: Quaternion = Quaternion.IDENTITY
    private var uLoc: Vec3 = Vec3.UNIT_X
    private var vLoc: Vec3 = Vec3.UNIT_Z
    private var fLoc: Vec3 = Vec3.UNIT_Y

    private var isCalibrated = false
    private var a0: Double = 0.5
    private var a1: Double = DEFAULT_UNCALIB_GAIN
    private var a2: Double = 0.0
    private var b0: Double = 0.5
    private var b1: Double = 0.0
    private var b2: Double = -DEFAULT_UNCALIB_GAIN
    private var lastResidualRms: Double = 0.0

    // Drift-damping state
    private var driftBandSinceMs: Long = -1L
    private var qAtDriftStart: Quaternion = Quaternion.IDENTITY
    private var qRefAtDriftStart: Quaternion = Quaternion.IDENTITY

    // Angular deadzone hysteresis state
    private var deadzoneLocked: Boolean = false
    private var deadzoneAnchorQ: Quaternion = Quaternion.IDENTITY
    private var settleCandidateQ: Quaternion = Quaternion.IDENTITY
    private var belowRelockSinceMs: Long = -1L

    // Tilt-down reload state
    private var tiltArmed: Boolean = true
    private var lastTiltReloadMs: Long = Long.MIN_VALUE / 4
    private var hasLastElev = false
    private var lastElevDeg: Double = 0.0

    private var lastOutputNx: Double = 0.5
    private var lastOutputNy: Double = 0.5

    // Pending 5-point calibration samples (Z-order steps 0..4)
    private val pendingCalibSamples = arrayOfNulls<Quaternion>(5)

    @Synchronized
    fun updateSettings(
        sensitivity: Double = settings.sensitivity,
        deadzoneDeg: Double = settings.deadzoneDeg,
        curveGamma: Double = settings.curveGamma,
        tiltReloadEnabled: Boolean = settings.tiltReloadEnabled
    ) {
        settings = AimSettings(
            sensitivity = sensitivity.coerceIn(0.2, 3.0),
            deadzoneDeg = deadzoneDeg.coerceIn(0.0, 1.0),
            curveGamma = curveGamma.coerceIn(0.5, 2.5),
            tiltReloadEnabled = tiltReloadEnabled
        )
        if (settings.deadzoneDeg <= 0.0) {
            deadzoneLocked = false
            belowRelockSinceMs = -1L
        }
    }

    @Synchronized
    fun getSettings(): AimSettings = settings

    @Synchronized
    fun isCalibrated(): Boolean = isCalibrated

    @Synchronized
    fun getLastQuaternion(): Quaternion? = if (hasLastQ) lastQ else null

    @Synchronized
    fun processSample(rawQ: Quaternion?, timestampMs: Long): AimOutput {
        val unitQ = rawQ?.normalizedOrNull()
        if (unitQ == null || timestampMs < 0L) {
            return AimOutput(
                nx = lastOutputNx,
                ny = lastOutputNy,
                rawQValid = false,
                tiltReloadTriggered = false,
                elevationDeg = lastElevDeg,
                deadzoneLocked = deadzoneLocked
            )
        }

        val qCurr = if (hasLastQ) unitQ.alignHemisphere(lastQ) else unitQ

        if (!hasRef) {
            qRef = qCurr
            hasRef = true
            initDefaultBasisFromRef(qRef)
            deadzoneAnchorQ = qCurr
            settleCandidateQ = qCurr
        }

        val dtMs = if (hasLastQ && timestampMs > lastTimestampMs) timestampMs - lastTimestampMs else 10L
        val dtSec = (dtMs.toDouble() / 1000.0).coerceAtLeast(1e-4)

        // 1. Angular velocity & auto drift-damping (0.005 < omega < 0.35 deg/s for >= 1200ms)
        if (hasLastQ) {
            val deltaDeg = qCurr.angularDistanceDeg(lastQ)
            val omegaDegPerSec = deltaDeg / dtSec
            if (omegaDegPerSec > DRIFT_OMEGA_MIN_DEG_S && omegaDegPerSec < DRIFT_OMEGA_MAX_DEG_S) {
                if (driftBandSinceMs < 0L) {
                    driftBandSinceMs = timestampMs
                    qAtDriftStart = qCurr
                    qRefAtDriftStart = qRef
                } else if (timestampMs - driftBandSinceMs >= DRIFT_ACTIVATION_MS) {
                    // Slew qRef by the accumulated drift delta so corner aim never creeps to center.
                    val driftDelta = qCurr * qAtDriftStart.conjugate()
                    val qRefTarget = (driftDelta * qRefAtDriftStart).normalized()
                    val alpha = 1.0 - exp(-dtSec / DRIFT_TAU_SEC)
                    qRef = qRef.slerp(qRefTarget, alpha)
                }
            } else {
                driftBandSinceMs = -1L
            }
        }

        // 2. Angular deadzone hysteresis
        val effectiveQ = applyDeadzone(qCurr, timestampMs)

        // 3. Relative rotation & gnomonic 3D ray projection
        val (u, v) = projectToGnomonic(qRef, effectiveQ, uLoc, vLoc, fLoc)
        val rawNx = a0 + a1 * u + a2 * v
        val rawNy = b0 + b1 * u + b2 * v

        val nx = applySensitivityCurve(rawNx).coerceIn(0.0, 1.0)
        val ny = applySensitivityCurve(rawNy).coerceIn(0.0, 1.0)

        // 4. Tilt-down reload gesture (theta_elev < -42 deg AND omega_elev < -140 deg/s, cooldown 1200ms, re-arm > -25 deg)
        val fWorld = qCurr.rotateVector(fLoc)
        val elevDeg = Math.toDegrees(asin(fWorld.z.coerceIn(-1.0, 1.0)))
        var tiltTriggered = false
        if (hasLastElev && settings.tiltReloadEnabled) {
            val omegaElevDegPerSec = (elevDeg - lastElevDeg) / dtSec
            if (elevDeg > TILT_REARM_DEG) {
                tiltArmed = true
            }
            val cooldownElapsed = timestampMs - lastTiltReloadMs >= TILT_COOLDOWN_MS
            if (tiltArmed && cooldownElapsed && elevDeg < TILT_TRIGGER_DEG && omegaElevDegPerSec < TILT_OMEGA_TRIGGER_DEG_S) {
                tiltTriggered = true
                tiltArmed = false
                lastTiltReloadMs = timestampMs
            }
        } else if (elevDeg > TILT_REARM_DEG) {
            tiltArmed = true
        }

        hasLastQ = true
        lastQ = qCurr
        lastTimestampMs = timestampMs
        hasLastElev = true
        lastElevDeg = elevDeg
        lastOutputNx = nx
        lastOutputNy = ny

        return AimOutput(
            nx = nx,
            ny = ny,
            rawQValid = true,
            tiltReloadTriggered = tiltTriggered,
            elevationDeg = elevDeg,
            deadzoneLocked = deadzoneLocked
        )
    }

    /**
     * Quick Re-Center: resets qRef to current orientation and offsets (a0, b0) to (0.50, 0.50)
     * without losing calibrated scale/axes.
     */
    @Synchronized
    fun recenter(currentQ: Quaternion? = null): Boolean {
        val targetQ = (currentQ?.normalizedOrNull() ?: if (hasLastQ) lastQ else null) ?: return false
        qRef = if (hasRef) targetQ.alignHemisphere(qRef) else targetQ
        hasRef = true

        // Re-align basis cleanly with world-up at the new qRef while keeping horizontal orientation.
        val gLoc = qRef.conjugate().rotateVector(Vec3.UNIT_Z).normalized()
        val prevH = uLoc - gLoc * uLoc.dot(gLoc)
        val nextU = if (prevH.norm() >= 1e-4) prevH.normalized() else defaultHorizontalAxis(gLoc)
        uLoc = nextU
        vLoc = gLoc
        fLoc = vLoc.cross(uLoc).normalized()

        a0 = 0.50
        b0 = 0.50

        driftBandSinceMs = -1L
        deadzoneLocked = false
        deadzoneAnchorQ = qRef
        settleCandidateQ = qRef
        belowRelockSinceMs = -1L
        lastOutputNx = 0.50
        lastOutputNy = 0.50
        return true
    }

    @Synchronized
    fun resetCalibrationCapture() {
        pendingCalibSamples.fill(null)
    }

    @Synchronized
    fun captureCalibrationPoint(step: Int, sampleQ: Quaternion? = null): Boolean {
        if (step !in 0..4) return false
        val raw = sampleQ ?: if (hasLastQ) lastQ else null
        val valid = raw?.normalizedOrNull() ?: return false
        pendingCalibSamples[step] = valid
        return true
    }

    /**
     * Solves 5-point Z-order 2D affine least squares in 64-bit Double precision with
     * singularity and residual guards. Commits atomically only when all guards pass.
     */
    @Synchronized
    fun solveAndCommitCalibration(): CalibFitResult {
        val samples = Array(5) { idx ->
            val s = pendingCalibSamples[idx]?.normalizedOrNull()
                ?: return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
            if (!s.isFinite()) return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
            s
        }
        return fitAndCommitInternal(samples)
    }

    @Synchronized
    fun calibrateFromSamples(samples: List<Quaternion>): CalibFitResult {
        if (samples.size != 5) return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
        val normalized = Array(5) { idx ->
            samples[idx].normalizedOrNull() ?: return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
        }
        return fitAndCommitInternal(normalized)
    }

    private fun fitAndCommitInternal(samples: Array<Quaternion>): CalibFitResult {
        val q0 = samples[0]
        val alignedSamples = Array(5) { i ->
            if (i == 0) q0 else samples[i].alignHemisphere(q0)
        }

        val gLoc = q0.conjugate().rotateVector(Vec3.UNIT_Z).normalized()
        if (!gLoc.isFinite()) return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")

        val relVecs = Array(4) { idx ->
            val qRel = (q0.conjugate() * alignedSamples[idx + 1]).alignPositiveW()
            qRel.vectorPart()
        }

        val hRaw = ((relVecs[0] + relVecs[1]) - (relVecs[2] + relVecs[3])) * 0.5
        val uOrtho = hRaw - gLoc * hRaw.dot(gLoc)
        if (!uOrtho.isFinite()) return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")

        val candU = if (uOrtho.norm() >= 1e-6) uOrtho.normalized() else defaultHorizontalAxis(gLoc)
        val candV = gLoc
        val candF = candV.cross(candU).normalized()
        if (!candU.isFinite() || !candV.isFinite() || !candF.isFinite()) {
            return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
        }

        val us = DoubleArray(5)
        val vs = DoubleArray(5)
        for (i in 0 until 5) {
            val (u, v) = projectToGnomonic(q0, alignedSamples[i], candU, candV, candF)
            if (!u.isFinite() || !v.isFinite()) {
                return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
            }
            us[i] = u
            vs[i] = v
        }

        // Normal matrix M = X^T X (3x3)
        val m = Array(3) { DoubleArray(3) }
        val yx = DoubleArray(3)
        val yy = DoubleArray(3)

        for (i in 0 until 5) {
            val u = us[i]
            val v = vs[i]
            val row = doubleArrayOf(1.0, u, v)
            for (r in 0 until 3) {
                for (c in 0 until 3) {
                    m[r][c] += row[r] * row[c]
                }
                yx[r] += row[r] * CALIB_TARGET_NX[i]
                yy[r] += row[r] * CALIB_TARGET_NY[i]
            }
        }

        val det = det3x3(m)
        if (!det.isFinite() || abs(det) < MIN_DET_THRESHOLD) {
            return CalibFitResult(ok = false, reason = "SINGULAR_MATRIX")
        }

        val solX = solve3x3Gaussian(m, yx) ?: return CalibFitResult(ok = false, reason = "SINGULAR_MATRIX")
        val solY = solve3x3Gaussian(m, yy) ?: return CalibFitResult(ok = false, reason = "SINGULAR_MATRIX")

        for (k in 0 until 3) {
            if (!solX[k].isFinite() || !solY[k].isFinite()) {
                return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
            }
        }

        val affineDet = solX[1] * solY[2] - solX[2] * solY[1]
        if (!affineDet.isFinite() || abs(affineDet) < MIN_DET_THRESHOLD) {
            return CalibFitResult(ok = false, reason = "SINGULAR_MATRIX")
        }

        var sumSq = 0.0
        var maxErr = 0.0
        for (i in 0 until 5) {
            val predX = solX[0] + solX[1] * us[i] + solX[2] * vs[i]
            val predY = solY[0] + solY[1] * us[i] + solY[2] * vs[i]
            val err = hypot(predX - CALIB_TARGET_NX[i], predY - CALIB_TARGET_NY[i])
            if (!err.isFinite()) return CalibFitResult(ok = false, reason = "NON_FINITE_INPUT")
            sumSq += err * err
            if (err > maxErr) maxErr = err
        }
        val rms = kotlin.math.sqrt(sumSq / 5.0)
        if (!rms.isFinite() || maxErr > MAX_RESIDUAL_ERR || rms > MAX_RESIDUAL_RMS) {
            return CalibFitResult(
                ok = false,
                reason = "HIGH_RESIDUAL",
                rmsResidual = rms,
                maxResidual = maxErr
            )
        }

        // Atomic commit: update calibration only after all guards succeed.
        qRef = q0
        hasRef = true
        uLoc = candU
        vLoc = candV
        fLoc = candF
        a0 = solX[0]
        a1 = solX[1]
        a2 = solX[2]
        b0 = solY[0]
        b1 = solY[1]
        b2 = solY[2]
        lastResidualRms = rms
        isCalibrated = true

        driftBandSinceMs = -1L
        deadzoneLocked = false
        deadzoneAnchorQ = q0
        settleCandidateQ = q0
        belowRelockSinceMs = -1L

        return CalibFitResult(
            ok = true,
            reason = "OK",
            rmsResidual = rms,
            maxResidual = maxErr
        )
    }

    @Synchronized
    fun exportCalibrationData(): CalibrationData? {
        if (!isCalibrated) return null
        return CalibrationData(
            a0 = a0,
            a1 = a1,
            a2 = a2,
            b0 = b0,
            b1 = b1,
            b2 = b2,
            uLoc = uLoc,
            vLoc = vLoc,
            fLoc = fLoc,
            qRef = qRef,
            rmsResidual = lastResidualRms
        )
    }

    @Synchronized
    fun exportCalibrationJson(): String? {
        val data = exportCalibrationData() ?: return null
        return buildString {
            append('{')
            append("\"v\":3,")
            append("\"a\":[").append(data.a0).append(',').append(data.a1).append(',').append(data.a2).append("],")
            append("\"b\":[").append(data.b0).append(',').append(data.b1).append(',').append(data.b2).append("],")
            append("\"u\":[").append(data.uLoc.x).append(',').append(data.uLoc.y).append(',').append(data.uLoc.z).append("],")
            append("\"v_loc\":[").append(data.vLoc.x).append(',').append(data.vLoc.y).append(',').append(data.vLoc.z).append("],")
            append("\"f\":[").append(data.fLoc.x).append(',').append(data.fLoc.y).append(',').append(data.fLoc.z).append("],")
            append("\"q_ref\":[").append(data.qRef.w).append(',').append(data.qRef.x).append(',').append(data.qRef.y).append(',').append(data.qRef.z).append("],")
            append("\"rms\":").append(data.rmsResidual)
            append('}')
        }
    }

    @Synchronized
    fun importCalibrationJson(json: String?): Boolean {
        if (json.isNullOrBlank()) return false
        return try {
            val map = parseFlatJsonArrays(json)
            val a = map["a"] ?: return false
            val b = map["b"] ?: return false
            val u = map["u"] ?: return false
            val v = map["v_loc"] ?: return false
            val f = map["f"] ?: return false
            val q = map["q_ref"] ?: return false
            val rmsArr = map["rms"] ?: return false

            if (a.size != 3 || b.size != 3 || u.size != 3 || v.size != 3 || f.size != 3 || q.size != 4 || rmsArr.size != 1) {
                return false
            }
            if ((a + b + u + v + f + q + rmsArr).any { !it.isFinite() }) return false

            val affineDet = a[1] * b[2] - a[2] * b[1]
            if (abs(affineDet) < MIN_DET_THRESHOLD) return false

            val uVec = Vec3(u[0], u[1], u[2])
            val vVec = Vec3(v[0], v[1], v[2])
            val fVec = Vec3(f[0], f[1], f[2])
            if (uVec.norm() < 1e-4 || vVec.norm() < 1e-4 || fVec.norm() < 1e-4) return false

            val qRefNorm = Quaternion.fromVector(q[0], q[1], q[2], q[3]) ?: return false

            // Atomic commit
            a0 = a[0]
            a1 = a[1]
            a2 = a[2]
            b0 = b[0]
            b1 = b[1]
            b2 = b[2]
            uLoc = uVec.normalized()
            vLoc = vVec.normalized()
            fLoc = fVec.normalized()
            qRef = qRefNorm
            hasRef = true
            lastResidualRms = rmsArr[0]
            isCalibrated = true
            true
        } catch (_: Exception) {
            false
        }
    }

    @Synchronized
    fun clearCalibration() {
        isCalibrated = false
        a0 = 0.5
        a1 = DEFAULT_UNCALIB_GAIN
        a2 = 0.0
        b0 = 0.5
        b1 = 0.0
        b2 = -DEFAULT_UNCALIB_GAIN
        lastResidualRms = 0.0
        if (hasRef) {
            initDefaultBasisFromRef(qRef)
        }
    }

    private fun initDefaultBasisFromRef(ref: Quaternion) {
        val gLoc = ref.conjugate().rotateVector(Vec3.UNIT_Z).normalized()
        uLoc = defaultHorizontalAxis(gLoc)
        vLoc = gLoc
        fLoc = vLoc.cross(uLoc).normalized()
    }

    private fun defaultHorizontalAxis(gLoc: Vec3): Vec3 {
        // Prefer phone +X (right edge in portrait) orthogonalized against local gravity.
        val candX = Vec3.UNIT_X - gLoc * Vec3.UNIT_X.dot(gLoc)
        if (candX.norm() >= 0.25) return candX.normalized()
        val candY = Vec3.UNIT_Y - gLoc * Vec3.UNIT_Y.dot(gLoc)
        if (candY.norm() >= 0.25) return candY.normalized()
        return Vec3.UNIT_Z.cross(gLoc).normalized(Vec3.UNIT_X)
    }

    private fun applyDeadzone(qCurr: Quaternion, timestampMs: Long): Quaternion {
        val dzDeg = settings.deadzoneDeg
        if (dzDeg <= 0.0) {
            deadzoneLocked = false
            return qCurr
        }
        val relockDeg = dzDeg * DEADZONE_RELOCK_RATIO

        if (deadzoneLocked) {
            val dist = qCurr.angularDistanceDeg(deadzoneAnchorQ)
            if (dist >= dzDeg) {
                deadzoneLocked = false
                settleCandidateQ = qCurr
                belowRelockSinceMs = timestampMs
                return qCurr
            }
            return deadzoneAnchorQ
        } else {
            val distFromSettle = qCurr.angularDistanceDeg(settleCandidateQ)
            if (distFromSettle < relockDeg) {
                if (belowRelockSinceMs < 0L) {
                    belowRelockSinceMs = timestampMs
                } else if (timestampMs - belowRelockSinceMs >= DEADZONE_RELOCK_MS) {
                    deadzoneLocked = true
                    deadzoneAnchorQ = qCurr
                    return deadzoneAnchorQ
                }
            } else {
                settleCandidateQ = qCurr
                belowRelockSinceMs = timestampMs
            }
            return qCurr
        }
    }

    private fun applySensitivityCurve(rawVal: Double): Double {
        val centered = (rawVal - 0.5) / 0.5
        val s = sign(centered)
        val mag = abs(centered).pow(settings.curveGamma) * settings.sensitivity
        return 0.5 + 0.5 * s * mag
    }

    private fun projectToGnomonic(
        ref: Quaternion,
        curr: Quaternion,
        uAxis: Vec3,
        vAxis: Vec3,
        fAxis: Vec3
    ): Pair<Double, Double> {
        val qRel = ref.conjugate() * curr
        val p = qRel.rotateVector(fAxis)
        val fDot = max(p.dot(fAxis), MIN_GNOMONIC_DENOM)
        val u = p.dot(uAxis) / fDot
        val v = p.dot(vAxis) / fDot
        return Pair(u, v)
    }

    private fun det3x3(m: Array<DoubleArray>): Double {
        return m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) -
            m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) +
            m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    }

    private fun solve3x3Gaussian(matrix: Array<DoubleArray>, rhs: DoubleArray): DoubleArray? {
        val a = Array(3) { r ->
            doubleArrayOf(matrix[r][0], matrix[r][1], matrix[r][2], rhs[r])
        }

        for (col in 0 until 3) {
            var pivotRow = col
            var maxVal = abs(a[col][col])
            for (row in col + 1 until 3) {
                val candidate = abs(a[row][col])
                if (candidate > maxVal) {
                    maxVal = candidate
                    pivotRow = row
                }
            }
            if (!maxVal.isFinite() || maxVal < 1e-12) return null

            if (pivotRow != col) {
                val tmp = a[col]
                a[col] = a[pivotRow]
                a[pivotRow] = tmp
            }

            val pivot = a[col][col]
            for (row in col + 1 until 3) {
                val factor = a[row][col] / pivot
                for (c in col until 4) {
                    a[row][c] -= factor * a[col][c]
                }
            }
        }

        val x = DoubleArray(3)
        for (row in 2 downTo 0) {
            var sum = a[row][3]
            for (c in row + 1 until 3) {
                sum -= a[row][c] * x[c]
            }
            val diag = a[row][row]
            if (!diag.isFinite() || abs(diag) < 1e-12) return null
            x[row] = sum / diag
        }
        return x
    }

    private fun parseFlatJsonArrays(json: String): Map<String, List<Double>> {
        val result = mutableMapOf<String, List<Double>>()
        val trimmed = json.trim()
        if (!trimmed.startsWith("{") || !trimmed.endsWith("}")) return emptyMap()
        val body = trimmed.substring(1, trimmed.length - 1)
        val regex = Regex("\"([a-zA-Z0-9_]+)\"\\s*:\\s*(\\[[^\\]]*\\]|[-+0-9eE.]+)")
        for (match in regex.findAll(body)) {
            val key = match.groupValues[1]
            val rawVal = match.groupValues[2].trim()
            val nums = if (rawVal.startsWith("[") && rawVal.endsWith("]")) {
                val inner = rawVal.substring(1, rawVal.length - 1).trim()
                if (inner.isEmpty()) emptyList()
                else inner.split(",").map { it.trim().toDouble() }
            } else {
                listOf(rawVal.toDouble())
            }
            result[key] = nums
        }
        return result
    }

    companion object {
        const val DEFAULT_SENSITIVITY = 1.0
        const val DEFAULT_DEADZONE_DEG = 0.10
        const val DEFAULT_CURVE_GAMMA = 1.15
        const val DEADZONE_RELOCK_RATIO = 0.60
        const val DEADZONE_RELOCK_MS = 80L

        const val DRIFT_OMEGA_MIN_DEG_S = 0.005
        const val DRIFT_OMEGA_MAX_DEG_S = 0.35
        const val DRIFT_ACTIVATION_MS = 1200L
        const val DRIFT_TAU_SEC = 4.0

        const val TILT_TRIGGER_DEG = -42.0
        const val TILT_OMEGA_TRIGGER_DEG_S = -140.0
        const val TILT_REARM_DEG = -25.0
        const val TILT_COOLDOWN_MS = 1200L

        const val MIN_GNOMONIC_DENOM = 0.15
        const val MIN_DET_THRESHOLD = 1e-6
        const val MAX_RESIDUAL_ERR = 0.12
        const val MAX_RESIDUAL_RMS = 0.08
        const val DEFAULT_UNCALIB_GAIN = 2.4750868534162964 // 1 / tan(22 deg)

        val CALIB_TARGET_NX = doubleArrayOf(0.50, 0.05, 0.95, 0.05, 0.95)
        val CALIB_TARGET_NY = doubleArrayOf(0.50, 0.05, 0.05, 0.95, 0.95)
    }
}
