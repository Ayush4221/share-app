package dev.hotspotdrop.hotspot_drop

import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import dev.hotspotdrop.core.DropServer
import dev.hotspotdrop.core.SharedFile
import java.io.File
import java.net.BindException
import java.util.concurrent.ConcurrentHashMap

/**
 * The one running server. It belongs to the app and not to the screen, so closing the screen
 * does not end a transfer. [DropService] keeps the app alive while nobody is looking at it.
 */
object Receiver {
    @Volatile var server: DropServer? = null
        private set
    @Volatile var error: String? = null
        private set

    /** Goes up when files on this phone change, such as when a received one is deleted in another app. */
    @Volatile var changes = 0
        private set
    private var watching = false

    /** Where each offered file is, by its id. */
    private val offered = ConcurrentHashMap<String, Uri>()

    @Synchronized
    fun start(context: Context) {
        if (server != null) return
        val app = context.applicationContext
        if (!watching) {
            watching = true
            app.contentResolver.registerContentObserver(
                Uri.parse("content://${MediaStore.AUTHORITY}"), true,
                object : ContentObserver(null) {
                    override fun onChange(selfChange: Boolean) {
                        changes++
                    }
                },
            )
        }
        // Earlier versions kept one link for ever. Every connection now gets a new one.
        app.getSharedPreferences("drop", Context.MODE_PRIVATE).edit().remove("token").apply()
        // Access to files offered in an earlier run is no longer needed.
        app.contentResolver.persistedUriPermissions.forEach { release(app, it.uri) }
        try {
            val page = app.assets.open("index.html").use { it.readBytes() }
            server = DropServer(DownloadsStorage(app), File(app.filesDir, "partial"), deviceName(app), page)
                .also { it.start() }
            error = null
        } catch (e: Exception) {
            Log.w("HotspotDrop", "The server didn't start", e)
            error = if (e is BindException) "Another app uses the connection that Hotspot Drop needs."
            else "Hotspot Drop couldn't start its connection."
        }
    }

    @Synchronized
    fun stop(context: Context) {
        server?.stop()
        server = null
        offered.values.forEach { release(context, it) }
        offered.clear()
    }

    @Synchronized
    fun share(context: Context, files: Map<Uri, SharedFile>) {
        start(context)
        files.forEach { (uri, file) ->
            // Without this, the file could no longer be read once the screen is closed.
            runCatching {
                context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            offered[file.id] = uri
        }
        server?.share(files.values.toList())
    }

    fun unshare(context: Context, id: String) {
        server?.unshare(id)
        offered.remove(id)?.let { release(context, it) }
    }

    fun disconnect(context: Context) {
        server?.disconnect()
        tidy(context)
    }

    /** Ends unused connections, and gives up access to files that are no longer on offer. */
    @Synchronized
    fun tidy(context: Context) {
        val s = server ?: return
        s.tidy()
        val kept = s.sharedFiles().map { it.id }.toSet()
        for (id in offered.keys - kept) offered.remove(id)?.let { release(context, it) }
    }

    fun location(id: String): String? = offered[id]?.toString()

    private fun release(context: Context, uri: Uri) {
        runCatching {
            context.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    private fun deviceName(context: Context): String =
        Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() }
            ?: Build.MODEL
}
