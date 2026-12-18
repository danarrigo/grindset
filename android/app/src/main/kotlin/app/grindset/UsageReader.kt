package app.grindset

import android.app.AppOpsManager
import android.app.KeyguardManager
import android.os.PowerManager
import android.os.UserManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import android.os.Process

object UsageReader {
    fun hasAccess(context: Context): Boolean {
        val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 36 || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        } else {
            // Correct compatibility path for Android 10-15; superseded in API 36.
            @Suppress("DEPRECATION")
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    // The foreground service periodically commits these OS-confirmed intervals
    // to the same durable SQLite journal used by the UI.
    fun read(context: Context, from: Long, requestedUntil: Long, consentFrom: Long): List<Map<String, Any>> {
        check(hasAccess(context)) { "Enable Usage Access in Android Settings first" }
        val until = minOf(requestedUntil, System.currentTimeMillis())
        if (from >= until) return emptyList()
        val manager = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        // Seed foreground state before the requested window, without guessing.
        val user = context.getSystemService(Context.USER_SERVICE) as UserManager
        check(user.isUserUnlocked) { "Unlock the device once before reading usage." }
        val events = checkNotNull(manager.queryEvents(maxOf(0L, from - 86_400_000L), until)) {
            "Android usage history is temporarily unavailable."
        }
        val event = UsageEvents.Event()
        val records = mutableListOf<Map<String, Any>>()
        val system = AppBlocker.systemPackages(context)
        val blocked = AppBlocker.blockedPeriods(context)
        val resumed = LinkedHashMap<String, String>()
        var foreground: String? = null
        var began = from
        var unlocked = true
        var interactive = true
        fun emit(pkg: String, since: Long, at: Long) {
            val start = maxOf(since, consentFrom)
            val end = minOf(at, until)
            if (pkg !in system && end > start && end > from) {
                for ((a, b) in withoutBlocked(pkg, start, end, blocked)) records.add(mapOf("source" to "android:$pkg", "start" to a, "end" to b))
            }
        }
        fun close(at: Long) {
            foreground?.let { emit(it, began, at) }
            foreground = null
        }
        fun syncActive(at: Long) {
            val next = if (unlocked && interactive) resumed.values.lastOrNull() else null
            if (next != foreground) {
                close(at)
                if (next != null) {
                    foreground = next
                    began = at
                }
            }
        }
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val activity = AppBlocker.activityKey(event)
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    val pkg = event.packageName
                    if (pkg != null) {
                        resumed.remove(activity)
                        resumed[activity] = pkg
                    }
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.ACTIVITY_PAUSED -> {
                    resumed.remove(activity)
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                    interactive = false
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.KEYGUARD_SHOWN -> {
                    unlocked = false
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.SCREEN_INTERACTIVE -> {
                    interactive = true
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.KEYGUARD_HIDDEN -> {
                    unlocked = true
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    resumed.clear()
                    syncActive(event.timeStamp)
                }
                UsageEvents.Event.DEVICE_STARTUP -> {
                    resumed.clear()
                    interactive = true
                    unlocked = true
                    syncActive(event.timeStamp)
                }
                else -> if (Build.VERSION.SDK_INT >= 29 &&
                    (event.eventType == UsageEvents.Event.ACTIVITY_STOPPED ||
                        event.eventType == AppBlocker.EVENT_ACTIVITY_DESTROYED)) {
                    resumed.remove(activity)
                    syncActive(event.timeStamp)
                }
            }
        }
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        // Do not extend an open interval from stale events on a locked screen.
        if (power.isInteractive && !keyguard.isKeyguardLocked) close(until)
        return records
    }
}

/** Time behind a restriction screen is not app use: [start, end) minus [pkg]'s blocked periods. */
internal fun withoutBlocked(pkg: String, start: Long, end: Long, blocked: List<Triple<String, Long, Long>>): List<Pair<Long, Long>> {
    var pieces = listOf(start to end)
    for ((blockedPkg, blockStart, blockEnd) in blocked) {
        if (blockedPkg != pkg || blockEnd <= blockStart) continue
        pieces = pieces.flatMap { (a, b) ->
            listOfNotNull(
                if (blockStart > a) a to minOf(b, blockStart) else null,
                if (blockEnd < b) maxOf(a, blockEnd) to b else null,
            ).filter { it.second > it.first }
        }
    }
    return pieces
}
