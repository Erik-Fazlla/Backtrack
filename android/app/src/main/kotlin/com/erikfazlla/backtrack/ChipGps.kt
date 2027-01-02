package com.erikfazlla.backtrack

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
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
 * Steps are counted too, to check afterwards how far was really walked, and how
 * well the satellites were heard, to see why a position was wrong.
 */
class ChipGps(private val context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, LocationListener, SensorEventListener {
    private val locations = context.getSystemService(LocationManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val channel = EventChannel(messenger, "backtrack/chip")
    private var sink: EventChannel.EventSink? = null

    private val power = context.getSystemService(PowerManager::class.java)

    /** For the log only. */
    private var signal: Map<String, Any> = emptyMap()
    private val satellites = object : GnssStatus.Callback() {
        override fun onSatelliteStatusChanged(status: GnssStatus) {
            val all = (0 until status.satelliteCount)
            val used = all.filter { status.usedInFix(it) }
            val loud = used.map { status.getCn0DbHz(it).toDouble() }.sortedDescending()
            signal = mapOf(
                "seen" to all.count { status.getCn0DbHz(it) > 0f },
                "used" to used.size,
                // Strength of all in use, and of the best four (dB-Hz).
                "cn0" to if (loud.isEmpty()) 0.0 else loud.average(),
                "cn4" to if (loud.isEmpty()) 0.0 else loud.take(4).average(),
                // Low satellites are the ones houses block and reflect.
                "high" to used.count { status.getElevationDegrees(it) >= 40f },
            )
        }
    }

    private val raw = SatelliteLog(context)

    /** Degrees turned to the right so far, whichever way the phone lies. */
    private var turned = 0.0
    private var gravity: FloatArray? = null
    private var lastTurnNs = 0L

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
        try {
            locations.registerGnssStatusCallback(satellites, Handler(Looper.getMainLooper()))
        } catch (e: RuntimeException) {
            Log.w("ChipGps", "no satellite status", e)
        }
        sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let {
            sensors.registerListener(this, it, 20_000)
        }
        sensors.getDefaultSensor(Sensor.TYPE_GRAVITY)?.let {
            sensors.registerListener(this, it, 20_000)
        }
        sensors.getDefaultSensor(Sensor.TYPE_GYROSCOPE)?.let {
            sensors.registerListener(this, it, 20_000)
        }
        raw.start()
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        sink = null
        raw.stop()
        locations.removeUpdates(this)
        locations.unregisterGnssStatusCallback(satellites)
        signal = emptyMap()
        sensors.unregisterListener(this)
        steps = 0
        turned = 0.0
        gravity = null
        lastTurnNs = 0L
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
                "turned" to turned,
                "screen" to power.isInteractive,
            ) + signal,
        )
    }

    // Older Android versions call these and have no default for them.
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}
    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}

    override fun onSensorChanged(event: SensorEvent) {
        when (event.sensor.type) {
            Sensor.TYPE_GRAVITY -> gravity = event.values.clone()
            Sensor.TYPE_GYROSCOPE -> turn(event)
            Sensor.TYPE_ACCELEROMETER -> step(event)
        }
    }

    /** The part of the phone's turning that is round the vertical. */
    private fun turn(event: SensorEvent) {
        val g = gravity ?: return
        val last = lastTurnNs
        lastTurnNs = event.timestamp
        val s = (event.timestamp - last) / 1e9
        if (last == 0L || s <= 0 || s > 0.5) return
        val (x, y, z) = event.values
        val size = sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2])
        if (size < 1f) return
        // Gravity reads upwards; turning counter-clockwise round it is left.
        turned -= Math.toDegrees(((x * g[0] + y * g[1] + z * g[2]) / size).toDouble()) * s
    }

    /** A step is a push of more than 1.2 m/s2, at most three a second. */
    private fun step(event: SensorEvent) {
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
