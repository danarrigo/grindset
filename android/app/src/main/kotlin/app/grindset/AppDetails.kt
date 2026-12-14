package app.grindset

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import java.io.ByteArrayOutputStream

/** Installed app label and a small PNG icon, for display only. */
object AppDetails {
    private const val ICON_PX = 96

    fun load(context: Context, pkg: String): Map<String, Any>? {
        var bitmap: Bitmap? = null
        return try {
            val manager = context.packageManager
            val info = manager.getApplicationInfo(pkg, 0)
            val drawable = manager.getApplicationIcon(info)
            bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
            drawable.setBounds(0, 0, ICON_PX, ICON_PX)
            drawable.draw(Canvas(bitmap))
            val png = ByteArrayOutputStream().use {
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
                it.toByteArray()
            }
            mapOf("label" to manager.getApplicationLabel(info).toString(), "icon" to png)
        } catch (_: Exception) {
            null
        } finally {
            bitmap?.recycle()
        }
    }
}
