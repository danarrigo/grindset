package app.grindset

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/** One engine owns SQLite and authentication, with or without a Flutter activity. */
object TrackingRuntime {
    const val NOTIFICATION_PERMISSION_REQUEST = 4301
    private var cachedEngine: FlutterEngine? = null
    private var activity = WeakReference<Activity>(null)
    private var channel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val metadataExecutor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var stoppingEngine = false
    private val awake = AwakeHold()
    @Volatile private var cachedInstantAvailable: Boolean? = null

    val hasEngine: Boolean get() = cachedEngine != null

    fun engine(context: Context, shellArgs: Array<String>? = null): FlutterEngine {
        cachedEngine?.let { return it }
        val app = context.applicationContext
        val engine = FlutterEngine(app, shellArgs)
        cachedEngine = engine
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "app.grindset/usage").also {
            it.setMethodCallHandler { call, result -> handle(app, call, result) }
        }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return engine
    }

    fun attach(host: Activity) {
        activity = WeakReference(host)
    }

    fun destroyEngineIfIdle(context: Context) {
        if (stoppingEngine) return
        if ((!enabled(context) || !TrackingService.isForeground) && activity.get() == null) {
            letSleep()
            cachedEngine?.destroy()
            cachedEngine = null
            channel = null
        }
    }

    fun detach(host: Activity) {
        if (activity.get() === host) activity.clear()
        // A foreground service, not an invisible activity, owns background work.
        destroyEngineIfIdle(host)
    }

    private fun preferences(context: Context) =
        RuntimePreferences.get(context)

    fun enabled(context: Context): Boolean = preferences(context).getBoolean("enabled", false)

    fun setError(context: Context, error: String?) {
        preferences(context).edit().putString("error", error).apply()
    }

    fun serviceRunning(context: Context): Boolean = TrackingService.isForeground

    fun permissionError(context: Context): String? {
        val manager by lazy { context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager }
        return permissionIssue(
            usageAccess = UsageReader.hasAccess(context),
            notificationsAllowed = {
                !(Build.VERSION.SDK_INT >= 33 &&
                    context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) &&
                    manager.areNotificationsEnabled()
            },
            channelBlocked = {
                Build.VERSION.SDK_INT >= 26 &&
                    manager.getNotificationChannel(TrackingService.CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE
            },
        )
    }

    fun beginCollection(context: Context) {
        val prefs = preferences(context)
        val now = System.currentTimeMillis()
        val edit = prefs.edit().remove("error")
        if (!prefs.contains("enabled_since")) {
            edit.putLong("enabled_since", now)
                .putLong("collection_generation", prefs.getLong("collection_generation", 0L) + 1L)
        } else if (prefs.getLong("enabled_since", 0L) > now) {
            edit.putLong("enabled_since", now)
        }
        edit.apply()
    }

    fun suspendCollection(context: Context, error: String) {
        val prefs = preferences(context)
        // Keep the opt-in, but never backfill a permission-disabled window.
        prefs.edit().remove("enabled_since").putString("error", error)
            .putLong("collection_generation", prefs.getLong("collection_generation", 0L) + 1L).apply()
        letSleep()
        AppBlocker.hideBlock(context)
        TrackingService.halt(context)
        destroyEngineIfIdle(context)
    }

    private fun requestNotifications(context: Context, reviewSettings: Boolean) {
        val host = activity.get() ?: return
        val prefs = preferences(context)
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean("notification_asked", false)) {
            prefs.edit().putBoolean("notification_asked", true).apply()
            host.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION_REQUEST)
        } else if (reviewSettings) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val intent = if (Build.VERSION.SDK_INT >= 26 &&
                manager.getNotificationChannel(TrackingService.CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) {
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, TrackingService.CHANNEL)
            } else if (Build.VERSION.SDK_INT >= 26) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            } else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = android.net.Uri.parse("package:${context.packageName}")
            }
            host.startActivity(intent)
        }
    }

    fun maybeStart(context: Context, askNotifications: Boolean = false) {
        if (!enabled(context)) return
        val issue = permissionError(context)
        if (issue != null) {
            suspendCollection(context, issue)
            if (askNotifications && UsageReader.hasAccess(context)) requestNotifications(context, reviewSettings = false)
            return
        }
        if (serviceRunning(context)) return
        try {
            val intent = Intent(context, TrackingService::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                intent.putExtra(TrackingService.EXTRA_FOREGROUND, true)
                context.startForegroundService(intent)
            } else context.startService(intent)
            setError(context, null)
        } catch (error: Exception) {
            suspendCollection(context, "Background tracking could not start: ${error.message}")
        }
    }

    fun stop(context: Context) {
        val app = context.applicationContext
        val prefs = preferences(app)
        prefs.edit().putBoolean("enabled", false).remove("error").remove("enabled_since")
            .putLong("collection_generation", prefs.getLong("collection_generation", 0L) + 1L).apply()
        letSleep()
        AppBlocker.hideBlock(app)
        TrackingService.halt(app)
        val activeChannel = channel
        if (activeChannel == null) {
            destroyEngineIfIdle(app)
            return
        }
        stoppingEngine = true
        val cleanup = Runnable {
            stoppingEngine = false
            destroyEngineIfIdle(app)
        }
        main.postDelayed(cleanup, 2_000L)
        activeChannel.invokeMethod(
            "trackingStopped",
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    main.removeCallbacks(cleanup)
                    stoppingEngine = false
                    destroyEngineIfIdle(app)
                }
                override fun error(code: String, message: String?, details: Any?) {
                    main.removeCallbacks(cleanup)
                    stoppingEngine = false
                    destroyEngineIfIdle(app)
                }
                override fun notImplemented() {
                    main.removeCallbacks(cleanup)
                    stoppingEngine = false
                    destroyEngineIfIdle(app)
                }
            },
        )
    }

    private fun status(context: Context) = mapOf(
        "enabled" to enabled(context),
        "running" to serviceRunning(context),
        "hasUsageAccess" to UsageReader.hasAccess(context),
        "blockingEnabled" to AppBlocker.permitted(context),
        "instantAvailable" to instantBlocking(context, enabledOnly = false),
        "instantEnabled" to instantBlocking(context, enabledOnly = true),
        "error" to preferences(context).getString("error", null),
    )

    /**
     * Whether this build has the Play Store edition's instant blocking service,
     * and whether Android is actually running it.
     */
    private fun instantBlocking(context: Context, enabledOnly: Boolean): Boolean {
        // Only the service knows: AccessibilityManager's enabled list is cached
        // per process, and the Accessibility setting can list the service while
        // Android runs nothing (seen on a vivo phone after a reinstall).
        if (enabledOnly) return AppBlocker.instantConnected
        cachedInstantAvailable?.let { return it }
        val manager = context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        return manager.installedAccessibilityServiceList
            .any { it.resolveInfo.serviceInfo.packageName == context.packageName }
            .also { cachedInstantAvailable = it }
    }

    private val recheck = Runnable { channel?.invokeMethod("foregroundChanged", null) }

    /**
     * Another app came to the front (Play Store edition). Check rules now, and
     * again shortly after, because Android can record the switch in usage
     * history a moment after the window appears.
     */
    fun foregroundChanged() {
        main.post {
            main.removeCallbacks(recheck)
            channel?.invokeMethod("foregroundChanged", null)
            main.postDelayed(recheck, 250L)
            main.postDelayed(recheck, 700L)
        }
    }

    private fun keepAwake(context: Context, millis: Long) = awake.keep(millis) {
        val lock = context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "grindset:lock-in")
            .apply { setReferenceCounted(false) }
        object : AwakeLock {
            override fun acquire(millis: Long) = lock.acquire(millis)
            override fun release() {
                if (lock.isHeld) lock.release()
            }
        }
    }

    /** Lets the phone sleep again: nothing that asked to keep it awake runs any more. */
    fun letSleep() = awake.letGo()

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "saveExport" -> ExportFile.save(context, activity.get(),
                    checkNotNull(call.argument<String>("path")), checkNotNull(call.argument<String>("name")), result)
                "hasUsageAccess" -> result.success(UsageReader.hasAccess(context))
                "launchHandled" -> {
                    activity.get()?.let { forgetLaunch(it) }
                    result.success(null)
                }
                "initializeTracking" -> {
                    val prefs = preferences(context)
                    // A stop from the notification is authoritative, even if Dart was killed.
                    if (!prefs.contains("enabled")) {
                        prefs.edit().putBoolean("enabled", call.argument<Boolean>("enabled") == true).apply()
                    }
                    maybeStart(context, askNotifications = true)
                    result.success(status(context))
                }
                "setTrackingEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    if (enabled) {
                        preferences(context).edit().putBoolean("enabled", true).apply()
                        maybeStart(context)
                        if (permissionError(context) != null && UsageReader.hasAccess(context)) {
                            requestNotifications(context, reviewSettings = true)
                        }
                    } else stop(context)
                    result.success(status(context))
                }
                "trackingStatus" -> result.success(status(context))
                "requestUsageAccess" -> {
                    val host = checkNotNull(activity.get()) { "Open Grindset to review permissions." }
                    val scoped = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
                        data = android.net.Uri.parse("package:${context.packageName}")
                    }
                    try {
                        host.startActivity(scoped)
                    } catch (_: android.content.ActivityNotFoundException) {
                        host.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                    }
                    result.success(null)
                }
                "openInstantBlocking" -> {
                    val host = checkNotNull(activity.get()) { "Open Grindset to turn on instant blocking." }
                    host.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(null)
                }
                "requestBlockingAccess" -> {
                    val host = checkNotNull(activity.get()) { "Open Grindset to enable app blocking." }
                    val scoped = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION).apply {
                        data = android.net.Uri.parse("package:${context.packageName}")
                    }
                    try {
                        host.startActivity(scoped)
                    } catch (_: android.content.ActivityNotFoundException) {
                        host.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
                    }
                    result.success(null)
                }
                "keepAwake" -> {
                    keepAwake(context, checkNotNull(call.argument<Number>("ms")).toLong())
                    result.success(null)
                }
                "letSleep" -> {
                    letSleep()
                    result.success(null)
                }
                "setEarnedTitle" -> {
                    TrackingService.showEarned(call.argument<String>("title"))
                    result.success(null)
                }
                "setStudyAction" -> {
                    TrackingService.showStudy(
                        call.argument<String>("label"),
                        call.argument<String>("source"),
                        call.argument<Boolean>("start") == true,
                    )
                    result.success(null)
                }
                "installedApps" -> metadataExecutor.execute {
                    try {
                        // Apps with a home-screen icon, by name, for picking in Rules.
                        // Launchers, keyboards and Grindset itself are never blocked.
                        val pm = context.packageManager
                        val skip = AppBlocker.systemPackages(context)
                        val apps = pm.queryIntentActivities(
                            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0,
                        ).filter { it.activityInfo.packageName !in skip }
                            .associate { it.activityInfo.packageName to it.loadLabel(pm).toString() }
                        main.post { result.success(apps) }
                    } catch (error: Exception) {
                        main.post { result.error("ANDROID_RUNTIME_FAILED", error.message, null) }
                    }
                }
                "appDetails" -> {
                    val packages = checkNotNull(call.argument<List<String>>("packages"))
                    metadataExecutor.execute {
                        try {
                            val details = packages.associateWith { AppDetails.load(context, it) }.filterValues { it != null }
                            main.post { result.success(details) }
                        } catch (error: Exception) {
                            main.post { result.error("ANDROID_RUNTIME_FAILED", error.message, null) }
                        }
                    }
                }
                "foregroundSource" -> {
                    val asked = SystemClock.elapsedRealtime()
                    executor.execute {
                        val detected = try { AppBlocker.detectAll(context) } catch (_: Exception) { emptyList() }
                        main.post {
                            val sources = if (asked < AppBlocker.leftAt) emptyList() else detected
                            AppBlocker.applyDetected(context, sources)
                            result.success(sources.firstOrNull())
                        }
                    }
                }
                "foregroundSources" -> {
                    val asked = SystemClock.elapsedRealtime()
                    executor.execute {
                        val detected = try { AppBlocker.detectAll(context) } catch (_: Exception) { emptyList() }
                        main.post {
                            val sources = if (asked < AppBlocker.leftAt) emptyList() else detected
                            AppBlocker.applyDetected(context, sources)
                            result.success(sources)
                        }
                    }
                }
                "showBlock" -> {
                    AppBlocker.showBlock(
                        context, checkNotNull(call.argument<String>("source")),
                        call.argument<String>("message") ?: "An activity rule is active.",
                        askAi = call.argument<Boolean>("askAi") == true,
                        name = call.argument<String>("name"),
                        label = call.argument<String>("label"),
                        from = blockTime(call.argument<Number>("from")),
                        until = blockTime(call.argument<Number>("until")),
                    )
                    result.success(null)
                }
                "openApp" -> {
                    val pkg = checkNotNull(call.argument<String>("package"))
                    val launch = checkNotNull(context.packageManager.getLaunchIntentForPackage(pkg)) { "This app can't be opened." }
                    context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "hideBlock" -> {
                    AppBlocker.hideBlock(context)
                    result.success(null)
                }
                "forgetBlocked" -> {
                    AppBlocker.forgetBlocked(context)
                    result.success(null)
                }
                "readUsage" -> {
                    val (from, until) = usageRange(call.argument<Number>("from"), call.argument<Number>("until"))
                    check(enabled(context) && serviceRunning(context)) { "Background tracking must be running." }
                    permissionError(context)?.let {
                        suspendCollection(context, it)
                        throw IllegalStateException(it)
                    }
                    val prefs = preferences(context)
                    check(prefs.contains("enabled_since")) { "Background tracking has not started." }
                    val now = System.currentTimeMillis()
                    val rawSince = prefs.getLong("enabled_since", 0L)
                    val since = if (rawSince > now) {
                        prefs.edit().putLong("enabled_since", now).apply()
                        now
                    } else rawSince
                    val generation = prefs.getLong("collection_generation", 0L)
                    executor.execute {
                        try {
                            val records = UsageReader.read(context, maxOf(from, since), until, since)
                            main.post {
                                val issue = permissionError(context)
                                if (issue != null) suspendCollection(context, issue)
                                if (readInterrupted(issue, { enabled(context) }, { serviceRunning(context) },
                                        generation, { prefs.getLong("collection_generation", 0L) })) {
                                    result.error("TRACKING_INTERRUPTED", "Tracking stopped or its permissions changed during the read.", null)
                                } else result.success(records)
                            }
                        } catch (error: Exception) {
                            main.post { result.error("USAGE_READ_FAILED", error.message, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("ANDROID_RUNTIME_FAILED", error.message, null)
        }
    }

    /** The block screen of [source] asked Grindset to ask an AI for time. */
    fun passRequested(source: String) {
        channel?.invokeMethod("passRequested", source)
    }

    /** The notification's study button: start a study period for [source], or end the running one. */
    fun studyRequested(start: Boolean, source: String?) {
        channel?.invokeMethod("studyRequested", mapOf("start" to start, "source" to source))
    }

    /** Dart asked for this screen's launch details at startup, long ago; it asks again now. */
    fun activityCreated() {
        channel?.invokeMethod("activityCreated", null)
    }

    /** The press that opened [host] was acted on, or belongs to an earlier life of it. */
    fun forgetLaunch(host: Activity) {
        host.intent = Intent(host.intent).setAction(Intent.ACTION_MAIN)
    }

    fun dismissRequested() {
        channel?.invokeMethod("dismissRequested", null)
    }
}

internal enum class LaunchStep { NONE, ANNOUNCE, FORGET }

/**
 * A recreated screen keeps the intent of its first life, whose press was
 * already handled. A new screen on an engine that already ran must tell Dart,
 * which asked for launch details only once, at startup.
 */
internal fun launchStep(restored: Boolean, engineWasRunning: Boolean): LaunchStep = when {
    restored -> LaunchStep.FORGET
    engineWasRunning -> LaunchStep.ANNOUNCE
    else -> LaunchStep.NONE
}

internal interface AwakeLock {
    fun acquire(millis: Long)
    fun release()
}

/** Holds one lock at most: asking again only moves its limit. Main thread only. */
internal class AwakeHold {
    private var lock: AwakeLock? = null

    fun keep(millis: Long, create: () -> AwakeLock) {
        require(millis > 0L) { "Choose how long to stay awake." }
        val held = lock ?: create().also { lock = it }
        held.acquire(millis)
    }

    fun letGo() {
        lock?.release()
        lock = null
    }
}

internal fun permissionIssue(usageAccess: Boolean, notificationsAllowed: () -> Boolean, channelBlocked: () -> Boolean): String? =
    when {
        !usageAccess -> "Usage Access is required for background tracking."
        !notificationsAllowed() -> "Allow notifications so background tracking stays visible."
        channelBlocked() -> "Allow the background activity tracking notification channel."
        else -> null
    }

internal fun currentSource(asked: Long, leftAt: Long, detected: String?): String? =
    if (asked < leftAt) null else detected

internal fun blockTime(value: Number?): Long = value?.toLong() ?: -1L

internal fun usageRange(from: Number?, until: Number?): Pair<Long, Long> {
    val start = from?.toLong()
    val end = until?.toLong()
    require(start != null && end != null && start < end) { "Choose a positive usage range." }
    return start to end
}

internal fun readInterrupted(
    issue: String?, enabled: () -> Boolean, running: () -> Boolean, generation: Long, currentGeneration: () -> Long,
): Boolean = issue != null || !enabled() || !running() || generation != currentGeneration()
