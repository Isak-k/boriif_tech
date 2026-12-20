// Tests for the Mark All Read notification behavior.
//
// Verifies:
//   1. Mark All Read empties the current notification list immediately.
//   2. Read markers persist: previously read notifications do not reappear
//      after a simulated refresh.
//   3. Fallback (post-derived) notifications that were marked read do not
//      reappear after refresh.
//   4. New notifications created after Mark All Read still appear.
//   5. Other users' read state is completely independent.
//   6. Failed writes roll back the optimistic UI update.
//   7. Unread count reaches zero after Mark All Read.

// ignore_for_file: subtype_of_sealed_class

import 'package:app_discovery/models/notification_record.dart';
import 'package:app_discovery/providers/notification_provider.dart';
import 'package:app_discovery/services/notification_repository.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// Minimal in-memory stubs
// ---------------------------------------------------------------------------

NotificationRecord _record(String postId, {DateTime? publishedAt}) =>
    NotificationRecord(
      postId: postId,
      title: 'Title $postId',
      shortDescription: 'Desc $postId',
      publishedAt: publishedAt ?? DateTime(2024, 1, 1),
    );

/// A [NotificationRepository] stub that never touches Firebase.
///
/// [_pages] is consumed one call at a time by [fetchPage]. Each entry is a
/// list of [NotificationRecord]s representing one page. Set [isFallback] to
/// simulate the posts-feed fallback.
class _StubRepository extends NotificationRepository {
  _StubRepository({
    required List<List<NotificationRecord>> pages,
    Set<String>? preReadIds,
    bool isFallback = false,
    bool throwOnMarkAllRead = false,
  })  : _pages = pages,
        _preReadIds = preReadIds ?? {},
        _isFallback = isFallback,
        _throwOnMarkAllRead = throwOnMarkAllRead;

  final List<List<NotificationRecord>> _pages;
  final Set<String> _preReadIds;
  final bool _isFallback;
  final bool _throwOnMarkAllRead;
  int _callCount = 0;

  /// Everything written via [markAllRead] or [markRead].
  final Set<String> writtenReads = {};

  @override
  Future<NotificationPage> fetchPage({dynamic startAfter}) async {
    final idx = _callCount++;
    if (idx >= _pages.length) {
      return NotificationPage(
        records: const [],
        lastDocument: null,
        hasMore: false,
        isFallback: _isFallback,
      );
    }
    final records = _pages[idx];
    return NotificationPage(
      records: records,
      lastDocument: null,
      hasMore: false,
      isFallback: _isFallback,
    );
  }

  @override
  Future<Set<String>> readIdsFor(Iterable<String> postIds) async {
    return postIds.where((id) => _preReadIds.contains(id)).toSet();
  }

  @override
  Future<void> markRead(String postId) async {
    writtenReads.add(postId);
  }

  @override
  Future<int> markAllRead({List<String> currentPageIds = const []}) async {
    if (_throwOnMarkAllRead) {
      throw Exception('Firestore write failed');
    }
    writtenReads.addAll(currentPageIds);
    return currentPageIds.length;
  }

  @override
  Future<int> unreadCount() async {
    // Fall through to the in-memory count so the provider derives unreadCount
    // from the loaded list rather than a hard-coded stub value.
    throw UnimplementedError('Use in-memory count');
  }
}

