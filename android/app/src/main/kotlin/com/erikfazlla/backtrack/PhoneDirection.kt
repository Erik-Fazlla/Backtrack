package com.erikfazlla.backtrack

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationManager
import android.os.SystemClock
import android.util.Log
import com.google.android.gms.location.DeviceOrientationListener
import com.google.android.gms.location.DeviceOrientationRequest
import com.google.android.gms.location.LocationServices
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max

/**
 * Which way the phone points, in degrees from TRUE north, with an honest error.
 *
 * The sensor gives magnetic north; maps and GPS use true north, so the
 * difference at this place is added. The measured magnetic field is compared
 * with the one expected here: iron, cars and magnetic cases bend it, and the
 * sensor itself does not say so.
 */
class PhoneDirection(private val context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, SensorEventListener {
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val channel = EventChannel(messenger, "backtrack/direction")
    private var sink: EventChannel.EventSink? = null

    private val r = FloatArray(9)
    private val vector = FloatArray(4)
    private var status = SensorManager.SENSOR_STATUS_ACCURACY_MEDIUM
    private var strength = Float.NaN
    private var dip = Float.NaN
    private var fieldEast = Float.NaN
    private var fieldNorth = Float.NaN
    private var hasRotation = false

    private var field: GeomagneticField? = null
    private var nextPlaceAt = 0L
    private var nextSendAt = 0L

    /**
     * Google's estimate. On the walk of 2026-12-31 it was closer to the way
     * walked than ours, most of all near iron (14 against 24 degrees).
     */
    private var google: Pair<Float, Float>? = null
    private var googleAt = 0L

    /** Gyroscope only: magnets cannot bend it, but its zero is anywhere. */
    private val g = FloatArray(9)
    private var turn: Double? = null
    private val googleListener = DeviceOrientationListener {
        google = it.headingDegrees to it.headingErrorDegrees
        googleAt = SystemClock.elapsedRealtime()
    }

    init {
        channel.setStreamHandler(this)
    }

    fun dispose() {
        stop()
        channel.setStreamHandler(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        for (type in listOf(Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_MAGNETIC_FIELD, Sensor.TYPE_GAME_ROTATION_VECTOR)) {
            sensors.getDefaultSensor(type)?.let { sensors.registerListener(this, it, PERIOD_US) }
        }
        try {
            LocationServices.getFusedOrientationProviderClient(context).requestOrientationUpdates(
                DeviceOrientationRequest.Builder(DeviceOrientationRequest.OUTPUT_PERIOD_DEFAULT).build(),
                context.mainExecutor(), googleListener,
            )
        } catch (e: RuntimeException) {
            Log.w("PhoneDirection", "no Google orientation", e)
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        sink = null
        sensors.unregisterListener(this)
        try {
            LocationServices.getFusedOrientationProviderClient(context)
                .removeOrientationUpdates(googleListener)
        } catch (e: RuntimeException) {
            Log.w("PhoneDirection", "no Google orientation", e)
        }
        google = null
        turn = null
        hasRotation = false
        strength = Float.NaN
        dip = Float.NaN
        fieldEast = Float.NaN
        fieldNorth = Float.NaN
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {
        // Only the magnetometer's own word counts; others report theirs too.
        if (sensor.type == Sensor.TYPE_MAGNETIC_FIELD) status = accuracy
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (event.sensor.type == Sensor.TYPE_MAGNETIC_FIELD) return magnetic(event.values)
        // Some phones reject a vector longer than 4.
        event.values.copyInto(vector, 0, 0, minOf(4, event.values.size))
        if (event.sensor.type == Sensor.TYPE_GAME_ROTATION_VECTOR) {
            SensorManager.getRotationMatrixFromVector(g, vector)
            turn = forward(g)
            return
        }
        SensorManager.getRotationMatrixFromVector(r, vector)
        hasRotation = true
        send(if (event.values.size > 4) event.values[4] else -1f)
    }

    private fun magnetic(m: FloatArray) {
        if (!hasRotation) return
        val east = r[0] * m[0] + r[1] * m[1] + r[2] * m[2]
        val north = r[3] * m[0] + r[4] * m[1] + r[5] * m[2]
        val up = r[6] * m[0] + r[7] * m[1] + r[8] * m[2]
        val flat = hypot(east, north)
        strength = blend(strength, hypot(flat, up))
        fieldEast = blend(fieldEast, east)
        fieldNorth = blend(fieldNorth, north)
        dip = blend(dip, Math.toDegrees(atan2(-up, flat).toDouble()).toFloat())
    }

    private fun blend(old: Float, new: Float) = if (old.isNaN()) new else old + 0.05f * (new - old)

    private fun send(sensorErrorRad: Float) {
        val now = SystemClock.elapsedRealtime()
        if (now < nextSendAt) return
        nextSendAt = now + 40
        val here = place(now)

        val own = forward(r)?.let { (it + (here?.declination ?: 0f) + 360) % 360 }
        // Google's is for a phone held flat or tilted, not upright.
        val g = google?.takeIf { now - googleAt < 1000 && it.first.isFinite() }
        val heading = if (own != null && g != null && abs(r[7]) < 0.7f) g.first.toDouble() else own

        // Where the field itself points, seen from the sensor's own north:
        // apart while the sensor is still catching up after a disturbance.
        val apart = if (fieldEast.isNaN()) 0.0 else Math.toDegrees(atan2(fieldEast, fieldNorth).toDouble())
        val strengthOff = if (here == null || strength.isNaN()) 0f else abs(strength / (here.fieldStrength / 1000) - 1)
        val dipOff = if (here == null || dip.isNaN()) 0f else abs(dip - here.inclination)
        val bent = abs(apart) > MAX_APART || strengthOff > MAX_STRENGTH_OFF || dipOff > MAX_DIP_OFF
        var error = when (status) {
            SensorManager.SENSOR_STATUS_ACCURACY_HIGH -> 15.0
            SensorManager.SENSOR_STATUS_ACCURACY_MEDIUM -> 25.0
            SensorManager.SENSOR_STATUS_ACCURACY_LOW -> 45.0
            else -> 180.0
        }
        if (sensorErrorRad > 0) error = max(error, Math.toDegrees(sensorErrorRad.toDouble()))
        if (bent) error = max(error, 90.0)
        else if (strengthOff > SOME_STRENGTH_OFF || dipOff > SOME_DIP_OFF) error = max(error, 28.0)

        sink?.success(
            mapOf(
                "deg" to heading,
                "own" to own,
                "turn" to turn,
                "err" to error,
                "status" to status,
                "bent" to bent,
                "apart" to apart,
                "uTHere" to here?.fieldStrength?.div(1000)?.toDouble(),
                "dipHere" to here?.inclination?.toDouble(),
                "uT" to strength.orNull(),
                "dip" to dip.orNull(),
                "sensorErr" to sensorErrorRad.toDouble(),
                "decl" to here?.declination?.toDouble(),
                "google" to g?.first?.toDouble(),
                "googleErr" to g?.second?.toDouble(),
            ),
        )
    }

    /**
     * Forward is the top edge of a flat phone and the back of an upright one.
     * Their sum moves smoothly from one to the other. Null when neither.
     */
    private fun forward(m: FloatArray): Double? {
        val east = m[1] - m[2]
        val north = m[4] - m[5]
        return if (hypot(east, north) > 0.5f) Math.toDegrees(atan2(east, north).toDouble()) else null
    }

    private fun Float.orNull() = if (isNaN()) null else toDouble()

    /** Earth's field where you are; it changes over tens of kilometres. */
    private fun place(now: Long): GeomagneticField? {
        if (now >= nextPlaceAt) {
            lastPlace()?.let {
                field = GeomagneticField(
                    it.latitude.toFloat(), it.longitude.toFloat(), it.altitude.toFloat(),
                    System.currentTimeMillis(),
                )
            }
            nextPlaceAt = now + if (field == null) 5_000 else 600_000
        }
        return field
    }

    @SuppressLint("MissingPermission")
    private fun lastPlace(): Location? = try {
        val m = context.getSystemService(LocationManager::class.java)
        m.allProviders.mapNotNull { m.getLastKnownLocation(it) }.maxByOrNull { it.elapsedRealtimeNanos }
    } catch (e: SecurityException) {
        null
    }

    private fun Context.mainExecutor() =
        java.util.concurrent.Executor { android.os.Handler(mainLooper).post(it) }

    private companion object {
        const val PERIOD_US = 40_000

        /** From the walk of 2026-12-31: within SOME it was right, beyond MAX not. */
        const val SOME_STRENGTH_OFF = 0.25f
        const val SOME_DIP_OFF = 12f
        const val MAX_STRENGTH_OFF = 0.40f
        const val MAX_DIP_OFF = 18f
        const val MAX_APART = 25.0
    }
}
