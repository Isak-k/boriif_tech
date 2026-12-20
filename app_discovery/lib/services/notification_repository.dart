import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import '../models/notification_record.dart';
import 'notification_identity.dart';
import 'post_service.dart';

/// One page of notification records plus the cursor needed for the next page.
class NotificationPage {
  final List<NotificationRecord> records;
  final DocumentSnapshot<Map<String, dynamic>>? lastDocument;
  final bool hasMore;

  /// True when [records] were derived from the public posts feed because no
  /// trusted `notifications` records exist yet (the sender is not deployed).
  ///
  /// The unread badge is then computed from this page's own read markers rather
  /// than the server-side notification count.
  final bool isFallback;

  const NotificationPage({
    required this.records,
    required this.lastDocument,
    required this.hasMore,
    this.isFallback = false,
  });
}

/// Reads and updates the notification data stored in Firestore.
///
/// Layout:
/// - `notifications/{postId}` — one record per published post. Readable by any
///   signed-in install, never writable from the client.
/// - `users/{uid}/notificationReads/{postId}` — per-user read marker, readable
///   and writable only by its owner.
///
/// Documents are ordered by `publishedAt` descending, which is a single-field
/// index Firestore maintains automatically — no composite index is required.
class NotificationRepository {
  static const String notificationsCollection = 'notifications';
  static const String usersCollection = 'users';
  static const String readsSubcollection = 'notificationReads';

  /// Per-install push tokens, stored under `users/{uid}/fcmTokens/{token}` so the
  /// trusted sender can fan out to every device. The token itself is the
  /// document id, which makes registration naturally idempotent.
  static const String tokensSubcollection = 'fcmTokens';

  static const int pageSize = 20;
  static const int _chunkSize = 30; // Firestore whereIn upper bound.
  static const int _batchSize = 400;

  FirebaseFirestore? get _firestore {
    try {
      if (Firebase.apps.isNotEmpty) return FirebaseFirestore.instance;
    } catch (_) {}
    return null;
  }

  /// Fetches the newest page of notifications (or the page after [startAfter]).
  ///
  /// The trusted sender (Notification Worker) authors one `notifications/{postId}`
  /// record per published post. Until it is deployed that collection is empty, so
  /// the first page falls back to the public posts feed — the Notification Center
  /// is never empty merely because the backend is not running yet. The Worker's
  /// records remain authoritative: the fallback only runs when the query returns
  /// no documents at all.
  Future<NotificationPage> fetchPage({
    DocumentSnapshot<Map<String, dynamic>>? startAfter,
  }) async {
    final firestore = _firestore;
    if (firestore == null) {
      return _fallbackPage();
    }

    Query<Map<String, dynamic>> query = firestore
        .collection(notificationsCollection)
        .orderBy('publishedAt', descending: true)
        .limit(pageSize);
    if (startAfter != null) {
      query = query.startAfterDocument(startAfter);
    }

    final snapshot = await query.get();

    if (snapshot.docs.isEmpty && startAfter == null) {
      return _fallbackPage();
    }

    return NotificationPage(
      records:
          snapshot.docs.map(NotificationRecord.fromFirestore).toList(growable: false),
      lastDocument: snapshot.docs.isEmpty ? null : snapshot.docs.last,
      hasMore: snapshot.docs.length == pageSize,
    );
  }

  /// Derives a page from the published posts feed (used only when no trusted
  /// notification records exist yet). Newest first, no cursor — the posts feed
  /// is loaded in one shot.
  Future<NotificationPage> _fallbackPage() async {
    try {
      final posts = await PostService().fetchPublishedPosts();
      final records = posts.map(NotificationRecord.fromPost).toList()
        ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      return NotificationPage(
        records: records,
        lastDocument: null,
        hasMore: false,
        isFallback: true,
      );
    } catch (_) {
      return NotificationPage(
        records: const <NotificationRecord>[],
        lastDocument: null,
        hasMore: false,
        isFallback: true,
      );
    }
  }

