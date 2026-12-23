package com.danskiv.pulsestrike.haptic

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * Distinct VibrationEffect patterns for all 11 Protocol v3 haptic cues with mute toggle.
 */
class HapticEngine(context: Context) {

    private val vibrator: Vibrator? = run {
        val app = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val vm = app.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            vm?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            app.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    @Volatile
    var enabled: Boolean = true

    fun trigger(pattern: String) {
        if (!enabled) return
        val vib = vibrator ?: return
        if (!vib.hasVibrator()) return

        val hasAmp = vib.hasAmplitudeControl()
        val effect = when (pattern) {
            "fire_pistol" -> single(30L, 200, hasAmp)
            "fire_shotgun" -> single(65L, 255, hasAmp)
            "fire_smg" -> single(18L, 160, hasAmp)
            "fire_rail" -> waveform(
                longArrayOf(0L, 35L, 15L, 70L),
                intArrayOf(0, 255, 0, 220),
                hasAmp
            )
            "hit" -> single(18L, 140, hasAmp)
            "crit" -> waveform(
                longArrayOf(0L, 22L, 20L, 40L),
                intArrayOf(0, 200, 0, 255),
                hasAmp
            )
            "hazard" -> waveform(
                longArrayOf(0L, 45L, 35L, 45L),
                intArrayOf(0, 220, 0, 220),
                hasAmp
            )
            "damage" -> waveform(
                longArrayOf(0L, 80L, 30L, 50L),
                intArrayOf(0, 255, 0, 180),
                hasAmp
            )
            "empty" -> single(12L, 90, hasAmp)
            "reload_done" -> waveform(
                longArrayOf(0L, 18L, 28L, 30L),
                intArrayOf(0, 160, 0, 230),
                hasAmp
            )
            "overdrive" -> waveform(
                longArrayOf(0L, 30L, 25L, 45L, 25L, 80L),
                intArrayOf(0, 160, 0, 210, 0, 255),
                hasAmp
            )
            else -> return
        }

        try {
            vib.vibrate(effect)
        } catch (_: Exception) {
        }
    }

    private fun single(durationMs: Long, amplitude: Int, hasAmp: Boolean): VibrationEffect {
        val amp = if (hasAmp) amplitude.coerceIn(1, 255) else VibrationEffect.DEFAULT_AMPLITUDE
        return VibrationEffect.createOneShot(durationMs, amp)
    }

    private fun waveform(timings: LongArray, amplitudes: IntArray, hasAmp: Boolean): VibrationEffect {
        return if (hasAmp) {
            VibrationEffect.createWaveform(timings, amplitudes, -1)
        } else {
            VibrationEffect.createWaveform(timings, -1)
        }
    }
}
