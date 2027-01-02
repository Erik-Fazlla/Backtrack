package com.erikfazlla.backtrack

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Spoken directions, with a voice that is stored on the phone: there is no
 * signal where they are needed. At the alarm volume, like the warnings, so
 * there is one volume to check and it is heard with the phone on silent.
 * Separate from [GuideAlerts]: a voice that fails cannot take the alarm along.
 */
class Voice(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "backtrack/voice")
    private val handler = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private val wakeLock = context.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "backtrack:voice")
        .apply { setReferenceCounted(false) }

    private val sound = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(sound)
            .build()
    } else {
        null
    }

    private var engine: TextToSpeech? = null
    private var state: String? = null
    private val waiting = mutableListOf<MethodChannel.Result>()
    private var count = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "prepare" -> prepare(result)
                "say" -> result.success(say(call.arguments as String))
                "stop" -> {
                    engine?.stop()
                    release()
                    result.success(null)
                }
                "close" -> {
                    close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        close()
        channel.setMethodCallHandler(null)
    }

    private fun prepare(result: MethodChannel.Result) {
        if (state == READY) return result.success(READY)
        waiting.add(result)
        if (waiting.size > 1) return
        engine?.shutdown()
        // The answer comes later, on any thread, and with some engines never.
        handler.postDelayed(tooSlow, 10_000)
        engine = TextToSpeech(context) { status ->
            handler.post { answer(if (status == TextToSpeech.SUCCESS) choose() else "no_engine") }
        }
    }

    private val tooSlow = Runnable { answer("no_engine") }

    private fun answer(s: String) {
        handler.removeCallbacks(tooSlow)
        state = s
        waiting.forEach { it.success(s) }
        waiting.clear()
    }

    private fun choose(): String {
        val tts = engine ?: return "no_engine"
        return try {
            val voice = tts.voices.orEmpty()
                .filter {
                    it.locale.language == Locale.ENGLISH.language &&
                        !it.isNetworkConnectionRequired &&
                        TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty()
                }
                .maxWithOrNull(
                    compareBy({ it.locale.country == "US" }, { it.quality }, { it.name }),
                ) ?: return "no_voice"
            tts.voice = voice
            tts.setAudioAttributes(sound)
            tts.setSpeechRate(0.95f)
            tts.setOnUtteranceProgressListener(progress)
            Log.i(TAG, "voice ${voice.name}")
            READY
        } catch (e: RuntimeException) {
            Log.w(TAG, "no usable voice", e)
            "no_voice"
        }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(id: String) {}
        override fun onDone(id: String) = ended(id)

        @Deprecated("Deprecated in Java")
        override fun onError(id: String) = ended(id)
        override fun onError(id: String, code: Int) {
            Log.w(TAG, "not spoken: $code")
            ended(id)
        }

        override fun onStop(id: String, interrupted: Boolean) = ended(id)
    }

    private fun ended(id: String) {
        handler.post { if (id == "$count") release() }
    }

    /** The newest sentence counts: it cuts off an older one. */
    private fun say(text: String): Boolean {
        val tts = engine
        if (tts == null || state != READY) return false
        wakeLock.acquire(20_000)
        focus?.let { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.requestAudioFocus(it) }
        val ok = tts.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), "${++count}") == TextToSpeech.SUCCESS
        if (!ok) {
            // The engine died (an update, for example): start it again.
            state = null
            release()
        }
        return ok
    }

    private fun release() {
        focus?.let { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.abandonAudioFocusRequest(it) }
        if (wakeLock.isHeld) wakeLock.release()
    }

    private fun close() {
        if (waiting.isNotEmpty()) answer("no_engine")
        engine?.stop()
        engine?.shutdown()
        engine = null
        state = null
        release()
    }

    private companion object {
        const val TAG = "Voice"
        const val READY = "ready"
    }
}
