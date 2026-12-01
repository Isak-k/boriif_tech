import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _languageKey = 'app_language';
  static const String _notificationsKey = 'push_notifications';
  static const String _themeModeKey = 'app_theme_mode';

  late SharedPreferences _prefs;
  bool _isInitialized = false;

  String _language = 'en';
  bool _pushNotificationsEnabled = true;
  ThemeMode _themeMode = ThemeMode.dark;

  // Getters
  String get language => _language;
  bool get pushNotificationsEnabled => _pushNotificationsEnabled;
  ThemeMode get themeMode => _themeMode;
  bool get isInitialized => _isInitialized;

  // Initialize settings from storage
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _language = _prefs.getString(_languageKey) ?? 'en';
    _pushNotificationsEnabled = _prefs.getBool(_notificationsKey) ?? true;
    _themeMode = _themeModeFromString(_prefs.getString(_themeModeKey));
    _isInitialized = true;
    notifyListeners();
  }

  // Set push notifications
  Future<void> setPushNotifications(bool enabled) async {
    if (_pushNotificationsEnabled != enabled) {
      _pushNotificationsEnabled = enabled;
      await _prefs.setBool(_notificationsKey, enabled);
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
