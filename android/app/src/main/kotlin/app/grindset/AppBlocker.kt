package app.grindset

import android.app.KeyguardManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * Identifies the foreground app from Usage Access activity events and covers a
 * restricted app with a "Display over other apps" window. Package identifiers
 * only; never screen contents. [detect] runs on a background thread; everything
 * that touches the overlay runs on the main thread.
 */
object AppBlocker {
    private val stateLock = Any()
    private val blockLock = Any()
    private var overlay: View? = null

    /** What [overlay] says, to replace it once the reason for the block changes. */
    private var overlayText: BlockText? = null
    private var blocked: String? = null
    private var foreground: String? = null
    private var scannedUntil = 0L

    /**
     * Resumed activities ("package/class" to package), oldest first. Opening
     * Recents resumes the launcher without pausing the app underneath; picking
     * that app again only pauses the launcher.
     */
    private var resumed = ResumedActivities()

    /** The same without the last [OVERLAP_MS], which the next scan reads again. */
    private val settled = ResumedActivities()
    @Volatile private var lastSources: Set<String> = emptySet()
    @Volatile private var system: Pair<Long, Set<String>>? = null
    private var blockedSince = 0L

    /** [blockedSince] by elapsedRealtime, which changing the clock does not move. */
    private var blockedSinceMono = 0L
    private var notedAtMono = 0L
    private var notedAtWall = 0L

    /** Set by the Play Store edition's instant blocking service while Android runs it. */
    @Volatile var instantConnected = false

    /**
     * The app whose block screen last closed, and when. Apps leaving the
     * front can still send a window event (YouTube does); until usage history
     * shows the app opened again, instant blocking ignores its events.
     */
    private var closed: Pair<String, Long>? = null

    /** When the user last left a blocked app with "Go home" (elapsedRealtime). */
    @Volatile var leftAt = 0L
        private set
    private const val PERIODS = "blocked_periods"
    private const val ACTIVE_BLOCK = "active_block"
    internal const val ACTIVE_BLOCK_REFRESH_MS = 30_000L
    private const val KEEP_MS = 3 * 86_400_000L
    private const val NOTE_LEADS_MS = 2_000L
    private const val OVERLAP_MS = 5_000L
    internal const val EVENT_ACTIVITY_DESTROYED = 24
    private val protectedPackages = setOf(
        "com.android.settings", "com.android.systemui", "com.android.permissioncontroller",
        "com.google.android.permissioncontroller", "com.android.packageinstaller",
        "com.google.android.packageinstaller",
    ) + CARD_SCREENS

    internal fun activityKey(event: UsageEvents.Event): String =
        "${event.packageName}/${event.className}"

