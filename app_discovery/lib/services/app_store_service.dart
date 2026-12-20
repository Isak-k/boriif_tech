import 'package:share_plus/share_plus.dart';

class AppStoreService {
  // Fallback package ID used when no Play Store URL has been saved in Firestore.
  static const String _fallbackPackageId = 'com.boriiftech.app';

  // Fallback Play Store URL — only used if SettingsProvider has not yet loaded
  // a URL from Firestore (e.g. rule not published, first launch offline).
  static const String fallbackPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=$_fallbackPackageId';

  /// Share the app with friends.
  ///
  /// [appName] and [playStoreUrl] are supplied by the caller (SettingsProvider)
  /// so the share text always reflects the latest values saved by the admin,
  /// rather than compile-time constants.
  static Future<void> shareApp({
    required String appName,
    required String playStoreUrl,
  }) async {
    try {
      await Share.share(
        'Check out $appName! Discover amazing apps and opportunities. '
        'Download now: $playStoreUrl',
        subject: appName,
      );
    } catch (e) {
      throw Exception('Could not share app');
    }
  }

  // App version — not fetched from Firestore, kept as a constant.
  static const String appVersion = '1.0.0';
}
