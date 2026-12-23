package com.danskiv.pulsestrike.sensor

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import com.danskiv.pulsestrike.math.AimMathEngine
import com.danskiv.pulsestrike.math.Quaternion

/**
 * Registers TYPE_GAME_ROTATION_VECTOR (primary) with fallback to TYPE_ROTATION_VECTOR
 * at 10,000 us (100 Hz), feeds AimMathEngine, and emits AimOutput + TiltReload events.
 */
class SensorTracker(
    context: Context,
    private val mathEngine: AimMathEngine,
    private val listener: Listener
) : SensorEventListener {

    interface Listener {
        fun onAimSample(output: AimMathEngine.AimOutput)
        fun onTiltReloadTriggered()
    }

    private val sensorManager = context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val activeSensor: Sensor? =
        sensorManager.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sensorManager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)

    private val quatBuf = FloatArray(4)
    private var started = false

    fun hasSensor(): Boolean = activeSensor != null

    fun isUsingGameRotationVector(): Boolean =
        activeSensor?.type == Sensor.TYPE_GAME_ROTATION_VECTOR

    fun start(): Boolean {
        val sensor = activeSensor ?: return false
        if (started) return true
        started = sensorManager.registerListener(this, sensor, SAMPLING_PERIOD_US)
        return started
    }

    fun stop() {
        if (!started) return
        sensorManager.unregisterListener(this)
        started = false
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (event.values.size < 3) return
        SensorManager.getQuaternionFromVector(quatBuf, event.values)
        val rawQ = Quaternion(
            w = quatBuf[0].toDouble(),
            x = quatBuf[1].toDouble(),
            y = quatBuf[2].toDouble(),
            z = quatBuf[3].toDouble()
        )
        val timestampMs = event.timestamp / 1_000_000L
        val output = mathEngine.processSample(rawQ, timestampMs)
        listener.onAimSample(output)
        if (output.tiltReloadTriggered) {
            listener.onTiltReloadTriggered()
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // No-op: AimMathEngine continuously handles quaternion normalization & validity.
    }

    companion object {
        const val SAMPLING_PERIOD_US = 10_000 // 100 Hz
    }
}
