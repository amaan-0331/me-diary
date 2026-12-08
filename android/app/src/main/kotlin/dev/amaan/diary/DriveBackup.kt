package dev.amaan.amn

import android.accounts.Account
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.auth.api.identity.RevokeAccessRequest
import com.google.android.gms.common.api.Scope
import com.google.android.gms.tasks.Tasks
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.time.Instant
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit

/**
 * The diary's Google Drive backup, the way WhatsApp does it: sign in once, and AMN keeps a copy
 * in Drive's hidden app folder (only AMN can see it; it counts toward the account's storage),
 * updated by itself in the background through WorkManager.
 *
 * In Drive there's "diary.json" (the words) and one "photos/<name>" file per photo. A photo never
 * changes once it's added, so each one is uploaded once. A backup sends the photos Drive doesn't
 * have, then a new diary.json, then removes the old diary.json and photos no entry uses any more.
 *
 * Status lives in the "amn_backup" preferences, which Android's own backup leaves out
 * (data_extraction_rules.xml): a new phone starts unconnected and offers the backup it finds.
 */
object DriveBackup {
    private const val PREFS = "amn_backup"
    private const val ACCOUNT = "account"
    private const val ENABLED = "enabled"
    private const val LAST_AT = "lastAt"
    private const val SIZE = "size"
    private const val ERROR = "error"
    private const val FREQUENCY = "frequency"
    private const val CELLULAR = "cellular"
    private const val SIGN_IN = "signIn"

    private const val SCOPE = "https://www.googleapis.com/auth/drive.appdata"
    private const val API = "https://www.googleapis.com/drive/v3"
    private const val UPLOAD = "https://www.googleapis.com/upload/drive/v3"
    private const val DIARY = "diary.json"
    private const val PHOTO = "photos/"

    private const val PERIODIC = "diary-backup"
    private const val SOON = "diary-backup-soon"

    /** Google wants the person to sign in (or allow AMN) again; only the app can ask. */
    class NeedsSignIn : Exception("Sign in to Google again to keep backing up")

    @Volatile
    var running = false
        private set

    /** Called on the main thread whenever the status changes. */
    @Volatile
    var listener: (() -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())

    /** Tells the app the status changed (this backup's or [LocalBackup]'s). */
    fun notifyChanged() {
        main.post { listener?.invoke() }
    }

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Where path_provider's documents directory puts the diary (DiaryStore.open). */
    private fun diaryDir(c: Context) = File(c.getDir("flutter", Context.MODE_PRIVATE), "diary")

    fun status(c: Context): Map<String, Any?> {
        val p = prefs(c)
        return mapOf(
            "enabled" to p.getBoolean(ENABLED, false),
            "account" to p.getString(ACCOUNT, null),
            "lastAt" to p.getLong(LAST_AT, 0).takeIf { it > 0 },
            "size" to p.getLong(SIZE, -1).takeIf { it >= 0 },
            "error" to p.getString(ERROR, null),
            "frequency" to p.getString(FREQUENCY, "write"),
            "cellular" to p.getBoolean(CELLULAR, false),
            "running" to running,
            "signIn" to p.getBoolean(SIGN_IN, false),
        )
    }

    // Signing in

    /** Asks for Drive's app folder only. With no account, Google shows its account picker. */
    fun request(account: String?): AuthorizationRequest =
        AuthorizationRequest.builder()
            .setRequestedScopes(listOf(Scope(SCOPE)))
            .apply {
                if (account != null) setAccount(Account(account, "com.google"))
                else setPrompt(AuthorizationRequest.Prompt.SELECT_ACCOUNT)
            }
            .build()

    /** After the person picked an account and allowed AMN: remembers which one. */
    fun signedIn(c: Context, token: String, email: String?): String {
        val account = email ?: Drive(c, token).email()
        val p = prefs(c)
        val switched = p.getString(ACCOUNT, null) != account
        p.edit().putString(ACCOUNT, account).remove(ERROR).remove(SIGN_IN).apply {
            // Another account: nothing goes to it until the person decides about the backup
            // it may already have (see enable).
            if (switched) putBoolean(ENABLED, false).remove(LAST_AT).remove(SIZE)
        }.commit()
        if (switched) schedule(c)
        notifyChanged()
        return account
    }

