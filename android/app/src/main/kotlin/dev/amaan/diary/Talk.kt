package dev.amaan.diary

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.SystemClock
import android.util.Log
import android.telephony.TelephonyManager
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Content
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.Conversation
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.ExperimentalApi
import com.google.ai.edge.litertlm.ExperimentalFlags
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.MessageCallback
import com.google.ai.edge.litertlm.SamplerConfig
import com.google.ai.edge.litertlm.SpeculativeDecodingConfig
import com.google.ai.edge.litertlm.SpeculativeDecodingMode
import com.google.ai.edge.litertlm.ThinkingConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors

/**
 * Talk it through, the native side (lib/diary/ai/talk_engine.dart): the "me/talk" channel, and
 * the words of a reply as they come on "me/talk/words".
 *
 * Runs the chat model you chose (downloaded by the app, a .litertlm file) with LiteRT-LM, on a
 * thread of its own. Nothing here touches the network. Everything the app's guardrails need
 * (the crisis check, the nudge to real people) happens in Dart, before and after the model.
 */
class Talk(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var engine: Engine? = null
    private var enginePath: String? = null

    /** Where the model runs: "gpu" (the graphics chip, quicker) or "cpu". */
    private var on = "cpu"

    /** How: "gpu+mtp" (with Gemma's drafter), "gpu" or "cpu"; and the processor's threads. */
    private var mode = "cpu"
    private var threads = 0
    // Lazy: Talk is made with the activity, before it can open anything.
    private val prefs by lazy { context.getSharedPreferences("talk", Context.MODE_PRIVATE) }
    private var conversation: Conversation? = null
    private var words: EventChannel.EventSink? = null

    /** The reply being written, so Stop and a new message know what to cut short. */
    @Volatile private var replying = 0

    /**
     * A loaded model holds 1 to 3 GB, so it's let go a minute after you leave the talk, and loaded
     * again (a few seconds) when you come back.
     */
    private val release = Runnable { worker.execute { closeAll() } }

    fun attach(messenger: BinaryMessenger) {
        EventChannel(messenger, "me/talk/words").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                words = sink
            }

            override fun onCancel(arguments: Any?) {
                words = null
            }
        })
        MethodChannel(messenger, "me/talk").setMethodCallHandler { call, result ->
            when (call.method) {
                // What this phone has, for the model list: memory, room, processor, where it is.
                "device" -> result.success(device())
                // Loads the model (if it isn't already): as the talk opens, so the first reply
                // doesn't wait for it. Says where it runs and how long it took.
                "load" -> {
                    main.removeCallbacks(release)
                    run(result) { load(call.argument<String>("path")!!, call.argument<Boolean>("mtp") == true) }
                }
                // A new talk, or one carried on: the system prompt and what was said so far.
                "start" -> run(result) {
                    @Suppress("UNCHECKED_CAST")
                    start(call.argument<String>("system")!!, call.argument<List<Map<String, String>>>("history") ?: emptyList())
                    null
                }
                // Your message; the reply comes word by word on "me/talk/words", tagged with id.
                "send" -> {
                    val id = call.argument<Int>("id")!!
                    replying = id
                    worker.execute { send(id, call.argument<String>("text")!!) }
                    result.success(null)
                }
                "stop" -> {
                    replying = 0
                    try {
                        conversation?.cancelProcess()
                    } catch (_: Throwable) {
                    }
                    result.success(null)
                }
                // You've left the talk: let the model go in a minute, unless you come back.
                "idle" -> {
                    main.removeCallbacks(release)
                    main.postDelayed(release, IDLE_MS)
                    result.success(null)
                }
                "close" -> run(result) { closeAll(); null }
                // A downloaded file's SHA-256, on a thread of its own: the phone's own
                // (hardware) hashing is many times quicker than Dart's.
                "sha256" -> {
                    val path = call.argument<String>("path")!!
                    Thread {
                        try {
                            val sum = sha256(path)
                            main.post { result.success(sum) }
                        } catch (e: Throwable) {
                            main.post { result.error("failed", e.toString(), null) }
                        }
                    }.start()
                }
                // A helpline: the phone's dialler with the number in, for you to call.
                "dial" -> result.success(open(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + call.argument<String>("number")!!))))
                "web" -> result.success(open(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url")!!))))
                else -> result.notImplemented()
            }
        }
    }

    private fun open(intent: Intent): Boolean = try {
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Throwable) {
        false
    }

    private fun device(): Map<String, Any?> {
        val memory = ActivityManager.MemoryInfo()
        (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
        val tel = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
        val country = listOfNotNull(tel?.simCountryIso, tel?.networkCountryIso).firstOrNull { it.length == 2 }
        return mapOf(
            "ram" to memory.totalMem,
            "free" to StatFs(context.filesDir.path).availableBytes,
            "arm64" to Build.SUPPORTED_ABIS.contains("arm64-v8a"),
            "country" to country?.uppercase(),
            "soc" to listOf(Build.SOC_MANUFACTURER, Build.SOC_MODEL).filter { it != Build.UNKNOWN }.joinToString(" "),
            "phone" to "${Build.MANUFACTURER} ${Build.MODEL}",
        )
    }

    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: UnsatisfiedLinkError) {
                main.post { result.error("unsupported", e.message, null) }
            } catch (e: Throwable) {
                main.post { result.error("failed", e.toString(), null) }
            }
        }
    }

    /**
     * The graphics chip first: on most phones it reads the prompt several times quicker and
     * writes a little quicker too, with less of the phone's memory. Gemma also gets its
     * "drafter" there (speculative decoding: it guesses a few words ahead and checks them in one
     * go). On the processor the drafter was slower, so it's left off.
     *
     * Not every phone's graphics driver copes. A load or first reply that fails is remembered
     * for this model and the processor is used from then on; so is one that never came back
     * (the driver took the app down), counted by [TRIES].
     */
    private fun load(path: String, mtp: Boolean): Map<String, Any> {
        val key = "on:$path:${File(path).length()}"
        // Already here, unless it's on the graphics chip and that just failed.
        if (engine != null && enginePath == path && !(on == "gpu" && prefs.getString(key, null) == "cpu")) return loaded(0)
        closeAll()
        dropStaleCaches(path)
        val t = SystemClock.elapsedRealtime()
        if (prefs.getInt(TRIES, 0) >= 2) prefs.edit().putString(key, "cpu").putInt(TRIES, 0).commit()
        var tried = prefs.getString(key, null) ?: if (mtp) "gpu+mtp" else "gpu"
        while (engine == null && tried != "cpu") {
            prefs.edit().putInt(TRIES, prefs.getInt(TRIES, 0) + 1).commit()
            try {
                engine = open(path, gpu = true, mtp = tried == "gpu+mtp")
                on = "gpu"
                mode = tried
                prefs.edit().putString(key, tried).commit()
                gpuKey = key
            } catch (e: UnsatisfiedLinkError) {
                throw e
            } catch (e: Throwable) {
                Log.w(TAG, "$tried didn't start: $e")
                prefs.edit().putInt(TRIES, 0).commit()
                tried = if (tried == "gpu+mtp") "gpu" else "cpu"
                if (tried == "cpu") noGpu(path, key)
            }
        }
        if (engine == null) {
            engine = open(path, gpu = false, mtp = false)
            on = "cpu"
            mode = "cpu"
            prefs.edit().putInt(TRIES, 0).commit()
        }
        enginePath = path
        val ms = SystemClock.elapsedRealtime() - t
        Log.i(TAG, "loaded on $tried in $ms ms")
        return loaded(ms)
    }

    /** For the app's speed details: where the model runs, and how long it took to load. */
    private fun loaded(ms: Long): Map<String, Any> = mapOf("ms" to ms, "on" to on, "mode" to mode, "threads" to if (on == "cpu") threads else 0)

    /** Set while a model on the graphics chip hasn't yet written a reply. */
    private var gpuKey: String? = null

    // The benchmark flag only adds timings to the log: prompt read and words written a second.
    @OptIn(ExperimentalApi::class)
    private fun open(path: String, gpu: Boolean, mtp: Boolean): Engine {
        ExperimentalFlags.enableBenchmark = true
        val config = EngineConfig(
            modelPath = path,
            backend = if (gpu) Backend.GPU() else Backend.CPU(numOfThreads = fastCores().also { threads = it }),
            maxNumTokens = MAX_TOKENS,
            // LiteRT-LM keeps a prepared copy of the weights here, so the next load is quicker.
            cacheDir = context.cacheDir.path,
            speculativeDecodingConfig = if (mtp) SpeculativeDecodingConfig(SpeculativeDecodingMode.ADAPTIVE) else null,
        )
        val e = Engine(config)
        try {
            e.initialize()
        } catch (t: Throwable) {
            try {
                e.close()
            } catch (_: Throwable) {
            }
            throw t
        }
        return e
    }

    /** The graphics chip didn't work out for this model: the processor from now on. */
    private fun noGpu(path: String, key: String) {
        prefs.edit().putString(key, "cpu").putInt(TRIES, 0).commit()
        gpuKey = null
        // Its prepared copy for the graphics chip (as big as the model's weights) isn't needed.
        val name = File(path).name
        context.cacheDir.listFiles()?.filter { it.name.startsWith("${name}_") && it.name.contains("mldrift") }?.forEach { it.delete() }
    }

    /** Prepared copies of models no longer here (a model you swapped for another). */
    private fun dropStaleCaches(path: String) {
        val f = File(path)
        context.cacheDir.listFiles()?.filter { it.name.startsWith("${f.name}_") && !it.name.contains("_${f.length()}") }?.forEach { it.delete() }
    }

    /**
     * Threads for the processor: its quick cores, not the small ones that save battery (a thread
     * on one of those holds the rest up). 4 on a Galaxy A55, 6 on an S24 Ultra.
     */
    private fun fastCores(): Int {
        val max = (0 until Runtime.getRuntime().availableProcessors()).mapNotNull { i ->
            try {
                File("/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq").readText().trim().toLong()
            } catch (_: Throwable) {
                null
            }
        }
        if (max.isEmpty()) return 4
        val fast = max.count { it > max.min() }
        return (if (fast == 0) max.size else fast).coerceIn(2, 6)
    }

    private fun start(system: String, history: List<Map<String, String>>) {
        val e = engine ?: throw IllegalStateException("No model loaded")
        conversation?.close()
        conversation = e.createConversation(
            ConversationConfig(
                systemInstruction = Contents.of(system),
                initialMessages = history.map { if (it["role"] == "model") Message.model(it["text"]!!) else Message.user(it["text"]!!) },
                samplerConfig = SamplerConfig(topK = 40, topP = 0.95, temperature = 0.8, seed = 0),
                maxOutputToken = MAX_REPLY,
                thinkingConfig = ThinkingConfig(false),
                // Reads the prompt and what was said now, as the talk opens, rather than when you
                // send: the first reply then starts almost at once.
                prefillPrefaceOnInit = true,
            ),
        )
    }

    private fun send(id: Int, text: String) {
        val c = conversation
        if (c == null) {
            emit(mapOf("id" to id, "error" to "No talk started"))
            return
        }
        val done = Object()
        var finished = false
        var failed: Throwable? = null
        // Timings only, never words: how long to the first piece, and how quick after it.
        val t = SystemClock.elapsedRealtime()
        var first = 0L
        var pieces = 0
        try {
            c.sendMessageAsync(text, object : MessageCallback {
                override fun onMessage(message: Message) {
                    if (replying != id) return
                    val delta = message.contents.contents.filterIsInstance<Content.Text>().joinToString("") { it.text }
                    if (delta.isNotEmpty()) {
                        if (pieces++ == 0) first = SystemClock.elapsedRealtime()
                        emit(mapOf("id" to id, "delta" to delta))
                    }
                }

                override fun onDone() {
                    synchronized(done) { finished = true; done.notifyAll() }
                }

                override fun onError(throwable: Throwable) {
                    synchronized(done) { failed = throwable; finished = true; done.notifyAll() }
                }
            })
            // One reply at a time: the worker waits for this one before taking the next call.
            synchronized(done) { while (!finished) done.wait() }
        } catch (e: Throwable) {
            failed = e
        }
        val f = failed
        // Stop cuts a reply short with a cancellation: that's a finished reply too.
        if (f != null && f !is CancellationException && replying == id) {
            Log.w(TAG, "reply failed on $on after $pieces pieces: $f")
            // On the graphics chip, before it ever wrote: the processor from the next load.
            if (on == "gpu" && pieces == 0) enginePath?.let { p -> gpuKey?.let { noGpu(p, it) } }
            emit(mapOf("id" to id, "error" to f.toString()))
            return
        }
        if (pieces > 0 && gpuKey != null) {
            gpuKey = null
            prefs.edit().putInt(TRIES, 0).commit()
        }
        // How full the talk's window is, so the app knows when to start it again.
        val tokens = try {
            c.getTokenCount()
        } catch (_: Throwable) {
            -1
        }
        emit(mapOf("id" to id, "done" to true, "stopped" to (f != null), "tokens" to tokens) + stats(c, t, first, pieces))
    }

    /**
     * Timings only, never words: for the log, and for the speed details the app can show under
     * a reply (Settings, AI on this phone).
     */
    @OptIn(ExperimentalApi::class)
    private fun stats(c: Conversation, t: Long, first: Long, pieces: Int): Map<String, Any> {
        val ms = if (pieces > 0) SystemClock.elapsedRealtime() - first else 0
        val b = try {
            c.getBenchmarkInfo()
        } catch (_: Throwable) {
            null
        }
        Log.i(
            TAG,
            "reply on $mode: first piece ${if (pieces > 0) first - t else -1} ms, $pieces pieces in $ms ms" +
                (b?.let { " · read ${it.lastPrefillTokenCount} tokens at ${it.lastPrefillTokensPerSecond.toInt()}/s, wrote ${it.lastDecodeTokenCount} at ${it.lastDecodeTokensPerSecond.toInt()}/s" } ?: ""),
        )
        return buildMap {
            put("mode", mode)
            put("threads", if (on == "cpu") threads else 0)
            put("max", MAX_TOKENS)
            put("pieces", pieces)
            put("ms", ms)
            if (pieces > 0) put("first", first - t)
            if (b != null) {
                put("read", b.lastPrefillTokenCount)
                put("readRate", b.lastPrefillTokensPerSecond)
                put("wrote", b.lastDecodeTokenCount)
                put("writeRate", b.lastDecodeTokensPerSecond)
            }
        }
    }

    private fun sha256(path: String): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(path).use { s ->
            val buf = ByteArray(1 shl 20)
            while (true) {
                val n = s.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun emit(event: Map<String, Any>) {
        main.post { words?.success(event) }
    }

    private fun closeAll() {
        try {
            conversation?.close()
        } catch (_: Throwable) {
        }
        conversation = null
        try {
            engine?.close()
        } catch (_: Throwable) {
        }
        engine = null
        enginePath = null
        // Closed cleanly: whatever was being tried didn't take the app down.
        if (gpuKey != null) {
            gpuKey = null
            prefs.edit().putInt(TRIES, 0).commit()
        }
    }

    fun detach() {
        main.removeCallbacks(release)
        worker.execute { closeAll() }
    }

    companion object {
        private const val TAG = "Talk"
        private const val IDLE_MS = 60_000L

        /** Loads on the graphics chip that started and never finished a reply or closed. */
        private const val TRIES = "gpu tries"

        /** The talk's whole window (system prompt, what was said, the reply), in tokens. */
        private const val MAX_TOKENS = 4096

        /** A friend's reply is short; this is a backstop. */
        private const val MAX_REPLY = 400
    }
}
