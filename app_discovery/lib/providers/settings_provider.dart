import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/push_notification_service.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _languageKey = 'app_language';
  static const String _notificationsKey = 'push_notifications';
  static const String _themeModeKey = 'app_theme_mode';

  // Firestore location that the Web Admin writes to.
  static const String _settingsCollection = 'settings';
  static const String _settingsDocId = 'app';

  // Fallback values used when Firestore is unavailable or the document has
  // not been saved yet.
  static const String _defaultAppName = 'Boriif Tech';
  static const String _defaultPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=com.boriiftech.app';

  late SharedPreferences _prefs;
  bool _isInitialized = false;

  String _language = 'en';
  bool _pushNotificationsEnabled = true;
  ThemeMode _themeMode = ThemeMode.dark;

  /// App name read from Firestore `settings/app.appName`.
  /// Falls back to [_defaultAppName] when unavailable.
  String _appName = _defaultAppName;

  /// Google Play Store URL read from Firestore `settings/app.playStoreUrl`.
  /// Falls back to [_defaultPlayStoreUrl] when unavailable.
  String _playStoreUrl = _defaultPlayStoreUrl;

  // Getters
  String get language => _language;
  bool get pushNotificationsEnabled => _pushNotificationsEnabled;
  ThemeMode get themeMode => _themeMode;
  bool get isInitialized => _isInitialized;
  String get appName => _appName;
  String get playStoreUrl => _playStoreUrl;

  // Initialize settings from storage and Firestore.
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _language = _prefs.getString(_languageKey) ?? 'en';
    _pushNotificationsEnabled = _prefs.getBool(_notificationsKey) ?? true;
    _themeMode = _themeModeFromString(_prefs.getString(_themeModeKey));
    _isInitialized = true;
    notifyListeners();

    // Load the Play Store URL and app name from Firestore in the background.
    // The UI already has the fallback values, so this never blocks startup.
    _fetchRemoteSettings();
  }

  /// Reads `settings/app` from Firestore and updates [appName] / [playStoreUrl].
  ///
  /// Silently does nothing when Firestore is unavailable or the document does
  /// not exist yet — the hardcoded fallback values remain active.
  Future<void> _fetchRemoteSettings() async {
    try {
      if (Firebase.apps.isEmpty) return;
      final snap = await FirebaseFirestore.instance
          .collection(_settingsCollection)
          .doc(_settingsDocId)
          .get();
      if (!snap.exists) return;
      final data = snap.data();
      if (data == null) return;

      var changed = false;

      final remoteAppName = data['appName'];
      if (remoteAppName is String && remoteAppName.trim().isNotEmpty) {
        _appName = remoteAppName.trim();
        changed = true;
      }

      final remoteUrl = data['playStoreUrl'];
      if (remoteUrl is String && remoteUrl.trim().isNotEmpty) {
        _playStoreUrl = remoteUrl.trim();
        changed = true;
      }

      if (changed) notifyListeners();
    } catch (_) {
      // Permission denied (rule not yet published) or offline: keep fallbacks.
    }
  }

  // Set push notifications
  Future<void> setPushNotifications(bool enabled) async {
    if (_pushNotificationsEnabled != enabled) {
      _pushNotificationsEnabled = enabled;
      await _prefs.setBool(_notificationsKey, enabled);
      await PushNotificationService.instance.setNotificationsEnabled(enabled);
      notifyListeners();
    }
  }

  // Set theme mode (Light / Dark / System)
  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode != mode) {
      _themeMode = mode;
      await _prefs.setString(_themeModeKey, mode.name);
      notifyListeners();
    }
  }

  static ThemeMode _themeModeFromString(String? value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'system':
        return ThemeMode.system;
      case 'dark':
      default:
        return ThemeMode.dark;
    }
  }
}