    /**
     * Android's own surfaces: never restricted and never reported as app usage.
     * Includes every installed launcher, not only the current default.
     */
    fun systemPackages(context: Context): Set<String> {
        val now = SystemClock.elapsedRealtime()
        system?.let { (at, packages) -> if (now - at < 60_000L) return packages }
        val launchers = context.packageManager.queryIntentActivities(
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0,
        ).map { it.activityInfo.packageName }
        val inputs = (context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
            .enabledInputMethodList.map { it.packageName }
        return (protectedPackages + launchers + inputs + context.packageName).also { system = now to it }
    }

    private fun prefs(context: Context) =
        RuntimePreferences.get(context)

    private fun readStoredPeriodsLocked(context: Context): List<Triple<String, Long, Long>> =
        parseBlockedPeriods(prefs(context).getString(PERIODS, "") ?: "")

    private fun flushOrphanedBlockLocked(context: Context) {
        if (blocked != null) return
        val raw = prefs(context).getString(ACTIVE_BLOCK, null) ?: return
        orphanedPeriod(raw, System.currentTimeMillis())?.let { (pkg, start, end) ->
            recordPeriodLocked(context, pkg, start, end)
        }
        prefs(context).edit().remove(ACTIVE_BLOCK).apply()
    }

    internal fun activeBlockValue(pkg: String, start: Long, lastSeen: Long) = "$pkg,$start,$lastSeen"

    /**
     * The period a block screen that vanished with its process covered: from its
     * start to when it was last seen up. An old "pkg,start" value has no
     * last-seen time, so it counts for at most one refresh interval.
     */
    internal fun orphanedPeriod(raw: String, now: Long): Triple<String, Long, Long>? {
        val parts = raw.split(",")
        if (parts.size != 2 && parts.size != 3) return null
        val pkg = parts[0]
        val start = parts[1].toLongOrNull() ?: return null
        val lastSeen = if (parts.size == 3) {
            parts[2].toLongOrNull() ?: return null
        } else {
            start + ACTIVE_BLOCK_REFRESH_MS
        }
        val end = minOf(lastSeen, now)
        if (pkg.isEmpty() || start <= 0L || end <= start) return null
        return Triple(pkg, start, end)
    }

    /**
     * Periods when a restriction screen covered an app, as (package, start, end).
     * The covered app stays "resumed" to Android, so usage import subtracts these.
     */
    fun blockedPeriods(context: Context): List<Triple<String, Long, Long>> = synchronized(blockLock) {
        flushOrphanedBlockLocked(context)
        val now = System.currentTimeMillis()
        val stored = readStoredPeriodsLocked(context)
        val periods = pastPeriods(stored, now).toMutableList()
        // One from a wrong clock must not count once its time comes.
        if (periods.size < stored.size) prefs(context).edit().putString(PERIODS, encodeBlockedPeriods(periods)).apply()
        val pkg = blocked?.removePrefix("android:")
        if (pkg != null && blockedSince > 0L) {
            periods.addAll(openPeriods(pkg, blockedSince, blockedForLocked(), now))
        }
        periods
    }

    private fun blockedForLocked() = SystemClock.elapsedRealtime() - blockedSinceMono

    private fun recordPeriodLocked(context: Context, pkg: String, start: Long, end: Long) {
        if (end <= start) return
        val kept = pastPeriods(readStoredPeriodsLocked(context), System.currentTimeMillis())
        val all = withRecordedPeriod(kept, pkg, start, end, KEEP_MS)
        prefs(context).edit().putString(PERIODS, encodeBlockedPeriods(all)).apply()
    }

    fun permitted(context: Context): Boolean = Settings.canDrawOverlays(context)

    private fun windows(context: Context) =
        context.applicationContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    /** Applies new activity events since the last scan and returns the front app, if restrictable. */
    private fun scan(context: Context, system: Set<String>): List<String> {
        val now = System.currentTimeMillis()
        val from = synchronized(stateLock) {
            if (now < scannedUntil) {
                resumed.clear()
                settled.clear()
                scannedUntil = 0L
                notedAtMono = 0L
                notedAtWall = 0L
                closed = null
                foreground = null
            }
            if (scannedUntil == 0L) maxOf(0L, now - 86_400_000L) else maxOf(0L, scannedUntil - OVERLAP_MS)
        }
        val manager = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = manager.queryEvents(from, now)
        val batch = ArrayList<ActivityEvent>()
        if (events != null) {
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val type = event.eventType
                val relevant = type == UsageEvents.Event.ACTIVITY_RESUMED ||
                    type == UsageEvents.Event.ACTIVITY_PAUSED ||
                    type == UsageEvents.Event.DEVICE_SHUTDOWN ||
                    type == UsageEvents.Event.DEVICE_STARTUP ||
                    (Build.VERSION.SDK_INT >= 29 &&
                        (type == UsageEvents.Event.ACTIVITY_STOPPED || type == EVENT_ACTIVITY_DESTROYED))
                if (!relevant) continue
                val pkg = event.packageName
                if (pkg == null && type != UsageEvents.Event.DEVICE_SHUTDOWN && type != UsageEvents.Event.DEVICE_STARTUP) continue
                batch.add(ActivityEvent(type, if (pkg != null) activityKey(event) else "", pkg, event.timeStamp))
            }
        }
        val nowMono = SystemClock.elapsedRealtime()
        val covered = synchronized(blockLock) { blocked?.removePrefix("android:") }
        return synchronized(stateLock) {
            if (events != null) {
                resumed = settled.replay(batch, now - OVERLAP_MS)
                val changed = batch.lastOrNull { it.timestamp >= notedAtWall }?.timestamp ?: 0L
                val noteExpired = notedAtMono > 0L && nowMono - notedAtMono > NOTE_LEADS_MS
                if (changed > 0L || noteExpired || notedAtMono == 0L) {
                    notedAtMono = 0L
                    notedAtWall = 0L
                    foreground = resumed.packages.lastOrNull()
                    if (reopened(closed, foreground, changed, now, NOTE_LEADS_MS)) closed = null
                }
                scannedUntil = now
            }
            val noteLeading = notedAtMono > 0L && nowMono - notedAtMono <= NOTE_LEADS_MS
            if (noteLeading && (foreground == null || foreground == context.packageName)) {
                return@synchronized emptyList()
            }
            // Every app on screen is in front, as in split screen or
            // picture-in-picture, unless a just-noted window leads usage history.
            val onScreen = resumed.onScreen(now, covered)
            frontSources(foreground, if (noteLeading) besideNoted(foreground, onScreen) else onScreen, system)
        }
    }

