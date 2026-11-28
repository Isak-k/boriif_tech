import 'package:share_plus/share_plus.dart';

class AppStoreService {
  // This is a placeholder package ID - replace with actual app ID when deploying
  static const String _appPackageId = 'com.example.app_discovery';

  // Google Play Store URL for this app
  static String get playStoreUrl =>
      'https://play.google.com/store/apps/details?id=$_appPackageId';

  // Share app with friends
  static Future<void> shareApp() async {
    try {
      await Share.share(
        'Check out App Discovery! Discover amazing apps and opportunities. Download now: $playStoreUrl',
        subject: 'App Discovery',
      );
    } catch (e) {
      throw Exception('Could not share app');
    }
  }

  // Get app version
  static const String appVersion = '1.0.0';
}
