package app.grindset

import android.app.NotificationManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build

/**
 * The tracking and blocking state shared by the activity and the service.
 * Grindset was called Lockin; the first use moves that name's state over and
 * removes its notification channels.
 */
object RuntimePreferences {
    private const val NAME = "grindset_runtime"
    private const val LEGACY_NAME = "lockin_runtime"
    private val legacyChannels = listOf(
        "lockin_tracking", "lockin_update", "lockin_budget", "lockin_pass", "lockin_completion",
    )

    @Volatile
    private var migrated = false

    fun get(context: Context): SharedPreferences {
        if (!migrated) migrate(context.applicationContext)
        return context.getSharedPreferences(NAME, Context.MODE_PRIVATE)
    }

    @Synchronized
    private fun migrate(context: Context) {
        if (migrated) return
        val legacy = context.getSharedPreferences(LEGACY_NAME, Context.MODE_PRIVATE)
        val saved = legacy.all
        if (saved.isNotEmpty()) {
            val editor = copyPreferences(saved, context.getSharedPreferences(NAME, Context.MODE_PRIVATE).edit())
            if (editor.commit()) {
                legacy.edit().clear().commit()
            }
        }
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = context.getSystemService(NotificationManager::class.java)
            legacyChannels.forEach(manager::deleteNotificationChannel)
        }
        migrated = true
    }
}

internal fun copyPreferences(saved: Map<String, *>, editor: SharedPreferences.Editor): SharedPreferences.Editor {
    for ((key, value) in saved) {
        when (value) {
            is Boolean -> editor.putBoolean(key, value)
            is Int -> editor.putInt(key, value)
            is Long -> editor.putLong(key, value)
            is Float -> editor.putFloat(key, value)
            is String -> editor.putString(key, value)
            is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
        }
    }
    return editor
}
