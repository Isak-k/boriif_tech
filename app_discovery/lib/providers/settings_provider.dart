import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _languageKey = 'app_language';
  static const String _notificationsKey = 'push_notifications';

  late SharedPreferences _prefs;
  bool _isInitialized = false;

  String _language = 'en';
  bool _pushNotificationsEnabled = true;

  // Getters
  String get language => _language;
  bool get pushNotificationsEnabled => _pushNotificationsEnabled;
  bool get isInitialized => _isInitialized;

  // Initialize settings from storage
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _language = _prefs.getString(_languageKey) ?? 'en';
    _pushNotificationsEnabled = _prefs.getBool(_notificationsKey) ?? true;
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
}