    private val launchable = java.util.concurrent.ConcurrentHashMap<String, Boolean>()

    /**
     * An app's window came to the front (Play Store edition's instant
     * blocking). Usage history records the switch a moment later, so this
     * takes effect first. Only launchable apps and home screens count: the
     * notification shade, keyboards and dialogs keep the app behind them.
     */
    fun noteForeground(context: Context, pkg: String): Boolean {
        synchronized(stateLock) {
            if (closed?.first == pkg) return false
        }
        val counts = launchable.getOrPut(pkg) {
            context.packageManager.getLaunchIntentForPackage(pkg) != null ||
                pkg in systemPackages(context)
        }
        if (!counts) return false
        val ime = (context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
            .enabledInputMethodList.any { it.packageName == pkg }
        if (ime || pkg == "com.android.systemui") return false
        val nowMono = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        synchronized(stateLock) {
            if (closed?.first == pkg) return false
            closed = null
            notedAtMono = nowMono
            notedAtWall = nowWall
            foreground = pkg
        }
        return true
    }

    /** The restrictable apps in front, the front one first. Background thread only. */
    fun detectAll(context: Context): List<String> {
        if (!TrackingRuntime.enabled(context) || !permitted(context) || !UsageReader.hasAccess(context)) {
            synchronized(stateLock) {
                foreground = null
                scannedUntil = 0L
                notedAtMono = 0L
                notedAtWall = 0L
                closed = null
                resumed.clear()
                settled.clear()
            }
            return emptyList()
        }
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!power.isInteractive || keyguard.isKeyguardLocked) return emptyList()
        val system = systemPackages(context)
        return scan(context, system)
    }

    /** The restrictable foreground app, or null. Background thread only. */
    fun detect(context: Context): String? = detectAll(context).firstOrNull()

    /** Applies a [detectAll] result on the main thread. */
    fun applyDetected(context: Context, sources: List<String>) {
        val current = sources.toSet()
        lastSources = current
        val active = synchronized(blockLock) { blocked }
        if (active != null && active !in current) hideBlock(context)
    }

    /** Applies a [detect] result on the main thread. */
    fun applyDetected(context: Context, source: String?) {
        applyDetected(context, listOfNotNull(source))
    }

