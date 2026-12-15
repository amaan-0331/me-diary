package dev.amaan.diary

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * How the phone is doing, for the app's reports and its Health page (lib/telemetry/): the
 * "me/health" channel, in both MainActivity and QuickNoteActivity.
 *
 * Only numbers about the phone and the app: memory, heat, battery, free space. Nothing here
 * reads the diary.
 */
object Health {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, "me/health").setMethodCallHandler { call, result ->
            when (call.method) {
                // Reading PSS walks the app's memory map: a few ms, so off the main thread.
                "vitals" -> worker.execute {
                    val v = try {
                        vitals(app, call.argument<Boolean>("pss") == true)
                    } catch (_: Throwable) {
                        null
                    }
                    main.post { result.success(v) }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun vitals(context: Context, pss: Boolean): Map<String, Any?> {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val runtime = Runtime.getRuntime()
        val disk = StatFs(context.filesDir.path)
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        return mapOf(
            // The phone
            "phoneTotal" to memory.totalMem,
            "phoneFree" to memory.availMem,
            // Below this, Android starts closing apps in the background.
            "lowAt" to memory.threshold,
            "low" to memory.lowMemory,
            // This app: Java objects, native allocations (LiteRT's working memory) and, when
            // asked, PSS (its fair share of everything it maps, model files included).
            "javaHeap" to runtime.totalMemory() - runtime.freeMemory(),
            "javaMax" to runtime.maxMemory(),
            "nativeHeap" to Debug.getNativeHeapAllocatedSize(),
            "pss" to if (pss) Debug.getPss() * 1024 else null,
            "memoryClass" to am.memoryClass,
            "largeMemoryClass" to am.largeMemoryClass,
            // 0 none … 6 shutdown. A warm phone slows its chips down, and AI with them.
            "thermal" to power.currentThermalStatus,
            // How near throttling it'll be in 10 s: 1.0 is where it starts.
            "headroom" to power.getThermalHeadroom(10).takeUnless { it.isNaN() }?.toDouble(),
            "powerSave" to power.isPowerSaveMode,
            "battery" to if (level >= 0 && scale > 0) level * 100 / scale else null,
            "charging" to plugged,
            "diskFree" to disk.availableBytes,
            "diskTotal" to disk.totalBytes,
            "cores" to runtime.availableProcessors(),
        )
    }
}
