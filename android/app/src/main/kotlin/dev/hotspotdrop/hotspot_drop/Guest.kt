package dev.hotspotdrop.hotspot_drop

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/** What Android does for the Flutter side while this phone joins another one: scan, choose, read and open. */
class Guest(private val activity: MainActivity, messenger: BinaryMessenger) {
    private val app = activity.applicationContext
    private val reading = ConcurrentHashMap<Int, FileInputStream>()
    private val lastId = AtomicInteger()
    private var picking: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "hotspot_drop/guest").setMethodCallHandler(::onCall)
        // Several pieces are read at once, and none of them on the thread that draws.
        val queue = messenger.makeBackgroundTaskQueue(BinaryMessenger.TaskQueueOptions().setIsSerial(false))
        MethodChannel(messenger, "hotspot_drop/files", StandardMethodCodec.INSTANCE, queue).setMethodCallHandler(::onFile)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "folder" -> result.success(folder().path)
            "prepare" -> {
                // Fetched before anyone taps, because a hotspot may have no internet.
                fetchScanner { problem -> if (problem != null) Log.w(TAG, "The scanner isn't here yet", problem) }
                result.success(null)
            }
            "scan" -> scan(result)
            "pick" -> pick(result)
            "open" -> open(call.arguments as String, result)
            "openFolder" -> {
                activity.openDownloads()
                result.success(null)
            }
            "awake" -> {
                DropService.guestMoving = call.arguments == true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Android 10 alone lets no app write into Downloads by path, so there the app keeps its own folder. */
    private fun folder(): File {
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val own = if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) app.getExternalFilesDir(null) else null
        return File(own ?: downloads, DownloadsStorage.FOLDER)
    }

    private fun scan(result: MethodChannel.Result) {
        fetchScanner { problem ->
            if (problem != null) return@fetchScanner noScan(problem, result)
            try {
                scanner().startScan()
                    .addOnSuccessListener { result.success(it.rawValue) }
                    .addOnCanceledListener { result.success(null) }
                    .addOnFailureListener { noScan(it, result) }
            } catch (e: Exception) {
                noScan(e, result)
            }
        }
    }

    private fun scanner() = GmsBarcodeScanning.getClient(
        activity,
        GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).enableAutoZoom().build(),
    )

    /**
     * Has Google Play services fetch its scanner, which it does by itself only for apps from the Play Store.
     * Calls [then] once on the main thread, with null when the scanner is there.
     */
    private fun fetchScanner(then: (Exception?) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var listener: InstallStatusListener? = null
        var ended = false
        fun end(problem: Exception?) {
            if (ended) return
            ended = true
            main.removeCallbacksAndMessages(null)
            listener?.let { runCatching { ModuleInstall.getClient(app).unregisterListener(it) } }
            then(problem)
        }
        try {
            val modules = ModuleInstall.getClient(app)
            listener = InstallStatusListener {
                when (it.installState) {
                    InstallState.STATE_COMPLETED -> end(null)
                    InstallState.STATE_FAILED, InstallState.STATE_CANCELED -> end(notReady("state ${it.installState}, error ${it.errorCode}"))
                }
            }
            // Without internet it would wait for good.
            main.postDelayed({ end(notReady("took too long")) }, FETCH_MS)
            modules.installModules(ModuleInstallRequest.newBuilder().addApi(scanner()).setListener(listener).build())
                .addOnSuccessListener { if (it.areModulesAlreadyInstalled()) end(null) }
                .addOnFailureListener { end(notReady("${it.message}")) }
        } catch (e: Exception) {
            end(e)
        }
    }

    private fun notReady(why: String) = MlKitException("Fetching the scanner: $why", MlKitException.UNAVAILABLE)

    /** The scanner belongs to Google Play services, which may still have to fetch it, or may be missing. */
    private fun noScan(e: Exception, result: MethodChannel.Result) {
        val code = (e as? MlKitException)?.errorCode
        Log.w(TAG, "The scanner failed, code $code", e)
        val words = when (code) {
            MlKitException.CODE_SCANNER_CANCELLED, MlKitException.CODE_SCANNER_TASK_IN_PROGRESS -> return result.success(null)
            MlKitException.CODE_SCANNER_CAMERA_PERMISSION_NOT_GRANTED ->
                "The scanner may not use the camera. Choose the phone in the list, or type its address."
            MlKitException.UNAVAILABLE, MlKitException.CODE_SCANNER_UNAVAILABLE, MlKitException.NETWORK_ISSUE ->
                "The scanner isn't ready yet. Google Play downloads it once, over the internet. " +
                    "Try again in a minute, or scan the code with the camera app."
            else -> "The scanner doesn't work on this phone. Scan the code with the camera app, which then opens Hotspot Drop."
        }
        result.error("camera", words, null)
    }

    private fun pick(result: MethodChannel.Result) {
        if (picking != null) return result.success(null)
        picking = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        @Suppress("DEPRECATION")
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (_: ActivityNotFoundException) {
            picking = null
            result.error("files", "This phone has no app for choosing files.", null)
        }
    }

    /** Answers with the chosen files, and with null for each one that can't be read. */
    fun picked(resultCode: Int, data: Intent?) {
        val result = picking ?: return
        picking = null
        val clip = data?.clipData
        val uris = when {
            resultCode != Activity.RESULT_OK -> emptyList()
            clip != null -> (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }
        // Slow for files kept in the cloud, so not on the main thread.
        Thread {
            val files = uris.map { runCatching { describe(it) }.getOrNull() }
            activity.runOnUiThread { result.success(files) }
        }.start()
    }

    private fun describe(uri: Uri): Map<String, Any>? {
        var name = "file"
        app.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        val size = app.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: return null
        return if (size < 0) null else mapOf("uri" to uri.toString(), "name" to name, "size" to size)
    }

    private fun open(path: String, result: MethodChannel.Result) {
        if (path.startsWith("content:")) return result.success(activity.open(Uri.parse(path)))
        // Other apps may only open a file by the address that Android gives it.
        MediaScannerConnection.scanFile(app, arrayOf(path), null) { _, uri ->
            activity.runOnUiThread { result.success(uri != null && activity.open(uri)) }
        }
    }

    private fun onFile(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> {
                    val file = app.contentResolver.openAssetFileDescriptor(Uri.parse(call.arguments as String), "r")
                        ?: throw IOException("Gone")
                    val id = lastId.incrementAndGet()
                    reading[id] = file.createInputStream()
                    result.success(id)
                }
                "read" -> {
                    val (id, from, length) = (call.arguments as List<*>).map { (it as Number).toLong() }
                    val channel = reading[id.toInt()]?.channel ?: throw IOException("Closed")
                    val part = ByteBuffer.allocate(length.toInt())
                    while (part.hasRemaining() && channel.read(part, from + part.position()) >= 0) Unit
                    result.success(if (part.hasRemaining()) part.array().copyOf(part.position()) else part.array())
                }
                "close" -> {
                    reading.remove((call.arguments as Number).toInt())?.close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: IOException) {
            result.error("file", e.message, null)
        } catch (e: SecurityException) {
            result.error("file", e.message, null)
        }
    }

    companion object {
        const val PICK_REQUEST = 3
        private const val TAG = "HotspotDrop"
        private const val FETCH_MS = 45_000L
    }
}
