package app.grindset

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/** Keeps the single Dart collector and durable SQLite journal alive after UI close. */
class TrackingService : Service() {
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private val permissionCheck = object : Runnable {
        override fun run() {
            if (!TrackingRuntime.enabled(this@TrackingService)) {
                stopSelf()
                return
            }
            val issue = TrackingRuntime.permissionError(this@TrackingService)
            if (issue != null) {
                TrackingRuntime.suspendCollection(this@TrackingService, issue)
                stopSelf()
                return
            }
            handler.postDelayed(this, 1_000L)
        }
    }

    private val startEngine = Runnable {
        if (foreground === this && TrackingRuntime.enabled(this)) {
            TrackingRuntime.engine(this)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        if (foreground === this) {
            foreground = null
            isForeground = false
        }
        handler.removeCallbacks(permissionCheck)
        handler.removeCallbacks(startEngine)
        // A service that already took this one's place may still need it.
        if (!isForeground) TrackingRuntime.letSleep()
        TrackingRuntime.destroyEngineIfIdle(this)
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Background activity tracking", NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun startInForeground(): Boolean {
        ensureChannel()
        val notification = notification()
        return try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else startForeground(NOTIFICATION_ID, notification)
            true
        } catch (error: Exception) {
            TrackingRuntime.suspendCollection(this, "Background tracking could not start: ${error.message}")
            false
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val study = intent?.action
        if ((study == STUDY_START || study == STUDY_END) && foreground === this) {
            TrackingRuntime.studyRequested(study == STUDY_START, intent?.getStringExtra(EXTRA_SOURCE))
            return START_STICKY
        }
        val expectsForeground = Build.VERSION.SDK_INT >= 26 &&
            intent?.getBooleanExtra(EXTRA_FOREGROUND, false) == true &&
            foreground == null
        if (intent?.action == STOP || !TrackingRuntime.enabled(this)) {
            if (expectsForeground) startInForeground()
            TrackingRuntime.stop(this)
            stopSelf()
            return START_NOT_STICKY
        }
        ensureChannel()
        val issue = TrackingRuntime.permissionError(this)
        if (issue != null) {
            if (expectsForeground) startInForeground()
            TrackingRuntime.suspendCollection(this, issue)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!startInForeground()) {
            stopSelf()
            return START_NOT_STICKY
        }
        foreground = this
        isForeground = true
        TrackingRuntime.beginCollection(this)
        handler.removeCallbacks(permissionCheck)
        handler.postDelayed(permissionCheck, 1_000L)
        // Post after startForeground: engine startup must not delay the service deadline.
        handler.removeCallbacks(startEngine)
        handler.post(startEngine)
        return START_STICKY
    }

    private fun notification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(this, 0, openIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1, Intent(this, TrackingService::class.java).setAction(STOP), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder.setSmallIcon(android.R.drawable.ic_lock_idle_lock)
            .setContentTitle(earnedTitle ?: "Grindset activity tracking")
            .setContentText(
                if (earnedTitle == null) "Foreground app time is saved on this device."
                else "Grindset is tracking foreground app time on this device.",
            )
            .setContentIntent(open).setOngoing(true).setShowWhen(false)
            .apply {
                val (label, source, start) = studyAction ?: return@apply
                val studyIntent = Intent(this@TrackingService, TrackingService::class.java)
                    .setAction(if (start) STUDY_START else STUDY_END)
                    .putExtra(EXTRA_SOURCE, source)
                val study = PendingIntent.getService(
                    this@TrackingService, if (start) 2 else 3, studyIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                addAction(Notification.Action.Builder(android.R.drawable.ic_menu_edit, label, study).build())
            }
            .addAction(Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel, "Stop tracking", stop).build())
            .build()
    }

    companion object {
        const val CHANNEL = "grindset_tracking"
        const val EXTRA_FOREGROUND = "app.grindset.FOREGROUND"
        private const val NOTIFICATION_ID = 4301
        private const val STOP = "app.grindset.STOP_TRACKING"
        private const val STUDY_START = "app.grindset.STUDY_START"
        private const val STUDY_END = "app.grindset.STUDY_END"
        private const val EXTRA_SOURCE = "app.grindset.SOURCE"

        // Main thread only, like the service's callbacks and the method channel.
        private var earnedTitle: String? = null
        private var studyAction: Triple<String, String?, Boolean>? = null
        private var foreground: TrackingService? = null

        @Volatile
        var isForeground = false
            private set

        fun halt(context: Context) {
            // Android removes the notification before onDestroy runs; a title
            // sent in between would post it again with no service behind it.
            foreground = null
            isForeground = false
            context.stopService(Intent(context, TrackingService::class.java))
        }

        /** The study button: its label, the source it starts for, and whether it starts or ends; null hides it. */
        fun showStudy(label: String?, source: String?, start: Boolean) {
            studyAction = label?.let { Triple(it, source, start) }
            val service = foreground ?: return
            (service.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, service.notification())
        }

        /** The earned minutes as the notification's title; null for its own. */
        fun showEarned(title: String?) {
            earnedTitle = title
            // Only a running service has a notification to change.
            val service = foreground ?: return
            (service.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, service.notification())
        }
    }
}

class TrackingBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            TrackingRuntime.maybeStart(context)
        }
    }
}
