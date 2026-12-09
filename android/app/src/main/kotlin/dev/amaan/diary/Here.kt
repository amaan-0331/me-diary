package dev.amaan.diary

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Where you are, roughly, for a new entry's weather and place (lib/diary/here.dart): the "me/here"
 * channel, in both MainActivity and QuickNoteActivity.
 *
 * Coarse location from the platform (no Play Services), only while Me is open, and the
 * neighbourhood's name from the phone's geocoder (the city's where it has none). The permission
 * is asked the first time a new entry wants it; after "Don't allow", Me doesn't ask again
 * (Android's settings can still turn it on). "Only this time" is asked again next time.
 */
class Here(private val activity: Activity) {
    // Lazy: the activity makes this before it has a context.
    private val prefs by lazy { activity.getSharedPreferences("here", Context.MODE_PRIVATE) }
    private val main = Handler(Looper.getMainLooper())
    private var asking: MethodChannel.Result? = null
    private var channel: MethodChannel? = null

    /** Android's dialog took the keyboard away; the app brings it back when the window is ours again. */
    private var prompted = false

    fun attach(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, "me/here")
        this.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // {lat, lon}, or null without the permission or a location.
                "where" -> where(call.argument<Boolean>("ask") == true, result)
                // The neighbourhood's name (or the city's), or null.
                "placeName" -> placeName(call.argument<Double>("lat")!!, call.argument<Double>("lon")!!, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun granted() = activity.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED

    private fun where(ask: Boolean, result: MethodChannel.Result) {
        if (granted()) {
            // Allowed since in Android's settings: if it's taken away again, Me may ask again.
            if (prefs.getBoolean(DECLINED, false)) prefs.edit().remove(DECLINED).apply()
            return locate(result)
        }
        if (!ask || prefs.getBoolean(DECLINED, false) || asking != null) return result.success(null)
        asking = result
        activity.requestPermissions(arrayOf(PERMISSION), REQUEST)
    }

    /** From the activity's onWindowFocusChanged. */
    fun onWindowFocus(hasFocus: Boolean) {
        if (!hasFocus || !prompted) return
        prompted = false
        channel?.invokeMethod("back", null)
    }

    /** From the activity's onRequestPermissionsResult; true if it was this one's. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST) return false
        val result = asking ?: return true
        asking = null
        // The window gets focus back right after this (not before: the quick note's card can
        // get its first focus while the dialog is still on its way).
        prompted = true
        val ok = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        // Empty when the request was interrupted: neither yes nor no.
        if (grantResults.isNotEmpty()) prefs.edit().putBoolean(DECLINED, !ok).apply()
        if (ok) locate(result) else result.success(null)
        return true
    }

    @SuppressLint("MissingPermission")
    private fun locate(result: MethodChannel.Result) {
        val lm = activity.getSystemService(LocationManager::class.java)
        val provider = if (lm.hasProvider(LocationManager.FUSED_PROVIDER)) LocationManager.FUSED_PROVIDER else LocationManager.NETWORK_PROVIDER
        val last = runCatching { lm.getLastKnownLocation(provider) }.getOrNull()
        if (last != null && last.age() < FRESH) return result.success(last.toMap())

        var done = false
        val signal = CancellationSignal()
        fun finish(fix: Location?) {
            if (done) return
            done = true
            // A fix from the last few hours will do if there's no new one (location off, no signal).
            val use = fix ?: last?.takeIf { it.age() < STALE }
            result.success(use?.toMap())
        }
        main.postDelayed({
            signal.cancel()
            finish(null)
        }, 10_000)
        try {
            lm.getCurrentLocation(provider, signal, activity.mainExecutor) { finish(it) }
        } catch (e: Exception) {
            finish(null)
        }
    }

    private fun placeName(lat: Double, lon: Double, result: MethodChannel.Result) {
        if (!Geocoder.isPresent()) return result.success(null)
        var done = false
        fun finish(name: String?) = main.post {
            if (!done) {
                done = true
                result.success(name)
            }
        }
        main.postDelayed({ finish(null) }, 8_000)
        try {
            Geocoder(activity, Locale.ENGLISH).getFromLocation(lat, lon, 1, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<android.location.Address>) {
                    val a = addresses.firstOrNull()
                    finish(a?.subLocality ?: a?.locality ?: a?.subAdminArea ?: a?.adminArea)
                }

                override fun onError(errorMessage: String?) {
                    finish(null)
                }
            })
        } catch (e: Exception) {
            finish(null)
        }
    }

    private fun Location.age() = (SystemClock.elapsedRealtimeNanos() - elapsedRealtimeNanos) / 1_000_000

    private fun Location.toMap() = mapOf("lat" to latitude, "lon" to longitude)

    private companion object {
        const val PERMISSION = Manifest.permission.ACCESS_COARSE_LOCATION
        const val REQUEST = 4107
        const val DECLINED = "declined"
        const val FRESH = 10 * 60 * 1000L
        const val STALE = 3 * 60 * 60 * 1000L
    }
}
