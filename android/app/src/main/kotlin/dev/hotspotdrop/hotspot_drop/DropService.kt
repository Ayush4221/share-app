package dev.hotspotdrop.hotspot_drop

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock

/**
 * Keeps transfers going while another app is open or the screen is off. Android requires a
 * notification for this. It stops by itself after [IDLE_MS] in the background without a transfer.
 */
class DropService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var wifiLocks = emptyList<WifiManager.WifiLock>()
    private var multicast: WifiManager.MulticastLock? = null
    private lateinit var awake: PowerManager.WakeLock
    private var busyAt = 0L
    private var shown = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        busyAt = SystemClock.elapsedRealtime()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications().createNotificationChannel(
                NotificationChannel(CHANNEL, "Transfers", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val first = notification("Not connected", "Open the app to connect a device", null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTE, first, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTE, first)
        }
        Receiver.start(this)

        // Both stop Android from slowing Wi-Fi down. Low latency only counts while the app is on
        // screen, so the older mode covers the background.
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        @Suppress("DEPRECATION")
        val modes = listOfNotNull(
            WifiManager.WIFI_MODE_FULL_HIGH_PERF,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else null,
        )
        wifiLocks = modes.map { wifi.createWifiLock(it, "hotspot-drop-$it").apply { acquire() } }
        // Without this, some phones don't hear other devices looking for them.
        multicast = wifi.createMulticastLock("hotspot-drop").apply { acquire() }
        awake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hotspotdrop:transfer")
            .apply { setReferenceCounted(false) }
        handler.post(::watch)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) stopSelf()
        return START_NOT_STICKY
    }

    /** Swiping the app away ends it, unless a transfer is running. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        guestMoving = false
        if (current() == null) stopSelf()
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        wifiLocks.filter { it.isHeld }.forEach { it.release() }
        if (awake.isHeld) awake.release()
        multicast?.takeIf { it.isHeld }?.release()
        Receiver.stop(this)
        super.onDestroy()
    }

    private fun current(): Map<String, Any>? = Receiver.server?.snapshots()?.lastOrNull { it["state"] == "active" }

    private fun watch() {
        Receiver.tidy(this)
        val now = SystemClock.elapsedRealtime()
        val file = current()
        if (file != null || guestMoving || screenVisible) busyAt = now
        if (now - busyAt > IDLE_MS) return stopSelf()
        // Renewed while files move, and for a minute after, so that a short pause can recover.
        if (file != null || guestMoving) awake.acquire(60_000)

        val last = file ?: Receiver.server?.snapshots()?.lastOrNull()
        val door = Receiver.server?.door
        val asking = door?.asking
        val guest = door?.guest
        if (guestMoving) {
            show("Files are moving", "To or from the phone you joined", null)
        } else if (asking != null) {
            show("${asking.device ?: "A device"} wants to connect", "Open the app to see the number to type there", null)
        } else if (guest == null) {
            show("Not connected", "Open the app to connect a device", null)
        } else if (last == null) {
            show("Connected to ${guest.device ?: "a device"}", "Ready for files", null)
        } else {
            val incoming = last["incoming"] as Boolean
            val percent = (last["bytes"] as Long) * 100 / maxOf(1, last["size"] as Long)
            when (last["state"]) {
                "done" -> show(if (incoming) "Received" else "Sent", last["name"] as String, null)
                "active" -> show(
                    if (incoming) "Receiving" else "Sending",
                    "${last["name"]}, ${(last["mbps"] as Double).toInt()} MB/s", percent.toInt(),
                )
                else -> show("Paused at $percent%", "Open the page on the other device again", percent.toInt())
            }
        }
        handler.postDelayed(::watch, 1000)
    }

    private fun show(title: String, text: String, percent: Int?) {
        val key = "$title|$text|$percent"
        if (key == shown) return
        shown = key
        notifications().notify(NOTE, notification(title, text, percent))
    }

    private fun notification(title: String, text: String, percent: Int?): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, DropService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL)
        else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        if (percent != null) builder.setProgress(100, percent, false)
        @Suppress("DEPRECATION")
        return builder.setSmallIcon(R.drawable.ic_notify).setContentTitle(title).setContentText(text)
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(0, "Stop", stop).build()).build()
    }

    private fun notifications() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    companion object {
        private const val CHANNEL = "transfers"
        private const val NOTE = 1
        private const val STOP = "stop"
        private const val IDLE_MS = 5 * 60 * 1000L

        @Volatile var running = false
            private set
        @Volatile var screenVisible = false

        /** This phone has joined another one, and files are moving. */
        @Volatile var guestMoving = false

        /** Must be called while the app is on screen. Android refuses it from the background. */
        fun start(context: Context) {
            if (running) return
            val intent = Intent(context, DropService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
            else context.startService(intent)
        }
    }
}
