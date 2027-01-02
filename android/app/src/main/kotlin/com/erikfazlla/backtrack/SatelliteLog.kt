package com.erikfazlla.backtrack

import android.annotation.SuppressLint
import android.content.Context
import android.location.GnssMeasurement
import android.location.GnssMeasurementsEvent
import android.location.LocationManager
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import java.io.BufferedWriter
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * What every satellite measured, to work out afterwards whether the position
 * can be found without the phone's own street guessing.
 *
 * Where the satellites were is public and can be added later.
 *
 * For the log only: nothing in the app uses it, and nothing may fail because
 * of it. About 10 MB an hour; it stops after [MAX_MS] and keeps [KEEP] files.
 */
class SatelliteLog(context: Context) {
    private val locations = context.getSystemService(LocationManager::class.java)
    private val dir = context.getExternalFilesDir(null)?.let { File(it, "sessions") }
    private var thread: HandlerThread? = null
    private var callback: GnssMeasurementsEvent.Callback? = null

    @SuppressLint("MissingPermission")
    fun start() {
        stop()
        val folder = dir ?: return
        try {
            folder.mkdirs()
            folder.listFiles { f -> f.name.startsWith("gnss_") }
                ?.sortedByDescending { it.name }?.drop(KEEP - 1)?.forEach { it.delete() }
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US)
                .apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date())
            val t = HandlerThread("satellites").also { it.start() }
            thread = t
            val c = Writer(File(folder, "gnss_$stamp.csv"), System.currentTimeMillis())
            callback = c
            locations.registerGnssMeasurementsCallback(c, Handler(t.looper))
        } catch (e: Exception) {
            Log.w("SatelliteLog", "not available", e)
            stop()
        }
    }

    fun stop() {
        callback?.let {
            try {
                locations.unregisterGnssMeasurementsCallback(it)
            } catch (e: RuntimeException) {
                Log.w("SatelliteLog", "stop", e)
            }
            val t = thread
            if (t != null) Handler(t.looper).post { (it as Writer).close() }
        }
        callback = null
        thread?.quitSafely()
        thread = null
    }

    private class Writer(private val file: File, private val since: Long) :
        GnssMeasurementsEvent.Callback() {
        private var out: BufferedWriter? = null
        private var done = false
        private var lines = 0

        override fun onGnssMeasurementsReceived(e: GnssMeasurementsEvent) {
            if (done) return
            try {
                val now = System.currentTimeMillis()
                if (now - since > MAX_MS) return close()
                val w = out ?: file.bufferedWriter().also { out = it }
                val c = e.clock
                w.write(
                    "C,$now,${c.timeNanos},${if (c.hasFullBiasNanos()) c.fullBiasNanos else ""}," +
                        "${if (c.hasBiasNanos()) c.biasNanos else ""}," +
                        "${if (c.hasDriftNanosPerSecond()) c.driftNanosPerSecond else ""}," +
                        "${c.hardwareClockDiscontinuityCount}\n",
                )
                for (m in e.measurements) w.write(line(m))
                // At most ten seconds are lost when Android ends the app.
                if (++lines % 10 == 0) w.flush()
            } catch (x: Exception) {
                Log.w("SatelliteLog", "stopped", x)
                close()
            }
        }

        private fun line(m: GnssMeasurement): String {
            val s = StringBuilder("M,${m.constellationType},${m.svid},${m.state},")
                .append("${m.receivedSvTimeNanos},${m.receivedSvTimeUncertaintyNanos},")
                .append("${m.timeOffsetNanos},${m.cn0DbHz},")
                .append("${m.pseudorangeRateMetersPerSecond},")
                .append("${m.pseudorangeRateUncertaintyMetersPerSecond},")
                .append("${m.accumulatedDeltaRangeState},${m.accumulatedDeltaRangeMeters},")
                .append("${m.multipathIndicator},")
                .append(if (m.hasCarrierFrequencyHz()) m.carrierFrequencyHz else "")
            return s.append('\n').toString()
        }

        fun close() {
            done = true
            try {
                out?.close()
            } catch (x: Exception) {
                Log.w("SatelliteLog", "close", x)
            }
            out = null
        }
    }

    private companion object {
        const val MAX_MS = 2 * 60 * 60 * 1000L
        const val KEEP = 5
    }
}