    /** Grindset itself is in front: no app can be restricted behind it. */
    fun enteredGrindset(context: Context) {
        val nowMono = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        synchronized(stateLock) {
            leftAt = nowMono
            notedAtMono = nowMono
            notedAtWall = nowWall
            foreground = context.packageName
        }
        lastSources = emptySet()
        hideBlock(context)
        TrackingRuntime.dismissRequested()
    }

    /**
     * Covers [target] with the block screen: "Not now, [name].", how far
     * through the block it is ([label], from [from] until [until], epoch
     * milliseconds; [from] is -1 for a daily limit, which ends at midnight),
     * and the way back. Without a span, [message] says why instead. With
     * [askAi], it also offers a few minutes.
     */
    fun showBlock(
        context: Context, target: String, message: String, askAi: Boolean = false,
        name: String? = null, label: String? = null, from: Long = -1L, until: Long = -1L,
    ) {
        require(target.startsWith("android:")) { "Only Android apps can be blocked here." }
        check(permitted(context)) { "Allow Grindset to display over other apps to block apps." }
        if (target !in lastSources) return
        val says = BlockText(message, askAi, name, label, from, until)
        val replaced = overlay.takeIf { synchronized(blockLock) { blocked == target } }
        if (replaced != null && overlayText == says) return
        if (replaced == null) hideBlock(context)
        val app = context.applicationContext
        val pkg = target.removePrefix("android:")
        val density = app.resources.displayMetrics.density
        fun dp(value: Number) = (value.toFloat() * density).toInt()
        val inter = try { Typeface.createFromAsset(app.assets, "flutter_assets/assets/fonts/Inter.ttf") } catch (_: Exception) { Typeface.DEFAULT }
        fun font(weight: Int) = if (Build.VERSION.SDK_INT >= 28) Typeface.create(inter, weight, false) else if (weight >= 600) Typeface.create(inter, Typeface.BOLD) else inter
        val ink = Color.rgb(245, 245, 247)
        val secondary = Color.rgb(177, 177, 183)
        val green = Color.rgb(48, 209, 88)
        val baseLeft = dp(24)
        val baseTop = dp(28)
        val baseRight = dp(24)
        val baseBottom = dp(20)
        val content = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(baseLeft, baseTop, baseRight, baseBottom)
            setBackgroundColor(Color.rgb(9, 9, 10))
            setOnApplyWindowInsetsListener { view, insets ->
                if (Build.VERSION.SDK_INT >= 30) {
                    val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                    view.setPadding(baseLeft + bars.left, baseTop + bars.top, baseRight + bars.right, baseBottom + bars.bottom)
                } else {
                    @Suppress("DEPRECATION")
                    view.setPadding(
                        baseLeft + insets.systemWindowInsetLeft,
                        baseTop + insets.systemWindowInsetTop,
                        baseRight + insets.systemWindowInsetRight,
                        baseBottom + insets.systemWindowInsetBottom,
                    )
                }
                insets
            }
        }
        fun space(weight: Float) = View(app).apply {
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, weight)
        }
        fun text(value: String, size: Float, color: Int, weight: Int = 400) = TextView(app).apply {
            text = value; textSize = size; setTextColor(color); typeface = font(weight)
        }
        // Grows with the screen; the column itself stays phone-width.
        val column = LinearLayout(app).apply { orientation = LinearLayout.VERTICAL }
        // Held sideways, a phone may be too low for all of it.
        val scroll = ScrollView(app).apply {
            isFillViewport = true
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
            addView(column, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT))
        }
        column.addView(space(3f))
        try {
            val icon = android.widget.ImageView(app).apply {
                setImageDrawable(app.packageManager.getApplicationIcon(pkg))
                layoutParams = LinearLayout.LayoutParams(dp(52), dp(52)).apply { bottomMargin = dp(28) }
            }
            column.addView(icon)
        } catch (_: Exception) {
            // No icon: the name says which app it is.
        }
        val appName = name ?: try {
            app.packageManager.getApplicationLabel(app.packageManager.getApplicationInfo(pkg, 0)).toString()
        } catch (_: Exception) { pkg }
        val long = appName.length > 14
        column.addView(text("Not now,\n$appName.", if (long) 38f else 48f, ink, 700).apply {
            letterSpacing = if (long) -0.034f else -0.037f
            setLineSpacing(0f, 0.95f)
            maxLines = 4
        })
        var update: (() -> Unit)? = null
        if (label != null && until > 0L) {
            val bar = LinearLayout(app).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(10)).apply { topMargin = dp(32) }
            }
            val done = View(app).apply { setBackgroundColor(green) }
            val gap = View(app)
            val rest = View(app).apply { setBackgroundColor(Color.rgb(48, 48, 52)) }
            bar.addView(done); bar.addView(gap); bar.addView(rest)
            column.addView(bar)
            val row = LinearLayout(app).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(14) }
            }
            row.addView(text(label, 15f, ink, 600).apply {
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            })
            val detail = text("", 15f, secondary).apply { gravity = Gravity.END }
            row.addView(detail)
            column.addView(row)
            val ends = android.text.format.DateFormat.getTimeFormat(app).format(java.util.Date(until))
            val refresh = {
                val now = System.currentTimeMillis()
                val part = blockProgress(from, until, now)
                done.layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, part)
                gap.layoutParams = LinearLayout.LayoutParams(if (part in 0.001f..0.999f) dp(3) else 0, LinearLayout.LayoutParams.MATCH_PARENT)
                rest.layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f - part)
                detail.text = blockDetail(from, until, now, ends)
                bar.requestLayout()
            }
            refresh()
            update = refresh
        } else {
            column.addView(text(message, 15f, secondary).apply {
                setLineSpacing(0f, 1.3f)
                setPadding(0, dp(32), 0, 0)
            })
        }
        column.addView(space(4f))
        fun action(label: String, primary: Boolean, click: () -> Unit) = Button(app).apply {
            text = label; typeface = font(if (primary) 600 else 400); isAllCaps = false
            textSize = if (primary) 16f else 14f
            minHeight = dp(if (primary) 54 else 48)
            stateListAnimator = null
            setTextColor(if (primary) Color.rgb(29, 29, 31) else secondary)
            backgroundTintList = null
            background = RippleDrawable(
                ColorStateList.valueOf(if (primary) Color.argb(40, 0, 0, 0) else Color.argb(30, 255, 255, 255)),
                if (primary) GradientDrawable().apply { cornerRadius = dp(11).toFloat(); setColor(ink) } else null,
                GradientDrawable().apply { cornerRadius = dp(11).toFloat(); setColor(Color.WHITE) },
            )
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(6) }
            setOnClickListener { click() }
        }
        column.addView(action("Back to work", true) {
            hideBlock(app)
            val nowMono = SystemClock.elapsedRealtime()
            val nowWall = System.currentTimeMillis()
            synchronized(stateLock) {
                leftAt = nowMono
                notedAtMono = nowMono
                notedAtWall = nowWall
                foreground = null
            }
            lastSources = emptySet()
            TrackingRuntime.dismissRequested()
            app.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        })
        column.addView(if (askAi) action("Need it? Ask AI for a few minutes", false) {
            // Grindset asks how long, or the reason; opening it hides this screen.
            TrackingRuntime.passRequested(target)
            app.packageManager.getLaunchIntentForPackage(app.packageName)?.let {
                app.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        } else View(app).apply { layoutParams = LinearLayout.LayoutParams(1, dp(54)) })
        content.addView(scroll)
        val type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            type, WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.OPAQUE,
        ).apply {
            if (Build.VERSION.SDK_INT >= 28) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
            // Overlays stop at the system bars by default; the content pads for them instead.
            if (Build.VERSION.SDK_INT >= 30) fitInsetsTypes = 0
        }
        windows(app).addView(content, params)
        content.requestApplyInsets()
        val shownAt = System.currentTimeMillis()
        val startedAt = synchronized(blockLock) {
            // The same block goes on under its new text.
            if (replaced == null) {
                blockedSince = shownAt
                blockedSinceMono = SystemClock.elapsedRealtime()
            }
            blocked = target
            overlay = content
            prefs(app).edit().putString(ACTIVE_BLOCK, activeBlockValue(pkg, blockedSince, shownAt)).apply()
            blockedSince
        }
        overlayText = says
        if (replaced != null) removeWindow(app, replaced)
        val seen = object : Runnable {
            override fun run() {
                synchronized(blockLock) {
                    if (overlay !== content || blocked != target) return
                    prefs(app).edit()
                        .putString(ACTIVE_BLOCK, activeBlockValue(pkg, startedAt, blockEnd(startedAt, blockedForLocked(), System.currentTimeMillis())))
                        .apply()
                }
                content.postDelayed(this, ACTIVE_BLOCK_REFRESH_MS)
            }
        }
        content.postDelayed(seen, ACTIVE_BLOCK_REFRESH_MS)
        update?.let { refresh ->
            val tick = object : Runnable {
                override fun run() {
                    if (overlay !== content) return
                    refresh()
                    content.postDelayed(this, 15_000L)
                }
            }
            content.postDelayed(tick, 15_000L)
        }
    }

    private fun removeWindow(context: Context, view: View) {
        try {
            windows(context).removeView(view)
        } catch (_: Exception) {
            // Already detached by Android (e.g. overlay permission revoked).
        }
    }

    /** Forgets which apps were blocked and when, as "Reset this device" promises. */
    fun forgetBlocked(context: Context) {
        hideBlock(context)
        synchronized(blockLock) {
            prefs(context).edit().remove(PERIODS).remove(ACTIVE_BLOCK).apply()
        }
    }

    fun hideBlock(context: Context) {
        val view: View?
        val pkg: String?
        synchronized(blockLock) {
            view = overlay
            pkg = blocked?.removePrefix("android:")
            val since = blockedSince
            if (pkg != null && since > 0L) {
                recordPeriodLocked(context, pkg, since, blockEnd(since, blockedForLocked(), System.currentTimeMillis()))
            } else {
                flushOrphanedBlockLocked(context)
            }
            overlay = null
            blocked = null
            blockedSince = 0L
            blockedSinceMono = 0L
            if (pkg != null) prefs(context).edit().remove(ACTIVE_BLOCK).apply()
        }
        overlayText = null
        if (view != null) removeWindow(context, view)
        if (pkg != null && view != null) {
            synchronized(stateLock) {
                closed = pkg to System.currentTimeMillis()
            }
        }
    }
}

