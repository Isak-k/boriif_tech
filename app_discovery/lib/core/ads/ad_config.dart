import 'package:flutter/foundation.dart';

/// Central configuration for the Boriif Tech Google AdMob integration.
///
/// IMPORTANT: While [useTestAds] is `true` the app always requests Google's
/// official sample ad units. These are safe to click, never generate revenue
/// and never risk an invalid-traffic flag on your AdMob account.
///
/// Before releasing, create your own native ad units in the AdMob console,
/// paste them into the `_prodNative*` constants below and set [useTestAds] to
/// `false`. Never invent ids.
class AdConfig {
  const AdConfig._();

  /// Master switch. When `false` no ad is ever requested or rendered.
  static const bool adsEnabled = true;

  /// When `true`, Google's official test ad units are used everywhere.
  static const bool useTestAds = true;

  // ---------------------------------------------------------------------------
  // Google-provided TEST ad units (safe to click during development).
  // https://developers.google.com/admob/android/test-ads
  // ---------------------------------------------------------------------------
  static const String _testNativeAndroid =
      'ca-app-pub-3940256099942544/2247696110';
  static const String _testNativeIos =
      'ca-app-pub-3940256099942544/3986624511';
  static const String _testBannerAndroid =
      'ca-app-pub-3940256099942544/9214589741';
  static const String _testBannerIos =
      'ca-app-pub-3940256099942544/2934735716';

  // ---------------------------------------------------------------------------
  // Production ad units — Boriif Tech AdMob units.
  // These are only requested when [useTestAds] is `false`. Never invent ids.
  // ---------------------------------------------------------------------------
  static const String _prodNativeAndroid =
      'ca-app-pub-9477433818491364/6369149872';
  static const String _prodNativeIos = '';
  static const String _prodBannerAndroid =
      'ca-app-pub-9477433818491364/4074993178';
  static const String _prodBannerIos = '';

  /// Id of the Android `NativeAdFactory` registered in `MainActivity.kt`.
  /// Must match the registration exactly.
  static const String nativeAdFactoryId = 'boriifNativeAd';

  /// Test device ids. Add your own device id(s) here (see logcat output) to
  /// receive "Test Ad" labelled ads while using production ad unit ids.
  static const List<String> testDeviceIds = <String>[];

  // ---------------------------------------------------------------------------
  // Placement tuning
  // ---------------------------------------------------------------------------

  /// Number of organic posts shown before an in-feed ad (and between each
  /// subsequent ad). The first ad therefore lands after the 3rd post.
  static const int feedAdInterval = 3;

  /// Minimum length of a post description before a post-details ad is shown so
  /// that short posts are never interrupted.
  static const int minDescriptionLengthForAd = 250;

  /// Height of the native ad card. Android/iOS platform views cannot be
  /// unbounded, so the native layout is rendered inside a fixed-height box.
  ///
  /// Kept deliberately compact so the sponsored card stays close in size to a
  /// regular post card. The native `MediaView` flexes (layout_weight) into the
  /// leftover space, so this value never clips the headline/body/CTA.
  static const double nativeAdHeight = 300;

  static bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether ad requests should be made on the current platform/build.
  static bool get isEnabled => adsEnabled && _isMobile;

  /// Native ad unit id for the current platform and build mode.
  static String get nativeAdUnitId {
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    if (useTestAds) {
      return isIos ? _testNativeIos : _testNativeAndroid;
    }
    return isIos ? _prodNativeIos : _prodNativeAndroid;
  }

  /// Anchored adaptive banner ad unit id for the current platform and build
  /// mode.
  static String get bannerAdUnitId {
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    if (useTestAds) {
      return isIos ? _testBannerIos : _testBannerAndroid;
    }
    return isIos ? _prodBannerIos : _prodBannerAndroid;
  }
}
