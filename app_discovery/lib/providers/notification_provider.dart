import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/post_model.dart';

/// A single in-app notification generated when a new post is published.
class AppNotification {
  final String postId;
  final String postTitle;
  final String postCode;
  final DateTime timestamp;
  bool isRead;

  AppNotification({
    required this.postId,
    required this.postTitle,
    required this.postCode,
    required this.timestamp,
    this.isRead = false,
  });
}

/// Tracks published posts and raises **in-app notifications** whenever a new
/// post appears in the real-time feed.
///
/// How it works:
/// - The provider receives the current post list from [PostProvider] (via a
///   proxy provider) on every real-time update.
/// - The first time it ever runs it records the existing catalogue as a
///   baseline (so the user is not flooded with the whole back-catalogue).
/// - Afterwards, any post whose id was never seen before is treated as a new
///   publication and produces a notification.
/// - Seen ids are persisted locally so posts published while the app was closed
///   still produce a notification on the next launch.
class NotificationProvider extends ChangeNotifier {
  static const String _knownIdsKey = 'notif_known_post_ids';
  static const String _baselineKey = 'notif_baseline_set';
  static const int _maxNotifications = 50;
  static const int _maxKnownIds = 500;

  final List<AppNotification> _notifications = [];
  final Set<String> _knownPostIds = {};
  final List<String> _knownOrder = [];

  bool _initialized = false;
  bool _baselineSet = false;
  bool _notificationsEnabled = true;
  bool _notifyScheduled = false;
  List<Post> _latestPosts = const [];

  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  int get unreadCount => _notifications.where((n) => !n.isRead).length;
  bool get isInitialized => _initialized;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_knownIdsKey) ?? const [];
      _knownPostIds
        ..clear()
        ..addAll(stored);
      _knownOrder
        ..clear()
        ..addAll(stored);
      _baselineSet = prefs.getBool(_baselineKey) ?? false;
    } catch (_) {
      // Persistence is best-effort; notifications still work in-memory.
    }
    _initialized = true;
    _process();
  }

  /// Called by the proxy provider whenever [PostProvider] publishes new state.
  void updatePosts(List<Post> posts, {required bool enabled}) {
    _latestPosts = posts;
    _notificationsEnabled = enabled;
    if (!_initialized) return;
    _process();
  }

  void markAllRead() {
    var changed = false;
    for (final n in _notifications) {
      if (!n.isRead) {
        n.isRead = true;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  void clearAll() {
    if (_notifications.isEmpty) return;
    _notifications.clear();
    notifyListeners();
  }

  void _process() {
    final posts = _latestPosts;
    if (posts.isEmpty) return;

    final newPosts = posts.where((p) => !_knownPostIds.contains(p.id)).toList();
    if (newPosts.isEmpty) return;

    for (final p in newPosts) {
      _knownPostIds.add(p.id);
      _knownOrder.add(p.id);
    }
    _trimKnownIds();
    _persistKnownIds();

    // The very first run records the current catalogue as the baseline instead
    // of alerting the user about posts that already existed.
    if (!_baselineSet) {
      _baselineSet = true;
      _persistBaselineFlag();
      return;
    }

    if (!_notificationsEnabled) return;

    final now = DateTime.now();
    for (final p in newPosts) {
      _notifications.insert(
        0,
        AppNotification(
          postId: p.id,
          postTitle: p.title.isEmpty ? 'Untitled' : p.title,
          postCode: p.code,
          timestamp: now,
        ),
      );
    }
    if (_notifications.length > _maxNotifications) {
      _notifications.removeRange(_maxNotifications, _notifications.length);
    }

    _safeNotify();
  }

  void _trimKnownIds() {
    while (_knownOrder.length > _maxKnownIds) {
      final removed = _knownOrder.removeAt(0);
      _knownPostIds.remove(removed);
    }
  }

  Future<void> _persistKnownIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_knownIdsKey, _knownOrder);
    } catch (_) {}
  }

  Future<void> _persistBaselineFlag() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_baselineKey, true);
    } catch (_) {}
  }

  /// Defers the listener notification to after the current frame so it is safe
  /// to call from within a provider build (proxy provider update).
  void _safeNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      notifyListeners();
    });
  }
}