internal data class BlockText(
    val message: String, val askAi: Boolean, val name: String?, val label: String?, val from: Long, val until: Long,
)

internal fun parseBlockedPeriods(stored: String): List<Triple<String, Long, Long>> =
    stored.split(";").mapNotNull { item ->
        val parts = item.split(",")
        if (parts.size != 3) null
        else Triple(parts[0], parts[1].toLongOrNull() ?: return@mapNotNull null, parts[2].toLongOrNull() ?: return@mapNotNull null)
    }

internal fun encodeBlockedPeriods(periods: List<Triple<String, Long, Long>>): String =
    periods.joinToString(";") { "${it.first},${it.second},${it.third}" }

/**
 * When a block screen up for [elapsed] since [start] ended, at [now]. Setting the
 * clock ahead meanwhile must not stretch it over time that was never covered.
 */
internal fun blockEnd(start: Long, elapsed: Long, now: Long): Long = minOf(now, start + elapsed)

/**
 * What a block screen still up at [now] covered: from when it opened and, when
 * the clock was set meanwhile, up to now by the clock as it is.
 */
internal fun openPeriods(pkg: String, start: Long, elapsed: Long, now: Long): List<Triple<String, Long, Long>> =
    listOf(Triple(pkg, start, blockEnd(start, elapsed, now)), Triple(pkg, now - elapsed, Long.MAX_VALUE))

