package dev.amaan.diary

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Text to and from other apps (lib/diary/handoff.dart), on the "me/handoff" channel:
 *
 * - "assistants": which of the chat apps Me knows are installed (they're listed under
 *   <queries> in the manifest, so Me may see them).
 * - "send": hands text to one app with Android's share (ACTION_SEND), or to the share sheet
 *   when that app isn't there or takes no shared text.
 * - "takeShared": text someone shared to Me (ShareInActivity), once.
 * - "open": brings a chat app forward as it was left.
 */
class Handoff(private val activity: Activity) {
    fun attach(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, "me/handoff")
        live = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "assistants" -> result.success(ASSISTANTS.filter { installed(it) })
                "send" -> result.success(send(call.argument<String>("text")!!, call.argument<String>("app")))
                "takeShared" -> result.success(take(activity))
                // Back to the chat app as it was, without starting a new chat.
                "open" -> result.success(open(call.argument<String>("app")!!))
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        live = null
    }

    /**
     * Android lets an app read the clipboard only while its window has focus, which comes a
     * moment after it's back on screen: the diary looks for an assistant's copied list then.
     */
    fun onWindowFocus(hasFocus: Boolean) {
        if (hasFocus) live?.invokeMethod("focus", null)
    }

    private fun installed(pkg: String) = try {
        activity.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private fun open(app: String): Boolean {
        val launch = activity.packageManager.getLaunchIntentForPackage(app) ?: return false
        activity.startActivity(launch)
        return true
    }

    /** True if it reached [app] itself; false if the share sheet opened instead. */
    private fun send(text: String, app: String?): Boolean {
        // Its own task, so the chat stays in the chat app: Me's icon still opens Me, and
        // "open again" finds the same chat.
        val share = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (app != null) {
            try {
                activity.startActivity(Intent(share).setPackage(app))
                return true
            } catch (_: ActivityNotFoundException) {
                // Not installed, or it takes no shared text: let the person pick.
            }
        }
        activity.startActivity(Intent.createChooser(share, null))
        return false
    }

    companion object {
        /** ChatGPT, Claude and Gemini, in the order Me shows them. */
        val ASSISTANTS = listOf("com.openai.chatgpt", "com.anthropic.claude", "com.google.android.apps.bard")

        /** The open diary's channel, to tell it at once when something is shared to Me. */
        var live: MethodChannel? = null

        private fun file(context: Context) = File(context.filesDir, "shared.txt")

        /** Keeps what was shared until the diary takes it, even if Me wasn't running. */
        fun keep(context: Context, text: String) {
            file(context).writeText(text)
            live?.invokeMethod("shared", null)
        }

        fun take(context: Context): String? {
            val f = file(context)
            if (!f.exists()) return null
            val text = f.readText()
            f.delete()
            return text
        }
    }
}
