package __PACKAGE__

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private var pending: Bundle? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "screenlive/streamer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        pending = Bundle().apply {
                            val targets = call.argument<List<Map<String, String>>>("targets").orEmpty()
                            putStringArray("names", targets.map { it["name"].orEmpty() }.toTypedArray())
                            putStringArray(
                                "endpoints",
                                targets.map { "${it["url"].orEmpty().trimEnd('/')}/${it["key"].orEmpty()}" }.toTypedArray()
                            )
                            putBoolean("portrait", call.argument<Boolean>("portrait") == true)
                            putInt("longSide", call.argument<Int>("longSide") ?: 1280)
                            putInt("shortSide", call.argument<Int>("shortSide") ?: 720)
                            putInt("bitrate", call.argument<Int>("bitrate") ?: 3_000_000)
                        }
                        StreamService.setMuted(call.argument<Boolean>("muted") == true)
                        askPermissions()
                        result.success(null)
                    }
                    "stop" -> {
                        StreamService.instance?.shutdown("idle")
                        result.success(null)
                    }
                    "status" -> result.success(StreamService.status)
                    "setOverlay" -> {
                        StreamService.setOverlay(call.arguments as ByteArray)
                        result.success(null)
                    }
                    "setMuted" -> {
                        StreamService.setMuted(call.arguments as Boolean)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun granted(permission: String) =
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun askPermissions() {
        val wanted = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33) wanted.add(Manifest.permission.POST_NOTIFICATIONS)
        val missing = wanted.filterNot { granted(it) }
        if (missing.isEmpty()) askScreenCapture()
        else requestPermissions(missing.toTypedArray(), REQUEST_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != REQUEST_PERMISSIONS) return
        if (granted(Manifest.permission.RECORD_AUDIO)) askScreenCapture()
        else StreamService.status = "error: microphone permission denied"
    }

    private fun askScreenCapture() {
        val manager = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        startActivityForResult(manager.createScreenCaptureIntent(), REQUEST_CAPTURE)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CAPTURE) return
        val config = pending ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            StreamService.status = "error: screen capture not allowed"
            return
        }
        StreamService.status = "connecting"
        val intent = Intent(this, StreamService::class.java)
            .putExtras(config)
            .putExtra("resultCode", resultCode)
            .putExtra("data", data)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
    }

    companion object {
        private const val REQUEST_PERMISSIONS = 10
        private const val REQUEST_CAPTURE = 11
    }
}