/** Android corrects the clock by seconds now and then. */
private const val CLOCK_CORRECTION_MS = 60_000L

/** [periods] without those that end after [now], which a clock set ahead recorded. */
internal fun pastPeriods(periods: List<Triple<String, Long, Long>>, now: Long): List<Triple<String, Long, Long>> =
    periods.filter { it.third > it.second && it.third <= now + CLOCK_CORRECTION_MS }

/** Closed periods from the last [keepMs] before [end], then the new one. */
internal fun withRecordedPeriod(
    periods: List<Triple<String, Long, Long>>, pkg: String, start: Long, end: Long, keepMs: Long,
): List<Triple<String, Long, Long>> {
    val cutoff = end - keepMs
    return periods.filter { it.third != Long.MAX_VALUE && it.third > cutoff } + Triple(pkg, start, end)
}

/**
 * vivo's access card opens by itself when the phone lies on something with NFC,
 * and keeps the screen on for as long. Nobody uses the phone then, nor the app
 * underneath, which Android still counts as visible.
 */
internal val CARD_SCREENS = setOf("com.vivo.seclient")

internal data class ActivityEvent(val type: Int, val activity: String, val pkg: String?, val timestamp: Long)

/**
 * Resumed activities ("package/class" to package), oldest first, replayed
 * from usage events. Those name no instance, and a stop without a pause means
 * one of two things: the activity crashed in front, or an older one of its
 * class stopped after this one replaced it, which Android can put off for long.
 * It is the older one if one was paused and has yet to stop, unless another
 * activity then takes over, as after a crash.
 */
