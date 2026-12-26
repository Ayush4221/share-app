package dev.hotspotdrop.hotspot_drop

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.annotation.RequiresApi
import dev.hotspotdrop.core.Storage
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.channels.FileChannel

/**
 * Saves into Downloads/Hotspot Drop. Pieces go straight into the final file, so nothing is
 * copied at the end. Android 10+ hides the file until it is complete; older versions use ".part".
 */
class DownloadsStorage(private val context: Context) : Storage {
    private val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
    private val resolver get() = context.contentResolver

    @Suppress("DEPRECATION")
    private val folder
        get() = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), FOLDER)

    override fun create(name: String, mime: String): String =
        if (modern) createModern(name, mime) else createLegacy(name)

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun createModern(name: String, mime: String): String {
        val type = mime.ifBlank {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
                ?: "application/octet-stream"
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, type)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
        return (uri ?: throw IOException("Downloads is not available")).toString()
    }

    private fun createLegacy(name: String): String {
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("allow storage access for this app, then retry")
        val base = File(name).nameWithoutExtension
        val extension = File(name).extension.let { if (it.isEmpty()) "" else ".$it" }
        var target = File(folder, name)
        var n = 1
        while (target.exists() || part(target).exists()) target = File(folder, "$base (${n++})$extension")
        part(target).createNewFile()
        return target.path
    }

    override fun open(location: String): FileChannel? {
        if (!modern) return part(File(location)).takeIf { it.exists() }?.let { RandomAccessFile(it, "rw").channel }
        val descriptor = try {
            resolver.openFileDescriptor(Uri.parse(location), "rw") ?: return null
        } catch (e: IOException) {
            return null
        }
        // Closing the channel closes this stream, which owns the descriptor.
        return ParcelFileDescriptor.AutoCloseOutputStream(descriptor).channel
    }

    override fun finish(location: String): String {
        if (modern) {
            val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            resolver.update(Uri.parse(location), values, null, null)
        } else {
            val target = File(location)
            if (!part(target).renameTo(target)) throw IOException("Could not rename ${target.name}")
            MediaScannerConnection.scanFile(context, arrayOf(location), null, null)
        }
        return location
    }

    override fun exists(location: String): Boolean = if (modern) {
        try {
            resolver.openFileDescriptor(Uri.parse(location), "r")?.use { true } ?: false
        } catch (e: Exception) {
            false
        }
    } else {
        File(location).exists() || part(File(location)).exists()
    }

    /** Asks for the folder too, because some file managers move a deleted file to a hidden folder. */
    override fun kept(location: String): Boolean {
        if (!modern) return File(location).exists()
        return runCatching {
            resolver.query(Uri.parse(location), arrayOf(MediaStore.MediaColumns.RELATIVE_PATH), null, null, null)
                ?.use { it.moveToFirst() && it.getString(0) == "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/" } == true
        }.getOrDefault(false)
    }

    /** Files this app saved earlier, newest first. Older Android versions would need a permission for this. */
    fun recent(): List<Map<String, Any>> {
        if (!modern) return emptyList()
        val columns = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE)
        return resolver.query(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI, columns,
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ?", arrayOf("${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/"),
            "${MediaStore.MediaColumns.DATE_ADDED} DESC",
        )?.use {
            buildList {
                while (size < MOST_LISTED && it.moveToNext()) {
                    val uri = ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, it.getLong(0))
                    val name = it.getString(1) ?: "file"
                    // Still on its way from another phone.
                    if (!name.endsWith(".part")) add(mapOf("uri" to uri.toString(), "name" to name, "size" to it.getLong(2)))
                }
            }
        } ?: emptyList()
    }

    override fun delete(location: String) {
        runCatching {
            if (modern) resolver.delete(Uri.parse(location), null, null) else part(File(location)).delete()
        }
    }

    @Suppress("DEPRECATION")
    override fun freeBytes(): Long = StatFs(Environment.getExternalStorageDirectory().path).availableBytes

    private fun part(file: File) = File(file.path + ".part")

    companion object {
        const val FOLDER = "Hotspot Drop"
        private const val MOST_LISTED = 2000
    }
}
