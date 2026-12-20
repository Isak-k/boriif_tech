package com.boriiftech.app

import android.media.AudioManager
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity : FlutterActivity() {

    /**
     * Bridges hardware volume-key observations to Dart, which runs the hidden
     * administrator gesture. See [dispatchKeyEvent].
     */
    private var adminGestureChannel: MethodChannel? = null

    /**
     * The audio streams a hardware volume key might control. Android routes the
     * keys to the currently active stream, which is device/state dependent, so
     * every plausible stream is reported and Dart decides which one the user is
     * actually changing.
     */
    private val volumeStreams: Map<String, Int> = linkedMapOf(
        "music" to AudioManager.STREAM_MUSIC,
        "ring" to AudioManager.STREAM_RING,
        "notification" to AudioManager.STREAM_NOTIFICATION,
        "alarm" to AudioManager.STREAM_ALARM,
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Registers the custom Boriif Tech native ad layout. The id must match
        // AdConfig.nativeAdFactoryId in Dart.
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine,
            "boriifNativeAd",
            BoriifNativeAdFactory(this)
        )

        adminGestureChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ADMIN_GESTURE_CHANNEL
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "boriifNativeAd")
        adminGestureChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Observes hardware volume-key presses **without consuming them**.
     *
     * Android's window manager applies the volume change before the key event is
     * delivered to the app, so reading [AudioManager] here already reflects the
     * new level. Returning the result of `super.dispatchKeyEvent` preserves the
     * normal volume behaviour — nothing is swallowed and no permission or
     * accessibility service is required.
     *
     * Only presses that actually reach this (foreground) activity are observed,
     * which is exactly the scope the gesture needs: opening Admin Login while
     * the app is in use.
     */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_VOLUME_UP -> reportVolumeKey("up")
                KeyEvent.KEYCODE_VOLUME_DOWN -> reportVolumeKey("down")
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun reportVolumeKey(key: String) {
        try {
            val channel = adminGestureChannel ?: return
            val audio = getSystemService(AUDIO_SERVICE) as? AudioManager ?: return

            val streams = HashMap<String, Any>(volumeStreams.size)
            for ((name, stream) in volumeStreams) {
                try {
                    streams[name] = hashMapOf(
                        "volume" to audio.getStreamVolume(stream),
                        "max" to audio.getStreamMaxVolume(stream)
                    )
                } catch (_: Throwable) {
                    // A stream the device does not expose: skip it.
                }
            }

            channel.invokeMethod(
                "onVolumeKey",
                hashMapOf<String, Any>("key" to key, "streams" to streams)
            )
        } catch (_: Throwable) {
            // Observation must never interfere with key delivery.
        }
    }

    companion object {
        private const val ADMIN_GESTURE_CHANNEL = "boriif/admin_gesture"
    }
}