internal class ResumedActivities(private val stopEvents: Boolean = Build.VERSION.SDK_INT >= 29) {
    private val activities = LinkedHashMap<String, String>()
    private val paused = HashMap<String, String>()

    /** When each of [paused] was. */
    private val pausedAt = HashMap<String, Long>()

    /** How many paused activities have yet to stop, per end event and activity. */
    private val unstopped = HashMap<Pair<Int, String>, Int>()

    /** The resumed activity an older one of its class stopped behind, and when. */
    private var outlived: Pair<String, Long>? = null

    /** Packages of the resumed activities, the newest last. */
    val packages: List<String> get() = activities.values.toList()

    /**
     * Packages on screen, as Android's own app timers count them: a paused
     * activity can still be seen, as in picture-in-picture, until it stops.
     */
    val visible: Set<String> get() = activities.values.toSet() + paused.values

    /**
     * [visible], those most in front last. An app that is closing is paused for
     * a moment before it stops, so a paused one counts only after
     * [PAUSE_SETTLES_MS], or at once when it is [covered] by its block screen.
     */
    fun onScreen(now: Long, covered: String?): List<String> =
        paused.filter { (activity, pkg) -> pkg == covered || now - (pausedAt[activity] ?: now) >= PAUSE_SETTLES_MS }
            .values.toList() + packages

    fun clear() {
        activities.clear()
        paused.clear()
        pausedAt.clear()
        unstopped.clear()
        outlived = null
    }

    /**
     * The state after [events]. This one keeps only those before
     * [settledBefore], for a reader that gets the later ones again.
     */
    fun replay(events: List<ActivityEvent>, settledBefore: Long): ResumedActivities {
        val next = ResumedActivities(stopEvents)
        next.activities.putAll(activities)
        next.paused.putAll(paused)
        next.pausedAt.putAll(pausedAt)
        next.unstopped.putAll(unstopped)
        next.outlived = outlived
        for (event in events) {
            if (event.timestamp < settledBefore) apply(event.type, event.pkg, event.activity, event.timestamp)
            next.apply(event.type, event.pkg, event.activity, event.timestamp)
        }
        return next
    }

