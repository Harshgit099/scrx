package __PACKAGE__

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import com.pedro.common.ConnectChecker
import com.pedro.encoder.input.gl.render.filters.`object`.ImageFilterRender
import com.pedro.encoder.input.sources.audio.MicrophoneSource
import com.pedro.encoder.input.sources.video.ScreenSource
import com.pedro.encoder.utils.gl.TranslateTo
import com.pedro.library.multiple.MultiStream
import com.pedro.library.multiple.MultiType

/**
 * Keeps the stream running while the user is in another app.
 * The screen is encoded once and the same video is sent to every platform.
 */
class StreamService : Service() {

    private var stream: MultiStream? = null
    private var names = emptyArray<String>()
    private var states = emptyArray<String>()
    private var projection: MediaProjection? = null
    private var microphone: MicrophoneSource? = null
    private var overlayFilter: ImageFilterRender? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    @Suppress("DEPRECATION")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (stream != null) return START_NOT_STICKY
        val data: Intent? = intent?.getParcelableExtra("data")
        if (intent == null || data == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        instance = this
        try {
            // Android requires the foreground notification before screen capture starts.
            showNotification()
            start(intent, data)
        } catch (e: Exception) {
            shutdown("error: ${e.message}")
        }
        return START_NOT_STICKY
    }

    private fun showNotification() {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL, "Live stream", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("Screen Live is streaming")
            .setContentText("Your screen is being shared")
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 30) {
            startForeground(
                1, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            )
        } else if (Build.VERSION.SDK_INT >= 29) {
            startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(1, notification)
        }
    }

    private fun start(intent: Intent, data: Intent) {
        val manager = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mediaProjection = manager.getMediaProjection(intent.getIntExtra("resultCode", 0), data)
            ?: error("screen capture unavailable")
        projection = mediaProjection

        val screen = ScreenSource(applicationContext, mediaProjection, object : MediaProjection.Callback() {
            override fun onStop() {
                main.post { shutdown("idle") } // user stopped sharing from the system UI
            }
        })
        val mic = MicrophoneSource()
        microphone = mic
        names = intent.getStringArrayExtra("names") ?: emptyArray()
        val endpoints = intent.getStringArrayExtra("endpoints") ?: emptyArray()
        check(endpoints.isNotEmpty()) { "no platform selected" }
        states = Array(endpoints.size) { "connecting" }
        val checkers: Array<ConnectChecker> = Array(endpoints.size) { Checker(it) }
        val multi = MultiStream(applicationContext, checkers, null, null, null, screen, mic)
        stream = multi

        // A still screen produces no new frames, so force a steady frame rate.
        multi.getGlInterface().setForceRender(true, 30)

        val videoReady = multi.prepareVideo(
            intent.getIntExtra("longSide", 1280),
            intent.getIntExtra("shortSide", 720),
            intent.getIntExtra("bitrate", 3_000_000),
            rotation = if (intent.getBooleanExtra("portrait", true)) 90 else 0
        )
        val audioReady = multi.prepareAudio(44100, true, 128_000, echoCanceler = true, noiseSuppressor = true)
        check(videoReady && audioReady) { "this phone does not support these settings, try 720p" }

        val filter = ImageFilterRender()
        overlayFilter = filter
        multi.getGlInterface().addFilter(filter)
        applyOverlay()

        endpoints.forEachIndexed { index, endpoint ->
            multi.getStreamClient(MultiType.RTMP, index).setReTries(5)
            multi.startStream(MultiType.RTMP, index, endpoint)
        }
        applyMute()
        publishStatus()
    }

    /** First line: overall state. Then one line per platform. */
    private fun publishStatus() {
        val overall = listOf("live", "reconnecting", "connecting").firstOrNull { it in states }
            ?: "error: could not stream to any platform"
        status = (listOf(overall) + names.indices.map { "${names[it]}: ${states[it]}" }).joinToString("\n")
    }

    private fun applyOverlay() {
        val filter = overlayFilter ?: return
        val bytes = overlayBytes ?: return
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return
        filter.setImage(bitmap)
        filter.setScale(100f, 100f) // the image covers the whole video
        filter.setPosition(TranslateTo.TOP_LEFT)
    }

    private fun applyMute() {
        val mic = microphone ?: return
        if (muted) mic.mute() else mic.unMute()
    }

    fun shutdown(finalStatus: String) {
        status = finalStatus
        val current = stream
        stream = null
        overlayFilter = null
        microphone = null
        try {
            // MultiStream only disconnects a platform when asked for it by number.
            if (current != null) names.indices.forEach { current.stopStream(MultiType.RTMP, it) }
        } catch (_: Exception) {
        }
        try {
            current?.release()
        } catch (_: Exception) {
        }
        projection?.stop()
        projection = null
        instance = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (stream != null) shutdown("idle")
        super.onDestroy()
    }

    /** Connection events for one platform. They can arrive on a background thread. */
    private inner class Checker(private val index: Int) : ConnectChecker {
        private fun update(action: (MultiStream) -> Unit) {
            main.post {
                val current = stream ?: return@post
                action(current)
                if (stream != null) publishStatus()
            }
        }

        private fun drop(current: MultiStream, reason: String) {
            current.stopStream(MultiType.RTMP, index)
            states[index] = "failed ($reason)"
            if (states.all { it.startsWith("failed") }) shutdown("error: $reason")
        }

        override fun onConnectionStarted(url: String) = update { states[index] = "connecting" }

        override fun onConnectionSuccess() = update { states[index] = "live" }

        override fun onConnectionFailed(reason: String) = update {
            if (it.getStreamClient(MultiType.RTMP, index).reTry(5000, reason)) states[index] = "reconnecting"
            else drop(it, reason)
        }

        override fun onDisconnect() {}

        override fun onAuthError() = update { drop(it, "wrong stream key or login") }

        override fun onAuthSuccess() {}
    }

    companion object {
        private const val CHANNEL = "screenlive"

        var instance: StreamService? = null
        @Volatile var status = "idle"
        private var overlayBytes: ByteArray? = null
        private var muted = false

        fun setOverlay(bytes: ByteArray) {
            overlayBytes = bytes
            instance?.applyOverlay()
        }

        fun setMuted(value: Boolean) {
            muted = value
            instance?.applyMute()
        }
    }
}
