import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/notification_record.dart';
import '../services/notification_identity.dart';
import '../services/notification_repository.dart';

/// Backs the in-app Notification Center with the Firestore notification data.
///
/// The provider owns three things:
/// - the loaded page(s) of [NotificationRecord]s, newest first;
/// - the set of post ids the current install has already read;
/// - the unread badge count.
///
/// It never creates notification records — those are produced by trusted
/// server-side logic. The provider only reads records and writes this install's
/// own read markers.
class NotificationProvider extends ChangeNotifier {
  NotificationProvider() : _repository = NotificationRepository();

  /// Testing constructor — accepts an injected [NotificationRepository] so
  /// tests can run without Firebase.
  @visibleForTesting
  NotificationProvider.forTesting(NotificationRepository repository)
      : _repository = repository;

  final NotificationRepository _repository;

  final List<NotificationRecord> _notifications = <NotificationRecord>[];
  final Set<String> _readPostIds = <String>{};

  DocumentSnapshot<Map<String, dynamic>>? _cursor;
  bool _disposed = false;
  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _unreadCount = 0;
  String? _errorMessage;

  /// Everything loaded so far, newest first.
  List<NotificationRecord> get notifications =>
      List.unmodifiable(_notifications);

  /// Notifications the user has not opened yet.
  List<NotificationRecord> get unreadNotifications => _notifications
      .where((record) => !_readPostIds.contains(record.postId))
      .toList(growable: false);

  /// Notifications already opened.
  List<NotificationRecord> get earlierNotifications => _notifications
      .where((record) => _readPostIds.contains(record.postId))
      .toList(growable: false);

  int get unreadCount => _unreadCount;
  bool get isInitialized => _isInitialized;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get hasMore => _hasMore;
  bool get isEmpty => _notifications.isEmpty;
  String? get errorMessage => _errorMessage;

  /// Establishes the per-install identity and loads the newest page.
  Future<void> init() async {
    if (_isInitialized) return;
    _isInitialized = true;
    await NotificationIdentity.ensureUid();
    await refresh();
  }

  /// Reloads from the newest notification. Safe to call repeatedly.
  Future<void> refresh() async {
    if (_isLoading) return;

    _isLoading = true;
    _errorMessage = null;
    _notify();

    try {
      final page = await _repository.fetchPage();
      final freshReadIds = await _repository.readIdsFor(
        page.records.map((record) => record.postId),
      );
      _readPostIds
        ..clear()
        ..addAll(freshReadIds);

      // Hide notifications the user has already read — including those marked
      // by "Mark All Read" in a previous session. Records read by tapping
      // (individual markRead) are also hidden after a refresh, keeping the
      // list clean across restarts.
      _notifications
        ..clear()
        ..addAll(
          page.records.where((r) => !_readPostIds.contains(r.postId)),
        );
      _cursor = page.lastDocument;
      _hasMore = page.hasMore;

      // Fallback pages are derived from the posts feed, so the server-side
      // notification count would read zero. Count unread from this page instead.
      _unreadCount =
          page.isFallback ? unreadNotifications.length : await _resolveUnreadCount();
    } catch (error) {
      _errorMessage = _describe(error);
    } finally {
      _isLoading = false;
      _notify();
    }
  }

  /// Appends the next page of older notifications.
  Future<void> loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;

    _isLoadingMore = true;
    _notify();

    try {
      final page = await _repository.fetchPage(startAfter: _cursor);
      final freshReadIds = await _repository.readIdsFor(
        page.records.map((record) => record.postId),
      );
      _readPostIds.addAll(freshReadIds);

      // Filter out already-read records to keep the list clean.
      _notifications.addAll(
        page.records.where((r) => !freshReadIds.contains(r.postId)),
      );
      _cursor = page.lastDocument ?? _cursor;
      _hasMore = page.hasMore;
    } catch (error) {
      // Older pages are non-critical: keep what is already loaded and let the
      // next scroll attempt retry.
      debugPrint('Could not load older notifications: $error');
    } finally {
      _isLoadingMore = false;
      _notify();
    }
  }

  Future<void> markRead(String postId) async {
    if (_readPostIds.contains(postId)) return;

    _readPostIds.add(postId);
    if (_unreadCount > 0) _unreadCount--;
    _notify();

    try {
      await _repository.markRead(postId);
    } catch (error) {
      _readPostIds.remove(postId);
      _unreadCount++;
      _notify();
      debugPrint('Could not mark notification as read: $error');
    }
  }

  Future<void> markAllRead() async {
    if (_notifications.isEmpty && _unreadCount == 0) return;

    // Capture the current list before clearing so we can restore on failure.
    final previousNotifications = List<NotificationRecord>.from(_notifications);
    final previousReadIds = Set<String>.from(_readPostIds);
    final previousUnread = _unreadCount;
    // The IDs we are about to mark — includes fallback (post-derived) records
    // that live outside the `notifications` Firestore collection.
    final idsToMark = _notifications.map((r) => r.postId).toList(growable: false);

    // Optimistic UI update: clear the visible list immediately.
    _readPostIds.addAll(idsToMark);
    _notifications.clear();
    _unreadCount = 0;
    _notify();

    try {
      await _repository.markAllRead(currentPageIds: idsToMark);
    } catch (error) {
      // Write failed — roll back the optimistic update so the UI is truthful.
      _notifications
        ..clear()
        ..addAll(previousNotifications);
      _readPostIds
        ..clear()
        ..addAll(previousReadIds);
      _unreadCount = previousUnread;
      _notify();
      debugPrint('Could not mark all notifications as read: $error');
    }
  }

  Future<int> _resolveUnreadCount() async {
    try {
      return await _repository.unreadCount();
    } catch (_) {
      return unreadNotifications.length;
    }
  }

  String _describe(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('permission-denied') || text.contains('unauthenticated')) {
      return 'Notifications are not available for this account yet.';
    }
    if (text.contains('unavailable') || text.contains('network')) {
      return 'You appear to be offline. Check your connection and try again.';
    }
    return 'Could not load notifications. Please try again.';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