    /** Applies one usage event; false for events that change nothing. */
    fun apply(type: Int, pkg: String?, activity: String, at: Long): Boolean {
        when (type) {
            UsageEvents.Event.ACTIVITY_RESUMED -> {
                if (pkg == null) return false
                outlived?.let { (crashed, stoppedAt) ->
                    if (crashed != activity && at - stoppedAt <= TAKEOVER_MS) activities.remove(crashed)
                }
                outlived = null
                paused.remove(activity)
                activities.remove(activity)
                activities[activity] = pkg
            }
            UsageEvents.Event.ACTIVITY_PAUSED -> {
                if (outlived?.first == activity) outlived = null
                activities.remove(activity)
                if (stopEvents && pkg != null) {
                    paused[activity] = pkg
                    pausedAt[activity] = at
                }
                for (end in ENDS) {
                    val waiting = unstopped[end to activity] ?: 0
                    unstopped[end to activity] = minOf(waiting + 1, MAX_UNSTOPPED)
                }
            }
            UsageEvents.Event.DEVICE_SHUTDOWN, UsageEvents.Event.DEVICE_STARTUP -> clear()
            in ENDS -> {
                if (!stopEvents) return false
                val waiting = unstopped.remove(type to activity) ?: 0
                if (waiting > 1) unstopped[type to activity] = waiting - 1
                val older = waiting > 0
                if (older && activity in activities) {
                    outlived = activity to at
                } else {
                    activities.remove(activity)
                    paused.remove(activity)
                }
            }
            else -> return false
        }
        return true
    }

    private companion object {
        val ENDS = listOf(UsageEvents.Event.ACTIVITY_STOPPED, AppBlocker.EVENT_ACTIVITY_DESTROYED)

        /** A dialog pauses an activity that then never stops, so these add up; few are ever real. */
        const val MAX_UNSTOPPED = 4

        /** After a crash Android resumes the next activity at once, or as soon as its process starts. */
        const val TAKEOVER_MS = 10_000L

        /** Usually longer than Android takes to stop an activity that was left. */
        const val PAUSE_SETTLES_MS = 2_000L
    }
}

/** The restrictable apps among [foreground] and [resumed] (newest last), the front one first. */
internal fun frontSources(foreground: String?, resumed: List<String>, system: Set<String>): List<String> =
    (listOfNotNull(foreground) + resumed.asReversed()).distinct().mapNotNull { restrictableSource(it, system) }

/**
 * What stays in front beside a just-noted window. In split screen, usage history
 * already has the [noted] app next to the others. It does not have one that was
 * just opened, which takes the place of what was [onScreen] before.
 */
internal fun besideNoted(noted: String?, onScreen: List<String>): List<String> =
    if (noted in onScreen) onScreen else emptyList()

/** Whether the app whose block screen closed is in front again. */
internal fun reopened(closed: Pair<String, Long>?, foreground: String?, changed: Long, now: Long, noteLeadsMs: Long): Boolean {
    val (pkg, at) = closed ?: return false
    return pkg == foreground && maxOf(changed, now - noteLeadsMs) > at
}

internal fun restrictableSource(pkg: String, system: Set<String>): String? =
    if (pkg in system) null else "android:$pkg"

internal fun blockProgress(from: Long, until: Long, now: Long): Float =
    if (from < 0L) 1f else ((now - from).toFloat() / (until - from).coerceAtLeast(1L)).coerceIn(0f, 1f)

internal fun blockDetail(from: Long, until: Long, now: Long, ends: String): String {
    val minutes = ((until - now) / 60_000L).toInt()
    return when {
        from < 0L -> "Opens again tomorrow"
        minutes < 1 -> "Under a minute left · ends $ends"
        minutes < 60 -> "$minutes min left · ends $ends"
        minutes % 60 == 0 -> "${minutes / 60} hr left · ends $ends"
        else -> "${minutes / 60} hr ${minutes % 60} min left · ends $ends"
    }
}
