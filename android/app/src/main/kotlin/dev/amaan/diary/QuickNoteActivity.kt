package dev.amaan.diary

import android.os.Bundle
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * A quick diary note, from the home screen's pencil widget (NoteWidget.kt) or the
 * "Write in diary" shortcut on Me's icon. A see-through window over the home screen, in its own
 * task, so closing it goes back to where you were rather than into Me.
 *
 * The UI is the Dart entry point `quickNote` (lib/diary/quick_note.dart), in its own engine.
 * It saves the note to the diary's inbox, then asks here to hand it to the app ([mainDiary]);
 * if the app doesn't have the diary open, it takes the note in itself.
 */
class QuickNoteActivity : FlutterActivity() {
    companion object {
        /** The app's "me/diary" channel while MainActivity's engine runs. */
        var mainDiary: MethodChannel? = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The card slides up by itself; the window only fades away at the end.
        overrideActivityTransition(OVERRIDE_TRANSITION_OPEN, 0, 0)
        overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, android.R.anim.fade_out)
    }

    override fun getDartEntrypointFunctionName(): String = "quickNote"

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    private var quick: MethodChannel? = null
    private val here = Here(this)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (!here.onPermissionResult(requestCode, grantResults)) super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    /** The keyboard can only come up once the window has focus; the card asks for it again then. */
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) quick?.invokeMethod("focused", null)
        here.onWindowFocus(hasFocus)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "me/quick")
        quick = channel
        here.attach(flutterEngine.dartExecutor.binaryMessenger)
        Ai.attach(flutterEngine.dartExecutor.binaryMessenger)
        Health.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // True if the app took the note in.
                "handOff" -> {
                    val main = mainDiary ?: return@setMethodCallHandler result.success(false)
                    main.invokeMethod("inbox", null, object : MethodChannel.Result {
                        override fun success(taken: Any?) {
                            if (taken == true) backUpSoon()
                            result.success(taken == true)
                        }

                        override fun error(code: String, message: String?, details: Any?) = result.success(false)
                        override fun notImplemented() = result.success(false)
                    })
                }
                "backUpSoon" -> {
                    backUpSoon()
                    result.success(null)
                }
                "close" -> {
                    if (call.argument<Boolean>("saved") == true) {
                        Toast.makeText(applicationContext, "Saved to your diary", Toast.LENGTH_SHORT).show()
                    }
                    result.success(null)
                    finish()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        quick = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Same as the diary's own "soon": the copy on the phone, and Drive if it's set to "After I write". */
    private fun backUpSoon() {
        DriveBackup.soon(applicationContext)
        LocalBackup.soon(applicationContext)
    }
}
