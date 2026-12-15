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
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.MessageCallback
import com.google.ai.edge.litertlm.SamplerConfig
import com.google.ai.edge.litertlm.ThinkingConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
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
                // doesn't wait for it. Returns how long it took, in ms.
                "load" -> {
                    main.removeCallbacks(release)
                    run(result) { load(call.argument<String>("path")!!, call.argument<String>("backend") ?: "cpu") }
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

    private fun load(path: String, backend: String): Long {
        if (engine != null && enginePath == path) return 0
        closeAll()
        val t = SystemClock.elapsedRealtime()
        val config = EngineConfig(
            modelPath = path,
            backend = if (backend == "gpu") Backend.GPU() else Backend.CPU(numOfThreads = 4),
            maxNumTokens = MAX_TOKENS,
            // LiteRT-LM keeps a prepared copy of the weights here, so the next load is quicker.
            cacheDir = context.cacheDir.path,
        )
        engine = Engine(config).also { it.initialize() }
        enginePath = path
        val ms = SystemClock.elapsedRealtime() - t
        Log.i(TAG, "loaded on $backend in $ms ms")
        return ms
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
        // Timings only, never words: how long to the first piece, and pieces a second after it.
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
                    val ms = SystemClock.elapsedRealtime() - first
                    Log.i(TAG, "reply: first piece ${first - t} ms, $pieces pieces in $ms ms (${if (ms > 0) pieces * 1000 / ms else 0}/s)")
                    emit(mapOf("id" to id, "done" to true))
                    synchronized(done) { finished = true; done.notifyAll() }
                }

                override fun onError(throwable: Throwable) {
                    // Stop cuts a reply short with a cancellation: that's a finished reply too.
                    if (throwable is java.util.concurrent.CancellationException || replying != id) {
                        emit(mapOf("id" to id, "done" to true, "stopped" to true))
                    } else {
                        emit(mapOf("id" to id, "error" to throwable.toString()))
                    }
                    synchronized(done) { finished = true; done.notifyAll() }
                }
            })
            // One reply at a time: the worker waits for this one before taking the next call.
            synchronized(done) { while (!finished) done.wait() }
        } catch (e: Throwable) {
            emit(mapOf("id" to id, "error" to e.toString()))
        }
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
    }

    fun detach() {
        main.removeCallbacks(release)
        worker.execute { closeAll() }
    }

    companion object {
        private const val TAG = "Talk"
        private const val IDLE_MS = 60_000L

        /** The talk's whole window (system prompt, what was said, the reply), in tokens. */
        private const val MAX_TOKENS = 4096

        /** A friend's reply is short; this is a backstop. */
        private const val MAX_REPLY = 400
    }
}