    /** A token without asking; [NeedsSignIn] if Google wants the person first. */
    private fun silentToken(c: Context): String {
        val account = prefs(c).getString(ACCOUNT, null) ?: throw NeedsSignIn()
        val result = try {
            Tasks.await(Identity.getAuthorizationClient(c).authorize(request(account)), 60, TimeUnit.SECONDS)
        } catch (e: ExecutionException) {
            throw IOException(e.cause?.message ?: "Google sign-in failed", e.cause)
        }
        if (result.hasResolution()) throw NeedsSignIn()
        return result.accessToken ?: throw NeedsSignIn()
    }

    // Settings

    /** Turns backups on (after the person chose what to do with a backup already in Drive). */
    fun enable(c: Context) {
        prefs(c).edit().putBoolean(ENABLED, true).commit()
        schedule(c)
        notifyChanged()
    }

    fun configure(c: Context, frequency: String?, cellular: Boolean?) {
        prefs(c).edit().apply {
            if (frequency != null) putString(FREQUENCY, frequency)
            if (cellular != null) putBoolean(CELLULAR, cellular)
        }.commit()
        schedule(c)
        notifyChanged()
    }

    /** Stops backing up and lets go of the account. What's in Drive stays there. */
    fun turnOff(c: Context) {
        val account = prefs(c).getString(ACCOUNT, null)
        prefs(c).edit().clear().commit()
        WorkManager.getInstance(c).apply {
            cancelUniqueWork(PERIODIC)
            cancelUniqueWork(SOON)
        }
        if (account != null) {
            runCatching {
                Identity.getAuthorizationClient(c).revokeAccess(
                    RevokeAccessRequest.builder()
                        .setAccount(Account(account, "com.google"))
                        .setScopes(listOf(Scope(SCOPE)))
                        .build(),
                )
            }
        }
        notifyChanged()
    }

    // Scheduling

    private fun constraints(c: Context) = Constraints.Builder()
        .setRequiredNetworkType(if (prefs(c).getBoolean(CELLULAR, false)) NetworkType.CONNECTED else NetworkType.UNMETERED)
        .setRequiresBatteryNotLow(true)
        .build()

