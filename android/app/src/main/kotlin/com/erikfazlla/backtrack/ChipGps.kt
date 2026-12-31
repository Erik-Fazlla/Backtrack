package com.erikfazlla.backtrack

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlin.math.sqrt

/**
 * Positions straight from the GPS chip, next to Android's blended ones.
 *
 * On the walk of 2026-12-31 the blended position was still moving 16 m after
 * the phone had stopped. It runs only while the location service of the
 * recording or guiding does, which keeps it alive with the screen off.
 *
 * Steps are counted too, to check afterwards how far was really walked.
 */
class ChipGps(private val context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, LocationListener, SensorEventListener {
    private val locations = context.getSystemService(LocationManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val channel = EventChannel(messenger, "backtrack/chip")
    private var sink: EventChannel.EventSink? = null

    private var steps = 0
    private var level = Float.NaN
    private var above = false
    private var lastStepNs = 0L

    init {
        channel.setStreamHandler(this)
    }

    fun dispose() {
        stop()
        channel.setStreamHandler(null)
    }

    @SuppressLint("MissingPermission")
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        try {
            locations.requestLocationUpdates(
                LocationManager.GPS_PROVIDER, 1000L, 0f, this, Looper.getMainLooper(),
            )
        } catch (e: RuntimeException) {
            // No GPS chip or no permission: the blended position goes on.
            Log.w("ChipGps", "not available", e)
        }
        sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let {
            sensors.registerListener(this, it, 20_000)
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        sink = null
        locations.removeUpdates(this)
        sensors.unregisterListener(this)
        steps = 0
        level = Float.NaN
        above = false
    }

    override fun onLocationChanged(l: Location) {
        sink?.success(
            mapOf(
                "lat" to l.latitude,
                "lon" to l.longitude,
                "acc" to if (l.hasAccuracy()) l.accuracy.toDouble() else 100.0,
                "spd" to if (l.hasSpeed()) l.speed.toDouble() else null,
                "hdg" to if (l.hasBearing()) l.bearing.toDouble() else null,
                "t" to l.time,
                "steps" to steps,
            ),
        )
    }

    // Older Android versions call these and have no default for them.
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}
    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}

    /** A step is a push of more than 1.2 m/s2, at most three a second. */
    override fun onSensorChanged(event: SensorEvent) {
        val (x, y, z) = event.values
        val now = sqrt(x * x + y * y + z * z)
        level = if (level.isNaN()) now else level + 0.02f * (now - level)
        val push = now - level
        if (push > 1.2f && !above) {
            above = true
            if (event.timestamp - lastStepNs > 330_000_000L) {
                steps++
                lastStepNs = event.timestamp
            }
        } else if (push < 0.3f) {
            above = false
        }
    }
}
