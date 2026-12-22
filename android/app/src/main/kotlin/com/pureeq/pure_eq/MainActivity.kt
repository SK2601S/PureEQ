package com.pureeq.pure_eq

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter ↔ Android:
 * - "skeq/android": start / stop the equalizer, send the curve, read state.
 * - "skeq/spectrum": whether any app is playing (one value, 1 or 0), like
 *   macOS without real-sound capture — the spectrum animates only then.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val ch = MethodChannel(messenger, "skeq/android")
        channel = ch
        EqEngine.onState = { state -> ch.invokeMethod("onState", state) }

        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    askForNotifications()
                    if (EqEngine.start(applicationContext)) {
                        startForegroundService(Intent(this, EqService::class.java))
                    }
                    result.success(EqEngine.state())
                }
                "stop" -> {
                    stopService(Intent(this, EqService::class.java))
                    EqEngine.stop()
                    result.success(EqEngine.state())
                }
                "setCurve" -> {
                    val f = (call.argument<List<Double>>("frequencies") ?: emptyList()).toDoubleArray()
                    val g = (call.argument<List<Double>>("gains") ?: emptyList()).toDoubleArray()
                    val pre = call.argument<Double>("preampDb") ?: 0.0
                    EqEngine.setCurve(applicationContext, f, g, pre)
                    result.success(null)
                }
                "state" -> result.success(EqEngine.state())
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, "skeq/spectrum").setStreamHandler(PlayingStream(this))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        EqEngine.onState = null
        channel?.setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Android 13+: the "SK EQ is on" notification needs permission. */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7)
        }
    }

    /** Polls AudioManager.isMusicActive four times a second while listened to. */
    private class PlayingStream(context: Context) : EventChannel.StreamHandler {
        private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        private val handler = Handler(Looper.getMainLooper())
        private var sink: EventChannel.EventSink? = null
        private val tick = object : Runnable {
            override fun run() {
                val s = sink ?: return
                s.success(floatArrayOf(if (audio.isMusicActive) 1f else 0f))
                handler.postDelayed(this, 250)
            }
        }

        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            sink = events
            handler.removeCallbacks(tick)
            handler.post(tick)
        }

        override fun onCancel(arguments: Any?) {
            sink = null
            handler.removeCallbacks(tick)
        }
    }
}