  /// Returns the subset of [postIds] the current user has already read.
  Future<Set<String>> readIdsFor(Iterable<String> postIds) async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) return <String>{};

    final ids = postIds.toSet().toList(growable: false);
    if (ids.isEmpty) return <String>{};

    final reads = <String>{};
    for (var start = 0; start < ids.length; start += _chunkSize) {
      final end = (start + _chunkSize) > ids.length ? ids.length : start + _chunkSize;
      final snapshot = await firestore
          .collection(usersCollection)
          .doc(uid)
          .collection(readsSubcollection)
          .where(FieldPath.documentId, whereIn: ids.sublist(start, end))
          .get();
      reads.addAll(snapshot.docs.map((doc) => doc.id));
    }
    return reads;
  }

  /// Server-side unread badge count: every notification minus the read markers.
  ///
  /// Clamped at zero so records deleted after being read can never produce a
  /// negative badge.
  Future<int> unreadCount() async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) return 0;

    final total =
        await firestore.collection(notificationsCollection).count().get();
    final read = await firestore
        .collection(usersCollection)
        .doc(uid)
        .collection(readsSubcollection)
        .count()
        .get();

    final unread = (total.count ?? 0) - (read.count ?? 0);
    return unread > 0 ? unread : 0;
  }

  Future<void> markRead(String postId) async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) {
      throw StateError('Notifications are unavailable.');
    }

    await firestore
        .collection(usersCollection)
        .doc(uid)
        .collection(readsSubcollection)
        .doc(postId)
        .set({'readAt': FieldValue.serverTimestamp()});
  }

  /// Marks every notification read — not just the loaded page.
  ///
  /// [currentPageIds] are the post IDs currently visible in the provider,
  /// including any that came from the fallback posts feed (which have no
  /// corresponding `notifications/{id}` Firestore document). They are written
  /// to `notificationReads` first so that fallback items are always persisted
  /// even if the `notifications` collection query finds nothing new.
  ///
  /// Returns how many records were newly marked.
  Future<int> markAllRead({List<String> currentPageIds = const []}) async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) {
      throw StateError('Notifications are unavailable.');
    }

    final reads = firestore
        .collection(usersCollection)
        .doc(uid)
        .collection(readsSubcollection);

    // Load the existing read markers once so we can skip them.
    final readSnapshot = await reads.get();
    final alreadyRead = readSnapshot.docs.map((doc) => doc.id).toSet();

    // Collect every unread ID: start with the caller's current page (which
    // covers fallback / post-derived records), then add any server-side
    // notification records not already included.
    final unreadIds = <String>{};
    for (final id in currentPageIds) {
      if (!alreadyRead.contains(id)) unreadIds.add(id);
    }

    DocumentSnapshot<Map<String, dynamic>>? cursor;
    while (true) {
      Query<Map<String, dynamic>> query = firestore
          .collection(notificationsCollection)
          .orderBy('publishedAt', descending: true)
          .limit(_batchSize);
      if (cursor != null) {
        query = query.startAfterDocument(cursor);
      }

      final snapshot = await query.get();
      for (final doc in snapshot.docs) {
        if (!alreadyRead.contains(doc.id)) unreadIds.add(doc.id);
      }
      if (snapshot.docs.length < _batchSize) break;
      cursor = snapshot.docs.last;
    }

    final ids = unreadIds.toList(growable: false);
    for (var start = 0; start < ids.length; start += _batchSize) {
      final end =
          (start + _batchSize) > ids.length ? ids.length : start + _batchSize;
      final batch = firestore.batch();
      for (final id in ids.sublist(start, end)) {
        batch.set(reads.doc(id), {'readAt': FieldValue.serverTimestamp()});
      }
      await batch.commit();
    }

    return ids.length;
  }

  /// Persists this install's FCM registration token for the current user.
  ///
  /// Keyed by the token so re-registration is idempotent. Silently does nothing
  /// when Firestore or the anonymous identity is unavailable.
  Future<void> saveToken(
    String token, {
    required String platform,
    bool enabled = true,
  }) async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) return;

    await firestore
        .collection(usersCollection)
        .doc(uid)
        .collection(tokensSubcollection)
        .doc(token)
        .set({
      'token': token,
      'platform': platform,
      'enabled': enabled,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Removes a token that FCM has rejected as permanently invalid.
  Future<void> deleteToken(String token) async {
    final firestore = _firestore;
    final uid = await NotificationIdentity.ensureUid();
    if (firestore == null || uid == null) return;

    await firestore
        .collection(usersCollection)
        .doc(uid)
        .collection(tokensSubcollection)
        .doc(token)
        .delete();
  }
}
