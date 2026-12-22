package com.pureeq.pure_eq

import android.content.Context
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlin.math.sqrt

/**
 * The system-wide equalizer: Android's DynamicsProcessing effect on the
 * global output mix (audio session 0), so every app's sound goes through it.
 *
 * SK EQ's curve (bands + bass/treble, drawn in Flutter) arrives as gains at
 * 31 third-octave frequencies; each becomes one band of the effect's pre-EQ.
 * A negative input gain (the "preamp") keeps boosts from clipping and a
 * limiter catches what is left.
 *
 * Lives in the app process; [EqService] keeps that process running (with a
 * notification) while the app is closed.
 */
object EqEngine {
    private const val BANDS = 31
    private const val PREFS = "skeq_engine"

    private var effect: DynamicsProcessing? = null
    private var frequencies = DoubleArray(0)
    private var gains = DoubleArray(0)
    private var preampDb = 0.0
    var lastError: String? = null
        private set

    /** Called (on the main thread) whenever the state changes. */
    var onState: ((Map<String, Any?>) -> Unit)? = null

    val isRunning: Boolean
        @Synchronized get() = effect != null

    @Synchronized
    fun start(context: Context): Boolean {
        if (effect != null) return true
        if (frequencies.isEmpty()) restore(context)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            lastError = "unsupported"
            return false
        }
        return try {
            val config = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                2,          // channels
                true, BANDS, // pre-EQ
                false, 0,    // multi-band compressor
                false, 0,    // post-EQ
                true,        // limiter
            ).build()
            val fx = DynamicsProcessing(Int.MAX_VALUE, 0, config)
            fx.setLimiterAllChannelsTo(
                // in use, enabled, link group, attack ms, release ms, ratio,
                // threshold dB, post gain dB
                DynamicsProcessing.Limiter(true, true, 0, 1f, 60f, 10f, -1f, 0f),
            )
            effect = fx
            apply()
            fx.enabled = true
            lastError = null
            true
        } catch (e: Throwable) {
            effect = null
            lastError = e.message ?: e.javaClass.simpleName
            false
        }
    }

    @Synchronized
    fun stop() {
        try {
            effect?.enabled = false
            effect?.release()
        } catch (_: Throwable) {
        }
        effect = null
    }

    /** New curve from Flutter: [gains] (dB) at [frequencies] (Hz). */
    @Synchronized
    fun setCurve(context: Context, frequencies: DoubleArray, gains: DoubleArray, preampDb: Double) {
        this.frequencies = frequencies
        this.gains = gains
        this.preampDb = preampDb
        apply()
        save(context)
    }

    fun state(): Map<String, Any?> = mapOf(
        "status" to when {
            isRunning -> "live"
            lastError == "unsupported" -> "unsupported"
            lastError != null -> "error"
            else -> "off"
        },
        "error" to lastError,
        "device" to "All apps",
    )

    fun notifyState() {
        val s = state()
        Handler(Looper.getMainLooper()).post { onState?.invoke(s) }
    }

    private fun apply() {
        val fx = effect ?: return
        val eq = DynamicsProcessing.Eq(true, true, BANDS)
        val n = minOf(frequencies.size, gains.size, BANDS)
        for (i in 0 until BANDS) {
            // Each band covers up to its cutoff: halfway (in octaves) to the
            // next frequency.
            val cutoff = when {
                i < n - 1 -> sqrt(frequencies[i] * frequencies[i + 1])
                else -> 22000.0
            }
            val gain = if (i < n) gains[i] else 0.0
            eq.setBand(i, DynamicsProcessing.EqBand(true, cutoff.toFloat(), gain.toFloat()))
        }
        fx.setPreEqAllChannelsTo(eq)
        fx.setInputGainAllChannelsTo(preampDb.toFloat())
    }

    private fun save(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("frequencies", frequencies.joinToString(","))
            .putString("gains", gains.joinToString(","))
            .putFloat("preamp", preampDb.toFloat())
            .apply()
    }

    /** The last curve, when Android restarts the service on its own. */
    private fun restore(context: Context) {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        fun read(key: String) = p.getString(key, "")!!
            .split(",").mapNotNull { it.toDoubleOrNull() }.toDoubleArray()
        frequencies = read("frequencies")
        gains = read("gains")
        preampDb = p.getFloat("preamp", 0f).toDouble()
    }
}
