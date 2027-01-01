package com.erikfazlla.backtrack

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/**
 * The 3D view's web page. Every address it asks for is answered by the app
 * from files on the phone, so the page never uses the network (and the app
 * needs no internet permission).
 */
class Terrain3dFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        Terrain3dView(context, messenger, viewId)
}

@SuppressLint("SetJavaScriptEnabled")
private class Terrain3dView(
    context: Context, messenger: BinaryMessenger, viewId: Int
) : PlatformView {
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "backtrack/terrain3d/$viewId")

    @Volatile
    private var closed = false

    private val web = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        addJavascriptInterface(Bridge(), "Backtrack")
        webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView, request: WebResourceRequest
            ): WebResourceResponse {
                val url = request.url
                return if (url.scheme == "https" && url.host == HOST) answer(url.path ?: "")
                else reply(404, "text/plain", ByteArray(0))
            }

            // The map credits hold links; the page itself never navigates.
            override fun shouldOverrideUrlLoading(
                view: WebView, request: WebResourceRequest
            ) = true
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Asked for once the app is listening, so no request is missed.
                "open" -> {
                    web.loadUrl("https://$HOST/map3d/index.html")
                    result.success(null)
                }
                "run" -> {
                    web.evaluateJavascript(call.arguments as String, null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun getView(): View = web

    override fun dispose() {
        closed = true
        channel.setMethodCallHandler(null)
        web.destroy()
    }

    private inner class Bridge {
        @JavascriptInterface
        fun postMessage(message: String) {
            main.post { if (!closed) channel.invokeMethod("message", message) }
        }
    }

    /** Runs on a WebView worker thread: ask Dart, wait for the bytes. */
    private fun answer(path: String): WebResourceResponse {
        val answer = CompletableFuture<Map<*, *>?>()
        main.post {
            if (closed) {
                answer.complete(null)
            } else {
                channel.invokeMethod("file", path, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        answer.complete(result as? Map<*, *>)
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        answer.complete(null)
                    }

                    override fun notImplemented() {
                        answer.complete(null)
                    }
                })
            }
        }
        val r = try {
            answer.get(15, TimeUnit.SECONDS)
        } catch (_: Exception) {
            null
        } ?: return reply(404, "text/plain", ByteArray(0))
        return reply(r["status"] as Int, r["type"] as String, r["bytes"] as ByteArray)
    }

    private fun reply(status: Int, type: String, bytes: ByteArray): WebResourceResponse {
        val text = type.startsWith("text/") || type == "application/json"
        return WebResourceResponse(
            type,
            if (text) "utf-8" else null,
            status,
            if (status == 200) "OK" else "Not Found",
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream(bytes),
        )
    }

    private companion object {
        const val HOST = "backtrack.invalid"
    }
}
