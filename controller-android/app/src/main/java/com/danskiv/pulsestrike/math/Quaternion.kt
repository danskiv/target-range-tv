package com.danskiv.pulsestrike.math

import kotlin.math.acos
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Immutable 3D vector in double precision for pure-JVM quaternion math.
 */
data class Vec3(val x: Double, val y: Double, val z: Double) {
    operator fun plus(other: Vec3): Vec3 = Vec3(x + other.x, y + other.y, z + other.z)

    operator fun minus(other: Vec3): Vec3 = Vec3(x - other.x, y - other.y, z - other.z)

    operator fun unaryMinus(): Vec3 = Vec3(-x, -y, -z)

    operator fun times(scalar: Double): Vec3 = Vec3(x * scalar, y * scalar, z * scalar)

    operator fun div(scalar: Double): Vec3 = Vec3(x / scalar, y / scalar, z / scalar)

    fun dot(other: Vec3): Double = x * other.x + y * other.y + z * other.z

    fun cross(other: Vec3): Vec3 = Vec3(
        y * other.z - z * other.y,
        z * other.x - x * other.z,
        x * other.y - y * other.x
    )

    fun normSq(): Double = x * x + y * y + z * z

    fun norm(): Double = sqrt(normSq())

    fun isFinite(): Boolean = x.isFinite() && y.isFinite() && z.isFinite()

    fun normalized(fallback: Vec3 = Vec3(0.0, 0.0, 1.0)): Vec3 {
        if (!isFinite()) return fallback
        val n = norm()
        if (n < EPSILON) return fallback
        return Vec3(x / n, y / n, z / n)
    }

    companion object {
        const val EPSILON = 1e-9
        val ZERO = Vec3(0.0, 0.0, 0.0)
        val UNIT_X = Vec3(1.0, 0.0, 0.0)
        val UNIT_Y = Vec3(0.0, 1.0, 0.0)
        val UNIT_Z = Vec3(0.0, 0.0, 1.0)
    }
}

/**
 * Immutable unit quaternion (w, x, y, z) in double precision.
 * Zero Android dependencies so it runs directly on the JVM.
 */
data class Quaternion(val w: Double, val x: Double, val y: Double, val z: Double) {

    fun isFinite(): Boolean = w.isFinite() && x.isFinite() && y.isFinite() && z.isFinite()

    fun normSq(): Double = w * w + x * x + y * y + z * z

    fun norm(): Double = sqrt(normSq())

    fun normalizedOrNull(): Quaternion? {
        if (!isFinite()) return null
        val n = norm()
        if (!n.isFinite() || n < MIN_VALID_NORM) return null
        return Quaternion(w / n, x / n, y / n, z / n)
    }

    fun normalized(): Quaternion = normalizedOrNull() ?: IDENTITY

    operator fun unaryMinus(): Quaternion = Quaternion(-w, -x, -y, -z)

    fun conjugate(): Quaternion = Quaternion(w, -x, -y, -z)

    fun inverse(): Quaternion {
        val nSq = normSq()
        if (!nSq.isFinite() || nSq < MIN_VALID_NORM * MIN_VALID_NORM) return IDENTITY
        return Quaternion(w / nSq, -x / nSq, -y / nSq, -z / nSq)
    }

    fun dot(other: Quaternion): Double = w * other.w + x * other.x + y * other.y + z * other.z

    /**
     * Ensures shortest-arc hemisphere continuity (q and -q represent the same SO(3) rotation).
     */
    fun alignHemisphere(reference: Quaternion): Quaternion =
        if (this.dot(reference) < 0.0) -this else this

    /**
     * Ensures w >= 0 so the imaginary vector part reflects the shortest-angle axis sign.
     */
    fun alignPositiveW(): Quaternion = if (w < 0.0) -this else this

    fun vectorPart(): Vec3 = Vec3(x, y, z)

    operator fun times(other: Quaternion): Quaternion = Quaternion(
        w * other.w - x * other.x - y * other.y - z * other.z,
        w * other.x + x * other.w + y * other.z - z * other.y,
        w * other.y - x * other.z + y * other.w + z * other.x,
        w * other.z + x * other.y - y * other.x + z * other.w
    )

    /**
     * Rotates vector v by this unit quaternion: q * (0, v) * q^-1.
     */
    fun rotateVector(v: Vec3): Vec3 {
        val qv = Vec3(x, y, z)
        val t = qv.cross(v) * 2.0
        return v + (t * w) + qv.cross(t)
    }

    fun angularDistanceRad(other: Quaternion): Double {
        val d = kotlin.math.abs(this.dot(other)).coerceIn(0.0, 1.0)
        return 2.0 * acos(d)
    }

    fun angularDistanceDeg(other: Quaternion): Double = Math.toDegrees(angularDistanceRad(other))

    fun slerp(target: Quaternion, alpha: Double): Quaternion {
        val t = alpha.coerceIn(0.0, 1.0)
        var aligned = target.alignHemisphere(this)
        val cosHalf = this.dot(aligned).coerceIn(-1.0, 1.0)
        if (cosHalf > 0.999995) {
            return Quaternion(
                w + t * (aligned.w - w),
                x + t * (aligned.x - x),
                y + t * (aligned.y - y),
                z + t * (aligned.z - z)
            ).normalized()
        }
        val halfTheta = acos(cosHalf)
        val sinHalf = sin(halfTheta)
        if (sinHalf < 1e-9) return this
        val ratioA = sin((1.0 - t) * halfTheta) / sinHalf
        val ratioB = sin(t * halfTheta) / sinHalf
        return Quaternion(
            w * ratioA + aligned.w * ratioB,
            x * ratioA + aligned.x * ratioB,
            y * ratioA + aligned.y * ratioB,
            z * ratioA + aligned.z * ratioB
        ).normalized()
    }

    companion object {
        const val MIN_VALID_NORM = 1e-6
        val IDENTITY = Quaternion(1.0, 0.0, 0.0, 0.0)

        fun fromVector(w: Double, x: Double, y: Double, z: Double): Quaternion? =
            Quaternion(w, x, y, z).normalizedOrNull()

        fun fromRotationVector3(x: Double, y: Double, z: Double): Quaternion? {
            if (!x.isFinite() || !y.isFinite() || !z.isFinite()) return null
            val magSq = x * x + y * y + z * z
            val w = if (magSq < 1.0) sqrt(1.0 - magSq) else 0.0
            return Quaternion(w, x, y, z).normalizedOrNull()
        }

        fun fromAxisAngle(axis: Vec3, angleRad: Double): Quaternion {
            if (!axis.isFinite() || !angleRad.isFinite()) return IDENTITY
            val normAxis = axis.normalized()
            val half = angleRad * 0.5
            val s = sin(half)
            return Quaternion(cos(half), normAxis.x * s, normAxis.y * s, normAxis.z * s).normalized()
        }
    }
}
