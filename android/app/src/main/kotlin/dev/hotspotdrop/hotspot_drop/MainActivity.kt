package dev.hotspotdrop.hotspot_drop

import android.Manifest
import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.ThumbnailUtils
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Size
import android.view.WindowManager
import android.webkit.MimeTypeMap
import dev.hotspotdrop.core.Addresses
import dev.hotspotdrop.core.SharedFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executor
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var pendingPick: MethodChannel.Result? = null

    private val tilt by lazy { Tilt(applicationContext) }

    private val wifi get() = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

    private var freshStart = true

    private var guest: Guest? = null

    /** The address in a link that opened the app, until the screen has read it. */
    private var opened: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        freshStart = savedInstanceState == null
        if (freshStart) opened = addressIn(intent)
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // Android 9 and older save to Downloads with a permission. Newer versions need none.
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), PERMISSION_REQUEST)
        }
        // Only for showing progress while the app is in the background. Transfers work without it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSION_REQUEST)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        opened = addressIn(intent) ?: opened
    }

    /** The web page of another phone can open this app, which then asks to connect. Its number still has to be typed. */
    private fun addressIn(intent: Intent?): String? =
        intent?.data?.takeIf { intent.action == Intent.ACTION_VIEW && it.scheme == "hotspotdrop" }
            ?.buildUpon()?.scheme("http")?.build()?.toString()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Receiver.start(this)
        // Opening the app starts unconnected, unless files are still moving in the background.
        if (freshStart && Receiver.server?.snapshots()?.none { it["state"] == "active" } == true) {
            Receiver.server?.door?.closeInvite()
            Thread { Receiver.disconnect(applicationContext) }.start()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hotspot_drop").setMethodCallHandler(::onCall)
        guest = Guest(this, flutterEngine.dartExecutor.binaryMessenger)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "hotspot_drop/tilt").setStreamHandler(tilt)
    }

    override fun onResume() {
        super.onResume()
        tilt.resume()
        DropService.screenVisible = true
        // Also brings the server back after it was stopped from the notification.
        Receiver.start(this)
        DropService.start(this)
    }

    override fun onPause() {
        tilt.pause()
        DropService.screenVisible = false
        super.onPause()
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "pick" -> pick(result)
            "invite" -> {
                Receiver.start(this)
                Receiver.server?.door?.invite()
                result.success(null)
            }
            "closeInvite" -> {
                Receiver.server?.door?.closeInvite()
                result.success(null)
            }
            "decline" -> {
                Receiver.server?.door?.decline(call.arguments as String)
                result.success(null)
            }
            "disconnect" -> inBackground(result) { Receiver.disconnect(applicationContext) }
            "unshare" -> {
                Receiver.unshare(this, call.arguments as String)
                result.success(null)
            }
            "wifiSettings" -> {
                startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
                result.success(null)
            }
            "hotspotSettings" -> {
                hotspotSettings()
                result.success(null)
            }
            "open" -> result.success(open(Uri.parse(call.arguments as String)))
            "thumbnail" -> inBackground(result, pictures) { thumbnail(Uri.parse(call.arguments as String)) }
            "recent" -> inBackground(result) {
                Receiver.server?.checkReceived()
                DownloadsStorage(applicationContext).recent()
            }
            "openDownloads" -> {
                openDownloads()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Android lets no app turn the hotspot on, so this opens its page. Not every phone has the first one. */
    private fun hotspotSettings() {
        for (page in listOf("com.android.settings.WIFI_TETHER_SETTINGS", "android.settings.TETHER_SETTINGS", Settings.ACTION_WIRELESS_SETTINGS)) {
            if (runCatching { startActivity(Intent(page)) }.isSuccess) return
        }
        runCatching { startActivity(Intent(Settings.ACTION_SETTINGS)) }
    }

    /** Straight to the folder with the received files. Without a files app that can do that, to Downloads. */
    fun openDownloads() {
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val folder = if (File(downloads, DownloadsStorage.FOLDER).isDirectory) "/${DownloadsStorage.FOLDER}" else ""
        val uri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            "primary:${Environment.DIRECTORY_DOWNLOADS}$folder",
        )
        try {
            startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR))
        } catch (_: ActivityNotFoundException) {
            startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
        }
    }

    private fun inBackground(result: MethodChannel.Result, on: Executor = Executor { Thread(it).start() }, work: () -> Any?) {
        on.execute {
            // Work without an answer returns Unit, which can't be sent to the screen and would end the app.
            val value = runCatching(work).getOrNull().takeIf { it != Unit }
            runOnUiThread { result.success(value) }
        }
    }

    /** Returns false when no app on this phone can show the file. */
    fun open(uri: Uri): Boolean {
        if (uri.scheme != "content") return false
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, contentResolver.getType(uri))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
            )
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }

    private fun thumbnail(uri: Uri): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val size = Size(192, 192)
        // A file that this phone fetched from another one is known by its path.
        val path = uri.path?.takeIf { uri.scheme == null }?.let { File(uri.toString()) }
        val kind = path?.let { MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.extension.lowercase()) }
        val picture = when {
            uri.scheme == "content" -> contentResolver.loadThumbnail(uri, size, null)
            kind?.startsWith("video/") == true -> ThumbnailUtils.createVideoThumbnail(path, size, null)
            kind?.startsWith("image/") == true -> ThumbnailUtils.createImageThumbnail(path, size, null)
            else -> return null
        }
        return ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
    }

    private fun status(): Map<String, Any?> {
        val s = Receiver.server
        val disk = StatFs(Environment.getDataDirectory().path)
        @Suppress("DEPRECATION") val link = wifi.connectionInfo
        @Suppress("DEPRECATION") val joined = link?.ipAddress?.takeIf { it != 0 }
            ?.let { ip -> (0..3).joinToString(".") { (ip shr it * 8 and 0xff).toString() } }
        // With both a hotspot and another Wi-Fi, the hotspot is the direct way, so its address comes first.
        val hotspot = Addresses.hotspot(joined)?.let(Addresses::host)
        return mapOf(
            "error" to Receiver.error,
            "opened" to opened.also { opened = null },
            "hosts" to if (s == null) emptyList()
            else Addresses.list().map(Addresses::host).sortedBy { it != hotspot }.map { "http://$it:${s.port}" },
            "link" to s?.door?.link,
            "asking" to s?.door?.asking?.let { mapOf("code" to it.code, "device" to it.device, "wrong" to it.wrong) },
            "guest" to s?.door?.guest?.let {
                mapOf("device" to it.device, "app" to it.app, "hidden" to it.hidden, "silent" to (s.door.silence() > SILENT_MS))
            },
            "freeBytes" to disk.availableBytes,
            "totalBytes" to disk.totalBytes,
            // Zero or less when this phone is not joined to a Wi-Fi network, or is the hotspot itself.
            // Apps can't see which band their own hotspot uses.
            "frequency" to (link?.frequency?.takeIf { hotspot == null } ?: 0),
            "linkSpeed" to (link?.linkSpeed?.takeIf { hotspot == null } ?: 0),
            "changes" to Receiver.changes,
            "batch" to s?.batch,
            "transfers" to (s?.snapshots()?.map {
                val id = it["id"] as String
                it + mapOf("uri" to s.savedAt(id), "gone" to s.isGone(id))
            } ?: emptyList<Any>()),
            "shared" to (s?.sharedFiles()?.map { mapOf("id" to it.id, "name" to it.name, "size" to it.size, "uri" to Receiver.location(it.id)) }
                ?: emptyList<Any>()),
        )
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) return result.success(0)
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        @Suppress("DEPRECATION")
        try {
            startActivityForResult(intent, PICK_REQUEST)
        } catch (_: ActivityNotFoundException) {
            pendingPick = null
            result.error("files", "This phone has no app for choosing files.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == Guest.PICK_REQUEST) guest?.picked(resultCode, data)
        if (requestCode != PICK_REQUEST) return
        val result = pendingPick ?: return
        pendingPick = null
        val clip = data?.clipData
        val uris = when {
            resultCode != RESULT_OK -> emptyList()
            clip != null -> (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }
        // Reading details can be slow for files kept in the cloud, so it is done off the main thread.
        Thread {
            val files = LinkedHashMap<Uri, SharedFile>()
            for (uri in uris) runCatching { describe(uri) }.getOrNull()?.let { files[uri] = it }
            Receiver.share(applicationContext, files)
            runOnUiThread { result.success(uris.size - files.size) }
        }.start()
    }

    private fun describe(uri: Uri): SharedFile? {
        var name = "file"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        val size = contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: return null
        if (size < 0) return null
        val id = "%08x%x".format(uri.toString().hashCode(), size)
        // This can be read long after the screen is gone, so it must not hold on to the screen.
        val resolver = applicationContext.contentResolver
        return SharedFile(id, name, size, contentResolver.getType(uri) ?: "application/octet-stream") {
            val descriptor = resolver.openFileDescriptor(uri, "r") ?: error("Cannot open $name")
            object : FileInputStream(descriptor.fileDescriptor) {
                override fun close() {
                    super.close()
                    descriptor.close()
                }
            }
        }
    }

    private companion object {
        const val PICK_REQUEST = 1

        /** Reading pictures is slow, and a list can ask for many. More at once would only slow down a transfer. */
        val pictures: Executor = Executors.newFixedThreadPool(3)
        const val SILENT_MS = 8000
        const val PERMISSION_REQUEST = 2
    }
}
