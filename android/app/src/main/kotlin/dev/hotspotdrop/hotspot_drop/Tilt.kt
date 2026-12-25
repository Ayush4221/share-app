package dev.hotspotdrop.hotspot_drop

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs

/** Tells the screen how far the phone leans sideways: -1 on its left edge, 1 on its right edge. */
class Tilt(context: Context) : SensorEventListener, EventChannel.StreamHandler {
    private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var sink: EventChannel.EventSink? = null
    private var resumed = false
    private var smooth = 0.0
    private var sent = 0.0

    fun resume() {
        resumed = true
        update()
    }

    fun pause() {
        resumed = false
        update()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        update()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        update()
    }

    private fun update() {
        sensors.unregisterListener(this)
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        if (resumed && sink != null && sensor != null) {
            sensors.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        val lean = (-event.values[0] / SensorManager.GRAVITY_EARTH).toDouble().coerceIn(-1.0, 1.0)
        smooth += (lean - smooth) * 0.2
        // Small hand movements are ignored, so the screen can rest and save power.
        if (abs(smooth - sent) > 0.03) {
            sent = smooth
            sink?.success(smooth)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