/// Builds a [NotificationProvider] injected with [repo] without hitting
/// Firebase.
NotificationProvider _providerWith(_StubRepository repo) {
  return NotificationProvider.forTesting(repo);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mark All Read', () {
    test('1 — empties the visible notification list immediately', () async {
      final repo = _StubRepository(
        pages: [
          [_record('post_a'), _record('post_b'), _record('post_c')],
        ],
      );
      final provider = _providerWith(repo);
      await provider.refresh();
      expect(provider.notifications.length, 3);
      expect(provider.unreadCount, 3);

      await provider.markAllRead();

      expect(provider.notifications, isEmpty,
          reason: 'Visible list must be empty after Mark All Read');
      expect(provider.isEmpty, isTrue);
      expect(provider.unreadCount, 0);
    });

    test('2 — persists read markers so notifications stay hidden after refresh',
        () async {
      final ids = ['post_a', 'post_b'];

      // First session: load and mark all read.
      final repo1 = _StubRepository(
        pages: [ids.map(_record).toList()],
      );
      final provider1 = _providerWith(repo1);
      await provider1.refresh();
      await provider1.markAllRead();
      expect(repo1.writtenReads, containsAll(ids));

      // Second session: simulate restart. The same records are returned by
      // fetchPage but readIdsFor now reports them as read (simulating what
      // Firestore would return after the writes above).
      final repo2 = _StubRepository(
        pages: [ids.map(_record).toList()],
        preReadIds: repo1.writtenReads,
      );
      final provider2 = _providerWith(repo2);
      await provider2.refresh();

      expect(provider2.notifications, isEmpty,
          reason: 'Previously read notifications must not reappear');
      expect(provider2.unreadCount, 0);
    });

    test('3 — fallback post-derived notifications stay hidden after refresh',
        () async {
      final fallbackIds = ['fallback_1', 'fallback_2'];

      // Fallback session: mark all read.
      final repo1 = _StubRepository(
        pages: [fallbackIds.map(_record).toList()],
        isFallback: true,
      );
      final provider1 = _providerWith(repo1);
      await provider1.refresh();
      await provider1.markAllRead();
      // Fallback IDs must have been persisted even though there are no
      // matching documents in the notifications Firestore collection.
      expect(repo1.writtenReads, containsAll(fallbackIds),
          reason: 'Fallback IDs must be written to notificationReads');

      // Second session with the same fallback records but reads now present.
      final repo2 = _StubRepository(
        pages: [fallbackIds.map(_record).toList()],
        isFallback: true,
        preReadIds: repo1.writtenReads,
      );
      final provider2 = _providerWith(repo2);
      await provider2.refresh();

      expect(provider2.notifications, isEmpty,
          reason: 'Fallback notifications must not reappear after restart');
    });

    test('4 — new notifications created after Mark All Read still appear',
        () async {
      final repo = _StubRepository(
        pages: [
          // First refresh: old notifications, all read.
          [_record('old_1'), _record('old_2')],
          // Second refresh: one new notification arrived.
          [_record('new_1'), _record('old_1'), _record('old_2')],
        ],
        // After mark-all-read the first two IDs are pre-read on the next fetch.
        preReadIds: {'old_1', 'old_2'},
      );
      final provider = _providerWith(repo);
      await provider.refresh(); // loads old_1, old_2 (both unread initially)
      await provider.markAllRead();

      // Simulate refresh — second fetchPage returns new_1 plus the two old ones.
      await provider.refresh();

      expect(
        provider.notifications.map((r) => r.postId).toList(),
        equals(['new_1']),
        reason: 'Only the new notification should appear; old ones stay hidden',
      );
    });

    test("5 — other users' state is unaffected", () async {
      // User A and User B each have their own stub repository with independent
      // state. Marking all read for user A must not change user B's list.
      final repoA = _StubRepository(
        pages: [
          [_record('post_1'), _record('post_2')],
        ],
      );
      final repoB = _StubRepository(
        pages: [
          [_record('post_1'), _record('post_2')],
        ],
      );

      final providerA = _providerWith(repoA);
      final providerB = _providerWith(repoB);
      await providerA.refresh();
      await providerB.refresh();

      await providerA.markAllRead();

      // A's list is empty, B's list is untouched.
      expect(providerA.notifications, isEmpty);
      expect(providerB.notifications.length, 2,
          reason: "User B's notifications must be unaffected by User A's action");
      expect(repoB.writtenReads, isEmpty,
          reason: "User B's read store must not be written by User A");
    });

    test('6 — failed write rolls back the optimistic UI update', () async {
      final repo = _StubRepository(
        pages: [
          [_record('post_a'), _record('post_b')],
        ],
        throwOnMarkAllRead: true,
      );
      final provider = _providerWith(repo);
      await provider.refresh();
      expect(provider.notifications.length, 2);

      await provider.markAllRead();

      // The write threw — the rollback must restore the original list.
      expect(provider.notifications.length, 2,
          reason: 'List must be restored after a failed write');
      expect(provider.unreadCount, 2,
          reason: 'Unread count must be restored after a failed write');
    });

    test('7 — unread count is zero after a successful Mark All Read', () async {
      final repo = _StubRepository(
        pages: [
          [_record('p1'), _record('p2'), _record('p3')],
        ],
      );
      final provider = _providerWith(repo);
      await provider.refresh();
      expect(provider.unreadCount, 3);

      await provider.markAllRead();

      expect(provider.unreadCount, 0);
    });
  });
}
