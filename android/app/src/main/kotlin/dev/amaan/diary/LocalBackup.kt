package dev.amaan.diary

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream

/**
 * A copy of the diary on the phone itself, outside Me: one zip in Documents/Me, with
 * diary.json and the photos. Me adds it through MediaStore, which needs no permission, and
 * files added that way stay when Me is uninstalled. It's on unless turned off, and kept up to
 * date by itself a little after you write.
 *
 * After a reinstall the zip belongs to no app, so Me can't open it by itself: "Restore from
 * this phone" opens Android's file picker, and Me keeps the file picked there up to date
 * from then on.
 *
 * The picker also takes AMN's backup (Documents/AMN/AMN diary backup.zip, the same format),
 * to move a diary over from AMN. That file stays AMN's: Me restores from it but never writes
 * to it, and makes its own copy in Documents/Me.
 *
 * Its status lives in the "me_local_backup" preferences, which Android's own backup leaves
 * out (data_extraction_rules.xml): a file from before a reinstall can't be written by its URI.
 */
object LocalBackup {
    private const val PREFS = "me_local_backup"
    private const val OFF = "off"
    private const val URI = "uri"
    private const val WHERE = "where"
    private const val LAST_AT = "lastAt"
    private const val SIZE = "size"
    private const val ERROR = "error"

    const val NAME = "Me diary backup.zip"
    private val FOLDER = "${Environment.DIRECTORY_DOCUMENTS}/Me"

    /** AMN's backup, which "Restore from this phone" also takes. */
    private const val AMN_NAME = "AMN diary backup"
    private val AMN_FOLDER = "${Environment.DIRECTORY_DOCUMENTS}/AMN"
    private const val WORK = "local-backup"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun diaryDir(c: Context) = File(c.getDir("flutter", Context.MODE_PRIVATE), "diary")

    fun status(c: Context): Map<String, Any?> {
        val p = prefs(c)
        return mapOf(
            "localOn" to !p.getBoolean(OFF, false),
            "localWhere" to p.getString(WHERE, null),
            "localAt" to p.getLong(LAST_AT, 0).takeIf { it > 0 },
            "localSize" to p.getLong(SIZE, -1).takeIf { it >= 0 },
            "localError" to p.getString(ERROR, null),
        )
    }

    fun setOn(c: Context, on: Boolean) {
        prefs(c).edit().putBoolean(OFF, !on).commit()
        if (on) soon(c) else WorkManager.getInstance(c).cancelUniqueWork(WORK)
        DriveBackup.notifyChanged()
    }

    /** A copy soon, if it's on and the diary changed since the last one. */
    fun soon(c: Context) {
        val p = prefs(c)
        if (p.getBoolean(OFF, false)) return
        val diary = File(diaryDir(c), "diary.json")
        if (!diary.exists() || diary.lastModified() < p.getLong(LAST_AT, 0)) return
        WorkManager.getInstance(c).enqueueUniqueWork(
            WORK,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequest.Builder(LocalBackupWorker::class.java).build(),
        )
    }

    private val lock = Any()

    /** Writes the copy now. Records the outcome, and throws if it failed. */
    fun save(c: Context) = synchronized(lock) {
        val p = prefs(c)
        if (p.getBoolean(OFF, false)) return@synchronized
        val dir = diaryDir(c)
        val source = File(dir, "diary.json")
        if (!source.exists()) return@synchronized
        val started = System.currentTimeMillis()
        val zip = File(c.cacheDir, "local-backup.zip")
        try {
            val snapshot = source.readBytes()
            val json = JSONObject(String(snapshot))
            val entries = json.optJSONArray("entries")
            // A new install's empty diary mustn't take the place of a real backup.
            if (entries == null || entries.length() == 0) return@synchronized
            val used = mutableSetOf<String>()
            for (i in 0 until entries.length()) {
                val photos = entries.optJSONObject(i)?.optJSONArray("photos") ?: continue
                for (j in 0 until photos.length()) used += photos.optString(j)
            }

            ZipOutputStream(zip.outputStream().buffered()).use { out ->
                out.putNextEntry(ZipEntry("diary.json"))
                out.write(snapshot)
                out.closeEntry()
                // Photos are compressed already: storing them is faster and as small.
                out.setLevel(Deflater.NO_COMPRESSION)
                for (name in used) {
                    val f = File(dir, "photos/$name")
                    if (name.isEmpty() || name.contains('/') || !f.isFile) continue
                    out.putNextEntry(ZipEntry("photos/$name"))
                    f.inputStream().use { it.copyTo(out) }
                    out.closeEntry()
                }
            }

            val target = p.getString(URI, null)?.let(Uri::parse)
            val wrote = target != null && runCatching { copy(c, zip, target) }.isSuccess
            if (!wrote) {
                val uri = create(c)
                copy(c, zip, uri)
                p.edit().putString(URI, uri.toString()).putString(WHERE, "$FOLDER/${name(c, uri) ?: NAME}").commit()
            }
            p.edit().putLong(LAST_AT, started).putLong(SIZE, zip.length()).remove(ERROR).commit()
        } catch (e: Exception) {
            p.edit().putString(ERROR, e.message ?: e.toString()).commit()
            throw e
        } finally {
            zip.delete()
            DriveBackup.notifyChanged()
        }
    }

