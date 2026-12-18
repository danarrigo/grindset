package app.grindset

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Test

class RuntimePreferencesTest {
    private class RecordingEditor : SharedPreferences.Editor {
        val values = linkedMapOf<String, Any?>()
        override fun putString(key: String, value: String?) = apply { values[key] = value }
        override fun putStringSet(key: String, value: MutableSet<String>?) = apply { values[key] = value }
        override fun putInt(key: String, value: Int) = apply { values[key] = value }
        override fun putLong(key: String, value: Long) = apply { values[key] = value }
        override fun putFloat(key: String, value: Float) = apply { values[key] = value }
        override fun putBoolean(key: String, value: Boolean) = apply { values[key] = value }
        override fun remove(key: String) = apply { values.remove(key) }
        override fun clear() = apply { values.clear() }
        override fun commit() = true
        override fun apply() {}
    }

    @Test
    fun legacyValuesKeepTheirTypes() {
        val saved = linkedMapOf<String, Any?>(
            "enabled" to true,
            "count" to 3,
            "enabled_since" to 1_700_000_000_000L,
            "scale" to 1.5f,
            "error" to "Usage Access is required for background tracking.",
            "packages" to setOf("com.example.a", "com.example.b"),
        )
        val editor = RecordingEditor()
        assertEquals(saved, (copyPreferences(saved, editor) as RecordingEditor).values)
    }

    @Test
    fun unsupportedValuesAreSkipped() {
        val editor = RecordingEditor()
        copyPreferences(mapOf("missing" to null, "double" to 2.0, "mixed" to setOf("a", 1)), editor)
        assertEquals(mapOf<String, Any?>("mixed" to setOf("a")), editor.values)
    }
}