    /**
     * The regular backup: daily, weekly or monthly. "After I write" keeps a daily one too, to
     * catch anything a backup after writing missed. Safe to call on every launch.
     */
    fun schedule(c: Context) {
        val p = prefs(c)
        val wm = WorkManager.getInstance(c)
        val frequency = p.getString(FREQUENCY, "write")
        if (!p.getBoolean(ENABLED, false) || frequency == "manual") {
            wm.cancelUniqueWork(PERIODIC)
            wm.cancelUniqueWork(SOON)
            return
        }
        val days = when (frequency) {
            "weekly" -> 7L
            "monthly" -> 30L
            else -> 1L
        }
        val work = PeriodicWorkRequest.Builder(BackupWorker::class.java, days, TimeUnit.DAYS)
            .setConstraints(constraints(c))
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.MINUTES)
            .build()
        wm.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.UPDATE, work)
    }

    /** After writing ("After I write"): a backup as soon as the network allows. */
    fun soon(c: Context) {
        val p = prefs(c)
        if (!p.getBoolean(ENABLED, false) || p.getString(FREQUENCY, "write") != "write") return
        val work = OneTimeWorkRequest.Builder(BackupWorker::class.java)
            .setConstraints(constraints(c))
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(c).enqueueUniqueWork(SOON, ExistingWorkPolicy.REPLACE, work)
    }

    // Backing up

    private val lock = Any()

    /**
     * Brings the copy in Drive up to date. [progress] gets (photos sent, photos to send).
     * Records the outcome in the status, and throws if it failed.
     */
    fun backUp(c: Context, progress: ((Int, Int) -> Unit)? = null) = synchronized(lock) {
        val p = prefs(c)
        if (!p.getBoolean(ENABLED, false)) return@synchronized
        running = true
        notifyChanged()
        try {
            val started = System.currentTimeMillis()
            val dir = diaryDir(c)
            val source = File(dir, DIARY)
            val drive = Drive(c, silentToken(c))
            val remote = drive.list()
            val diaries = remote.filter { it.name == DIARY }
            val photos = remote.filter { it.name.startsWith(PHOTO) }.groupBy { it.name.removePrefix(PHOTO) }

            if (source.exists()) {
                // One snapshot: the photos it names are the ones sent with it.
                val snapshot = File(c.cacheDir, "backup-$DIARY")
                source.copyTo(snapshot, overwrite = true)
                val (entries, used) = read(snapshot)

                // Photos Drive doesn't have, or has only part of.
                val send = used.mapNotNull { name -> File(dir, PHOTO + name).takeIf { it.isFile } }
                    .filter { f -> photos[f.name]?.any { it.size == f.length() } != true }
                send.forEachIndexed { i, f ->
                    progress?.let { main.post { it(i, send.size) } }
                    drive.upload(PHOTO + f.name, f, "application/octet-stream")
                    photos[f.name]?.forEach { drive.delete(it.id) }
                }
                progress?.let { main.post { it(send.size, send.size) } }

                val unchanged = diaries.isNotEmpty() && source.lastModified() < p.getLong(LAST_AT, 0) && send.isEmpty()
                if (!unchanged) {
                    drive.upload(DIARY, snapshot, "application/json", mapOf("entries" to "$entries", "photos" to "${used.size}"))
                    diaries.forEach { drive.delete(it.id) }
                }
                snapshot.delete()

                // Photos no entry uses any more. One the diary names but this phone doesn't
                // have (words came back with the phone, photos didn't) stays.
                photos.filterKeys { it !in used }.values.flatten().forEach { drive.delete(it.id) }
            }

            val size = drive.list().sumOf { it.size }
            p.edit().putLong(LAST_AT, started).putLong(SIZE, size).remove(ERROR).remove(SIGN_IN).commit()
        } catch (e: Exception) {
            p.edit().putString(ERROR, e.message ?: e.toString()).putBoolean(SIGN_IN, e is NeedsSignIn).commit()
            throw e
        } finally {
            running = false
            notifyChanged()
        }
    }

    /** How many entries the diary has, and the photos its entries use. */
    private fun read(json: File): Pair<Int, Set<String>> {
        val entries = JSONObject(json.readText()).optJSONArray("entries") ?: JSONArray()
        val used = mutableSetOf<String>()
        for (i in 0 until entries.length()) {
            val photos = entries.optJSONObject(i)?.optJSONArray("photos") ?: continue
            for (j in 0 until photos.length()) {
                val name = photos.optString(j)
                if (name.isNotEmpty() && !name.contains('/')) used += name
            }
        }
        return entries.length() to used
    }

    // Restoring

    /**
     * The newest backup in Drive, for the "Backup found" question: its diary.json, downloaded
     * to the cache, and when it was made. Null if Drive has none.
     */
    fun find(c: Context): Map<String, Any?>? = synchronized(lock) {
        val drive = Drive(c, silentToken(c))
        val remote = drive.list()
        val diary = remote.filter { it.name == DIARY }.maxByOrNull { it.modified } ?: return@synchronized null
        val file = File(c.cacheDir, "restore-$DIARY")
        drive.download(diary.id, file)
        mapOf(
            "path" to file.path,
            "at" to diary.modified,
            "size" to remote.sumOf { it.size },
            "photos" to remote.count { it.name.startsWith(PHOTO) },
        )
    }

    /**
     * Puts every photo in the backup into [into] (an empty folder), copying the ones this phone
     * already has instead of downloading them.
     */
    fun downloadPhotos(c: Context, into: File, progress: ((Int, Int) -> Unit)?) = synchronized(lock) {
        val drive = Drive(c, silentToken(c))
        val photos = drive.list().filter { it.name.startsWith(PHOTO) }
            .groupBy { it.name.removePrefix(PHOTO) }
            .filterKeys { it.isNotEmpty() && !it.contains('/') && !it.contains("..") }
            .mapValues { (_, copies) -> copies.maxBy { it.size } }
        val local = File(diaryDir(c), "photos")
        into.mkdirs()
        photos.entries.forEachIndexed { i, (name, file) ->
            progress?.let { main.post { it(i, photos.size) } }
            val have = File(local, name)
            if (have.isFile && have.length() == file.size) have.copyTo(File(into, name), overwrite = true)
            else drive.download(file.id, File(into, name))
        }
        progress?.let { main.post { it(photos.size, photos.size) } }
    }

    // Drive's REST API, with just what the backup needs.

    private class Remote(val id: String, val name: String, val size: Long, val modified: Long)

    private class Drive(val c: Context, var token: String) {
        fun email(): String = request("GET", "$API/about?fields=user(emailAddress)") {
            JSONObject(it.inputStream.bufferedReader().readText()).getJSONObject("user").getString("emailAddress")
        }

        fun list(): List<Remote> {
            val out = mutableListOf<Remote>()
            var page: String? = null
            do {
                val url = "$API/files?spaces=appDataFolder&pageSize=1000" +
                    "&fields=${enc("nextPageToken,files(id,name,size,modifiedTime)")}" +
                    (page?.let { "&pageToken=${enc(it)}" } ?: "")
                val json = request("GET", url) { JSONObject(it.inputStream.bufferedReader().readText()) }
                val files = json.optJSONArray("files") ?: JSONArray()
                for (i in 0 until files.length()) {
                    val f = files.getJSONObject(i)
                    out += Remote(
                        f.getString("id"),
                        f.getString("name"),
                        f.optString("size", "0").toLongOrNull() ?: 0,
                        runCatching { Instant.parse(f.getString("modifiedTime")).toEpochMilli() }.getOrDefault(0),
                    )
                }
                page = json.optString("nextPageToken").ifEmpty { null }
            } while (page != null)
            return out
        }

        /** A new file in the app folder, sent as a resumable upload (photos can be big). */
        fun upload(name: String, file: File, type: String, properties: Map<String, String>? = null) {
            val meta = JSONObject()
                .put("name", name)
                .put("parents", JSONArray().put("appDataFolder"))
                .apply { if (properties != null) put("appProperties", JSONObject(properties)) }
                .toString().toByteArray()
            val session = request(
                "POST", "$UPLOAD/files?uploadType=resumable",
                headers = mapOf(
                    "Content-Type" to "application/json; charset=UTF-8",
                    "X-Upload-Content-Type" to type,
                    "X-Upload-Content-Length" to "${file.length()}",
                ),
                length = meta.size.toLong(),
                body = { it.write(meta) },
            ) { it.getHeaderField("Location") ?: throw IOException("Drive didn't start the upload") }
            request("PUT", session, headers = mapOf("Content-Type" to type), length = file.length(), body = { out ->
                file.inputStream().use { it.copyTo(out) }
            }) {}
        }

        fun delete(id: String) {
            try {
                request("DELETE", "$API/files/$id") {}
            } catch (e: Missing) {
            }
        }

        fun download(id: String, to: File) {
            val part = File(to.path + ".part")
            request("GET", "$API/files/$id?alt=media") { conn ->
                part.outputStream().use { out -> conn.inputStream.use { it.copyTo(out) } }
            }
            if (!part.renameTo(to)) throw IOException("Couldn't save ${to.name}")
        }

        class Missing(message: String) : IOException(message)

        /** One call; on 401 the token is refreshed and the call tried once more. */
        fun <T> request(
            method: String,
            url: String,
            headers: Map<String, String> = emptyMap(),
            length: Long? = null,
            body: ((OutputStream) -> Unit)? = null,
            read: (HttpURLConnection) -> T,
        ): T {
            var retried = false
            while (true) {
                val conn = URL(url).openConnection() as HttpURLConnection
                try {
                    conn.connectTimeout = 30_000
                    conn.readTimeout = 120_000
                    conn.requestMethod = method
                    conn.setRequestProperty("Authorization", "Bearer $token")
                    headers.forEach(conn::setRequestProperty)
                    if (body != null) {
                        conn.doOutput = true
                        if (length != null) conn.setFixedLengthStreamingMode(length)
                        conn.outputStream.use(body)
                    }
                    val code = conn.responseCode
                    if (code == 401 && !retried) {
                        retried = true
                        runCatching {
                            Tasks.await(
                                Identity.getAuthorizationClient(c).clearToken(ClearTokenRequest.builder().setToken(token).build()),
                                30, TimeUnit.SECONDS,
                            )
                        }
                        token = silentToken(c)
                        continue
                    }
                    if (code == 404) throw Missing(error(conn, code))
                    if (code !in 200..299) throw IOException(error(conn, code))
                    return read(conn)
                } finally {
                    conn.disconnect()
                }
            }
        }

        private fun error(conn: HttpURLConnection, code: Int): String {
            val text = runCatching { conn.errorStream?.bufferedReader()?.readText() }.getOrNull()
            val message = runCatching { JSONObject(text!!).getJSONObject("error").getString("message") }.getOrNull()
            return "Google Drive: ${message ?: "error $code"}"
        }

        private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    }
}

/** A backup in the background, scheduled by [DriveBackup.schedule] and [DriveBackup.soon]. */
class BackupWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = try {
        DriveBackup.backUp(applicationContext)
        Result.success()
    } catch (e: DriveBackup.NeedsSignIn) {
        Result.failure()
    } catch (e: Exception) {
        if (runAttemptCount < 5) Result.retry() else Result.failure()
    }
}
