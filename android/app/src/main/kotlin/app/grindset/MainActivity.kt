package app.grindset

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs

class MainActivity : FlutterActivity() {
    private var engineWasRunning = false

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        TrackingRuntime.attach(this)
        engineWasRunning = TrackingRuntime.hasEngine
        val shellArgs = if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            FlutterShellArgs.fromIntent(intent).toArray()
        } else {
            null
        }
        return TrackingRuntime.engine(context, shellArgs)
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        when (launchStep(restored = savedInstanceState != null, engineWasRunning)) {
            LaunchStep.FORGET -> TrackingRuntime.forgetLaunch(this)
            LaunchStep.ANNOUNCE -> TrackingRuntime.activityCreated()
            LaunchStep.NONE -> {}
        }
    }

    override fun onResume() {
        super.onResume()
        TrackingRuntime.attach(this)
        AppBlocker.enteredGrindset(this)
        TrackingRuntime.maybeStart(this, askNotifications = true)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == TrackingRuntime.NOTIFICATION_PERMISSION_REQUEST) TrackingRuntime.maybeStart(this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        ExportFile.onResult(applicationContext, requestCode, resultCode, data)
    }

    override fun onDestroy() {
        if (isFinishing) ExportFile.cancelPending()
        super.onDestroy()
        TrackingRuntime.detach(this)
    }
}
