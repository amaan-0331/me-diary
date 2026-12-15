package dev.amaan.diary

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var backup: MethodChannel? = null
    private var authPending: MethodChannel.Result? = null
    private var pickPending: MethodChannel.Result? = null
    private val here = Here(this)
    private val handoff = Handoff(this)
    private val talk = Talk(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        QuickNoteActivity.mainDiary = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "me/diary")
        here.attach(flutterEngine.dartExecutor.binaryMessenger)
        handoff.attach(flutterEngine.dartExecutor.binaryMessenger)
        Ai.attach(flutterEngine.dartExecutor.binaryMessenger)
        Health.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        talk.attach(flutterEngine.dartExecutor.binaryMessenger)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "me/backup")
        backup = channel
        DriveBackup.listener = { channel.invokeMethod("changed", null) }
        DriveBackup.schedule(this)
        LocalBackup.soon(this)
        val progress = { done: Int, total: Int -> channel.invokeMethod("progress", listOf(done, total)) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Google Drive (DriveBackup.kt)
                "status" -> result.success(DriveBackup.status(this) + LocalBackup.status(this))
                "connect" -> connect(result)
                "enable" -> background(result) { DriveBackup.enable(this); null }
                "configure" -> background(result) {
                    DriveBackup.configure(this, call.argument<String>("frequency"), call.argument<Boolean>("cellular"))
                    null
                }
                "turnOff" -> background(result) { DriveBackup.turnOff(this); null }
                "backUp" -> background(result) { DriveBackup.backUp(this, progress); null }
                "soon" -> background(result) {
                    DriveBackup.soon(this)
                    LocalBackup.soon(this)
                    null
                }
                "find" -> background(result) { DriveBackup.find(this) }
                "downloadPhotos" -> background(result) {
                    DriveBackup.downloadPhotos(this, File(call.argument<String>("path")!!), progress)
                    null
                }
                // The copy on the phone (LocalBackup.kt)
                "localOn" -> background(result) { LocalBackup.setOn(this, call.argument<Boolean>("on")!!); null }
                "saveLocal" -> background(result) { LocalBackup.save(this); null }
                "openLocal" -> openLocal(result)
                "stageLocal" -> background(result) {
                    LocalBackup.stage(File(call.argument<String>("zip")!!), File(call.argument<String>("path")!!))
                    null
                }
                "adoptLocal" -> background(result) {
                    LocalBackup.adopt(this, Uri.parse(call.argument<String>("uri")), call.argument<String>("name"))
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Android's file picker, opened at Documents/Me (or Documents/AMN, to move a diary over from
     * AMN; see LocalBackup.pickerFolder); then the backup picked there, read.
     */
    private fun openLocal(result: MethodChannel.Result) {
        pickPending?.success(null)
        pickPending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"))
            .putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:${LocalBackup.pickerFolder()}"),
            )
            .addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        try {
            startActivityForResult(intent, PICK)
        } catch (e: Exception) {
            pickPending = null
            result.error("no_picker", "No file picker on this phone", null)
        }
    }

    /** Google's account picker, then its "Allow Me to…" screen. Answers the account, or null. */
    private fun connect(result: MethodChannel.Result) {
        authPending?.success(null)
        authPending = result
        Identity.getAuthorizationClient(this).authorize(DriveBackup.request(null))
            .addOnSuccessListener { r ->
                if (r.hasResolution()) {
                    try {
                        startIntentSenderForResult(r.pendingIntent!!.intentSender, AUTH, null, 0, 0, 0, null)
                    } catch (e: Exception) {
                        authFailed(e)
                    }
                } else {
                    authorized(r)
                }
            }
            .addOnFailureListener(::authFailed)
    }

    private fun authorized(r: AuthorizationResult) {
        val result = authPending ?: return
        authPending = null
        val token = r.accessToken ?: return result.error("auth", "Google didn't allow the backup", null)
        val email = runCatching { r.toGoogleSignInAccount()?.email }.getOrNull()
        background(result) { DriveBackup.signedIn(this, token, email) }
    }

    private fun authFailed(e: Exception) {
        val result = authPending ?: return
        authPending = null
        val message = if (e is ApiException && e.statusCode == CommonStatusCodes.DEVELOPER_ERROR) {
            "Me isn't registered with Google for this build yet (its OAuth client in Google Cloud)"
        } else {
            e.message ?: e.toString()
        }
        result.error("auth", message, null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        DriveBackup.listener = null
        QuickNoteActivity.mainDiary = null
        handoff.detach()
        talk.detach()
        backup = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("io", e.message ?: e.toString(), null) }
            }
        }.start()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        here.onWindowFocus(hasFocus)
        handoff.onWindowFocus(hasFocus)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (!here.onPermissionResult(requestCode, grantResults)) super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == AUTH) {
            if (resultCode != Activity.RESULT_OK) {
                authPending?.success(null)
                authPending = null
                return
            }
            try {
                authorized(Identity.getAuthorizationClient(this).getAuthorizationResultFromIntent(data))
            } catch (e: Exception) {
                authFailed(e)
            }
            return
        }
        if (requestCode == PICK) {
            val result = pickPending ?: return
            pickPending = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) return result.success(null)
            // Keep access, to keep this file up to date if it's restored (LocalBackup.adopt).
            runCatching {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }.recoverCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            background(result) { LocalBackup.open(this, uri) }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private companion object {
        const val AUTH = 4105
        const val PICK = 4106
    }
}
