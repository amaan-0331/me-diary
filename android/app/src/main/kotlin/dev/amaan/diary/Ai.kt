package dev.amaan.diary

import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.tensorflow.lite.Interpreter
import java.io.File
import java.util.concurrent.Executors

/**
 * AI on this phone, the native side (lib/diary/ai/): the "me/ai" channel, in both MainActivity
 * and QuickNoteActivity.
 *
 * Runs the feelings model, a sentence embedder (e5-small, converted to LiteRT by tool/ai/), on
 * the phone's CPU. One model per process, so the app and the quick note share it; one thread of
 * its own, so writing never waits on it. Nothing here touches the network: the app downloads the
 * model (lib/diary/ai/ai.dart) and hands over its path.
 */
object Ai {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var interpreter: Interpreter? = null
    private var path: String? = null

    /** The model's two shapes: short texts run at 32 tokens, longer ones at 128 (the most it takes). */
    private const val SHORT = 32
    private const val LONG = 128

    /**
     * A loaded model holds about 70 MB (LiteRT's working copy of its weights), so it's let go
     * after a minute unused, and loaded again (a few hundred ms) when next needed.
     */
    private const val IDLE_MS = 60_000L
    private val release = Runnable { worker.execute { close() } }

    private fun used() {
        main.removeCallbacks(release)
        main.postDelayed(release, IDLE_MS)
    }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "me/ai").setMethodCallHandler { call, result ->
            when (call.method) {
                // Each text's token ids (from the app's tokenizer) to its embedding, in order.
                "embed" -> run(result) {
                    @Suppress("UNCHECKED_CAST")
                    embed(call.argument<String>("model")!!, call.argument<List<IntArray>>("ids")!!)
                }
                // Loads the model and runs it once, as you start typing, so the first suggestion
                // doesn't wait for it.
                "warm" -> run(result) {
                    embed(call.argument<String>("model")!!, listOf(intArrayOf(101, 102)))
                    null
                }
                // Whether LiteRT came with the app for this processor: asked before downloading.
                "supported" -> result.success(Build.SUPPORTED_ABIS.any { it == "arm64-v8a" || it == "armeabi-v7a" })
                "close" -> run(result) { close(); null }
                else -> result.notImplemented()
            }
        }
    }

    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: UnsatisfiedLinkError) {
                // No LiteRT for this phone's processor (an x86 phone, say).
                main.post { result.error("unsupported", e.message, null) }
            } catch (e: Throwable) {
                main.post { result.error("failed", e.toString(), null) }
            }
        }
    }

    private fun open(model: String): Interpreter {
        interpreter?.let { if (path == model) return it }
        close()
        val options = Interpreter.Options().setNumThreads(4)
        return Interpreter(File(model), options).also {
            interpreter = it
            path = model
        }
    }

    private fun embed(model: String, texts: List<IntArray>): List<FloatArray> {
        main.post { used() }
        val m = open(model)
        return texts.map { ids ->
            val n = if (ids.size <= SHORT) SHORT else LONG
            val input = arrayOf(LongArray(n))
            val mask = arrayOf(LongArray(n))
            for (i in 0 until minOf(ids.size, n)) {
                input[0][i] = ids[i].toLong()
                mask[0][i] = 1
            }
            val out = arrayOf(FloatArray(384))
            m.runSignature(mapOf("args_0" to input, "args_1" to mask), mapOf("output_0" to out), "s$n")
            out[0]
        }
    }

    private fun close() {
        interpreter?.close()
        interpreter = null
        path = null
    }
}