    private fun copy(c: Context, zip: File, to: Uri) {
        // "wt" truncates; some document providers only take "w".
        val out = try {
            c.contentResolver.openOutputStream(to, "wt")
        } catch (e: FileNotFoundException) {
            throw e
        } catch (e: Exception) {
            c.contentResolver.openOutputStream(to, "w")
        } ?: throw IOException("The backup file can't be opened")
        out.use { o -> zip.inputStream().use { it.copyTo(o) } }
    }

    /** The zip in Documents/Me: the one this install made before, or a new one. */
    private fun create(c: Context): Uri {
        val files = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        c.contentResolver.query(
            files,
            arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} = ?",
            arrayOf("$FOLDER/", NAME),
            null,
        )?.use { if (it.moveToFirst()) return Uri.withAppendedPath(files, it.getLong(0).toString()) }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, NAME)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/zip")
            put(MediaStore.MediaColumns.RELATIVE_PATH, FOLDER)
        }
        return c.contentResolver.insert(files, values) ?: throw IOException("Couldn't make the backup file in $FOLDER")
    }

    private fun name(c: Context, uri: Uri): String? = runCatching {
        c.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }.getOrNull()

    // Restoring

    /**
     * Reads a backup picked in Android's file picker: copies it into the cache and pulls out
     * its diary.json. Throws if it isn't a diary backup.
     */
    fun open(c: Context, uri: Uri): Map<String, Any?> {
        val zip = File(c.cacheDir, "restore.zip")
        val input = c.contentResolver.openInputStream(uri) ?: throw IOException("The file can't be opened")
        input.use { i -> zip.outputStream().use { i.copyTo(it) } }
        val json = File(c.cacheDir, "restore-diary.json")
        val photos = try {
            ZipFile(zip).use { z ->
                val entry = z.getEntry("diary.json") ?: throw IOException("That file isn’t a diary backup")
                z.getInputStream(entry).use { i -> json.outputStream().use { i.copyTo(it) } }
                z.entries().asSequence().count { !it.isDirectory && it.name.startsWith("photos/") }
            }
        } catch (e: java.util.zip.ZipException) {
            throw IOException("That file isn’t a diary backup")
        }
        return mapOf(
            "path" to json.path,
            "zip" to zip.path,
            "uri" to uri.toString(),
            "name" to name(c, uri),
            "photos" to photos,
        )
    }

    /** Puts the photos in the backup [zip] into [into] (an empty folder). */
    fun stage(zip: File, into: File) {
        into.mkdirs()
        ZipFile(zip).use { z ->
            for (e in z.entries()) {
                if (e.isDirectory || !e.name.startsWith("photos/")) continue
                val name = e.name.removePrefix("photos/")
                if (name.isEmpty() || name.contains('/') || name.contains("..")) continue
                z.getInputStream(e).use { i -> File(into, name).outputStream().use { i.copyTo(it) } }
            }
        }
        zip.delete()
    }

    /**
     * Where the file picker opens: Documents/Me if there's a copy of Me's there, otherwise
     * Documents/AMN if AMN made one (moving a diary over from AMN), otherwise Documents/Me.
     */
    fun pickerFolder(): String {
        val root = Environment.getExternalStorageDirectory()
        return when {
            File(root, FOLDER).isDirectory -> FOLDER
            File(root, AMN_FOLDER).isDirectory -> AMN_FOLDER
            else -> FOLDER
        }
    }

    /** AMN's backup file, by its name or the folder it's in. */
    fun isAmn(uri: Uri, name: String?): Boolean {
        if (name?.startsWith(AMN_NAME) == true) return true
        val id = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull() ?: return false
        return id.contains("$AMN_FOLDER/")
    }

    /**
     * After restoring from a picked file: that's the copy to keep up to date from now on. AMN's
     * backup stays AMN's: Me makes its own in Documents/Me instead.
     */
    fun adopt(c: Context, uri: Uri, name: String?) {
        if (isAmn(uri, name)) {
            prefs(c).edit().remove(URI).remove(WHERE).remove(LAST_AT).remove(SIZE).remove(ERROR).commit()
            runCatching { c.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
            soon(c)
        } else {
            prefs(c).edit().putString(URI, uri.toString()).putString(WHERE, name ?: NAME).remove(ERROR).commit()
        }
        DriveBackup.notifyChanged()
    }
}

class LocalBackupWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = try {
        LocalBackup.save(applicationContext)
        Result.success()
    } catch (e: Exception) {
        if (runAttemptCount < 3) Result.retry() else Result.failure()
    }
}
