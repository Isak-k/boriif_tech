import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_config.dart';

/// Owns the Google Mobile Ads SDK lifecycle and caches loaded native ads.
///
/// Ads are cached per stable slot id so scrolling never fires duplicate
/// requests, never produces duplicate ads and never leaves blank space behind
/// when a request fails.
class AdManager {
  AdManager._();

  static final AdManager instance = AdManager._();

  /// Upper bound on cached native ads to keep memory bounded over a session.
  static const int _maxCachedAds = 25;

  bool _initialized = false;

  /// Whether ads are supported on the current platform/build configuration.
  bool get isSupported => AdConfig.isEnabled;

  /// Loaded / in-flight native ads keyed by a stable per-slot id.
  /// Insertion order is preserved so the oldest entry can be evicted first.
  final Map<String, Future<NativeAd?>> _nativeAdCache =
      <String, Future<NativeAd?>>{};

  /// Initializes the Mobile Ads SDK exactly once. Safe to call repeatedly and
  /// never throws — ad failures must not break app startup.
  Future<void> initialize() async {
    if (_initialized || !isSupported) return;
    _initialized = true;
    try {
      await MobileAds.instance.initialize();
      if (AdConfig.testDeviceIds.isNotEmpty) {
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(testDeviceIds: AdConfig.testDeviceIds),
        );
      }
    } catch (error) {
      debugPrint('AdManager: Mobile Ads initialization failed: $error');
    }
  }

  /// Returns a native ad for [slotId].
  ///
  /// The first call loads the ad; the loaded [NativeAd] (or `null` on failure)
  /// is cached for the session, so repeated calls — including widget rebuilds
  /// and scrolling — reuse the same result.
  Future<NativeAd?> nativeAdForSlot(String slotId) {
    if (!isSupported) return Future<NativeAd?>.value(null);

    final existing = _nativeAdCache[slotId];
    if (existing != null) return existing;

    final future = _loadNativeAd();
    _nativeAdCache[slotId] = future;

    if (_nativeAdCache.length > _maxCachedAds) {
      final oldestKey = _nativeAdCache.keys.first;
      final oldest = _nativeAdCache.remove(oldestKey);
      oldest?.then((ad) => ad?.dispose()).catchError((_) {});
    }
    return future;
  }

  /// Warms up an ad for [slotId] without rendering it.
  void preloadNativeAd(String slotId) {
    nativeAdForSlot(slotId);
  }

  Future<NativeAd?> _loadNativeAd() {
    final completer = Completer<NativeAd?>();
    final ad = NativeAd(
      adUnitId: AdConfig.nativeAdUnitId,
      factoryId: AdConfig.nativeAdFactoryId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (Ad loadedAd) {
          if (!completer.isCompleted) completer.complete(loadedAd as NativeAd);
        },
        onAdFailedToLoad: (Ad failedAd, LoadAdError error) {
          debugPrint('AdManager: native ad failed to load: $error');
          failedAd.dispose();
          if (!completer.isCompleted) completer.complete(null);
        },
      ),
    );
    ad.load();
    return completer.future;
  }

  /// Disposes every cached native ad. Safe to call on shutdown or hot restart.
  void dispose() {
    for (final future in _nativeAdCache.values) {
      future.then((ad) => ad?.dispose()).catchError((_) {});
    }
    _nativeAdCache.clear();
  }
}
