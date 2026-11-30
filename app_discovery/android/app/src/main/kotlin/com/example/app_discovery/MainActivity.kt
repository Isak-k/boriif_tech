package com.example.app_discovery

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Registers the custom Boriif Tech native ad layout. The id must match
        // AdConfig.nativeAdFactoryId in Dart.
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine,
            "boriifNativeAd",
            BoriifNativeAdFactory(this)
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "boriifNativeAd")
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
