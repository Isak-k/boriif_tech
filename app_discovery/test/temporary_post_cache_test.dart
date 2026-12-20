// ignore_for_file: subtype_of_sealed_class

import 'dart:io';

import 'package:app_discovery/models/category_model.dart';
import 'package:app_discovery/models/post_model.dart';
import 'package:app_discovery/providers/post_provider.dart';
import 'package:app_discovery/providers/settings_provider.dart';
import 'package:app_discovery/services/admin_service.dart';
import 'package:app_discovery/services/cache_service.dart';
import 'package:app_discovery/services/favorites_service.dart';
import 'package:app_discovery/services/offline_cache_service.dart';
import 'package:app_discovery/services/post_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeQueryDocumentSnapshot
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocumentSnapshot(this.id, this._data);

  @override
  final String id;
  final Map<String, dynamic> _data;

  @override
  Map<String, dynamic> data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this.docs);

  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuery implements Query<Map<String, dynamic>> {
  _FakeQuery(this._docs, {this.shouldThrow = false});

  final List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs;
  final bool shouldThrow;

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      this;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (shouldThrow) {
      throw FirebaseException(plugin: 'cloud_firestore', message: 'offline');
    }
    return _FakeQuerySnapshot(_docs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCollectionReference extends _FakeQuery
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionReference(super.docs, {super.shouldThrow = false});
}

class _FakeFirebaseFirestore implements FirebaseFirestore {
  _FakeFirebaseFirestore(this.posts);

  final List<Map<String, dynamic>> posts;
  bool isOffline = false;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    final docs = posts
        .map((p) => _FakeQueryDocumentSnapshot(p['id'] as String, p))
        .toList();
    return _FakeCollectionReference(docs, shouldThrow: isOffline);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Post _samplePost(String id, String title) {
  final now = DateTime(2026, 12, 18, 12, 0);
  return Post(
    id: id,
    title: title,
    shortDescription: 'Short $title',
    description: 'Full $title',
    imageUrl: 'https://res.cloudinary.com/demo/image/upload/v1/$id.png',
    postType: 'app',
    categoryId: 'cat_1',
    isPublished: true,
    createdAt: now,
    updatedAt: now,
    publishedAt: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('boriif_temp_cache_');
    OfflineCacheService.tempDirProvider = () async => tempDir;
    OfflineCacheService.cacheTtl = const Duration(days: 7);
    AdminService.clearLocalPostsCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getTemporaryDirectory') {
        return tempDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    // flutter_cache_manager's DefaultCacheManager creates its cache directory
    // from an un-awaited async task started in its constructor, and the
    // provider-level tests additionally kick off fire-and-forget stream/cache
    // tasks. Flush those orphaned async chains while the mock still points at
    // the (still existing) temp dir, so they don't fail with a "path not
    // found" or "file in use" error after the temp dir is deleted below.
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    OfflineCacheService.tempDirProvider = null;
    AdminService.clearLocalPostsCache();

    // Windows can transiently hold a handle inside the temp dir while the
    // last orphaned task finishes. Retry the recursive deletion briefly
    // instead of failing an otherwise-passing test over the race.
    if (tempDir.existsSync()) {
      const maxAttempts = 6;
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } catch (e) {
          if (attempt == maxAttempts) {
            // Leave the leftover directory to the OS temp cleaner rather
            // than failing the test over a lingering external handle.
            print('Notice: could not fully delete test temp dir: $e');
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
      }
    }
  });

  test('1. Posts are cached temporarily in temp dir, not in SharedPreferences',
      () async {
    final post = _samplePost('p1', 'Temp Cached App');
    await OfflineCacheService.savePosts([post]);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('app_discovery_cached_posts'), isFalse);
    expect(prefs.containsKey('app_discovery_last_sync_time'), isFalse);

    final cacheFile = File(
      '${tempDir.path}${Platform.pathSeparator}boriif_post_cache${Platform.pathSeparator}posts_cache.json',
    );
    expect(cacheFile.existsSync(), isTrue);

    final cached = await OfflineCacheService.getCachedPosts();
    expect(cached.length, 1);
    expect(cached.single.id, 'p1');
  });

  test('2. Cached posts can be loaded offline via PostService', () async {
    final post = _samplePost('p_off', 'Offline App');
    await OfflineCacheService.savePosts([post]);

    // No Firestore instance (offline) -> loads from temporary post cache
    final offlinePosts = await PostService().fetchPublishedPosts();
    expect(offlinePosts.length, 1);
    expect(offlinePosts.single.id, 'p_off');
  });

  test(
      '3 & 4. Clearing temporary cache removes cached posts and temporary post images',
      () async {
    final post = _samplePost('p_img', 'Image Post');
    await OfflineCacheService.savePosts([post]);

    // Simulate a temporary downloaded post image in temp cache dir
    final tempImg = File('${tempDir.path}${Platform.pathSeparator}cached_img.png');
    await tempImg.writeAsBytes([1, 2, 3, 4]);
    expect(tempImg.existsSync(), isTrue);

    // Clear temporary posts + sweep temp directory
    await OfflineCacheService.clearPostsCache();
    AdminService.clearLocalPostsCache();
    final sweep = await CacheService.clearDirectoryContents(tempDir);

    expect(sweep.failed, 0);
    expect(tempImg.existsSync(), isFalse);
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);
  });

  test('5, 6 & 7. Categories, settings, and favorites survive cache clearing',
      () async {
    final prefs = await SharedPreferences.getInstance();

    // Categories
    final now = DateTime(2026, 12, 18);
    await OfflineCacheService.saveCategories([
      Category(id: 'cat_1', name: 'Tools', createdAt: now, updatedAt: now),
    ]);

    // Settings
    final settings = SettingsProvider();
    await settings.init();
    await settings.setThemeMode(ThemeMode.light);
    await settings.setPushNotifications(false);

    // Favorites
    final favorites = FavoritesService();
    await favorites.init();
    await favorites.addFavorite('p1');

    // Temporary post cache
    await OfflineCacheService.savePosts([_samplePost('p1', 'Post 1')]);

    // Clear temporary cache
    await CacheService.clearCache();

    // Temporary posts are gone
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);

    // Categories, settings, and favorites survive
    final cats = await OfflineCacheService.getCachedCategories();
    expect(cats.length, 1);
    expect(cats.single.name, 'Tools');

    final reloadedSettings = SettingsProvider();
    await reloadedSettings.init();
    expect(reloadedSettings.themeMode, ThemeMode.light);
    expect(reloadedSettings.pushNotificationsEnabled, isFalse);
    expect(prefs.getString('app_theme_mode'), 'light');

    final reloadedFavs = await favorites.getFavorites();
    expect(reloadedFavs, ['p1']);
  });

  test(
      '8 & 9. Clearing cache offline does not restore deleted posts; reconnecting fetches fresh posts',
      () async {
    final firestore = _FakeFirebaseFirestore([
      {
        'id': 'p_remote',
        'title': 'Fresh Remote Post',
        'shortDescription': 'Short',
        'description': 'Full',
        'postType': 'app',
        'categoryId': 'cat_1',
        'isPublished': true,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
      },
    ]);
    final service = PostService(firestore: firestore);

    // Online launch: fetches and caches post
    final onlinePosts = await service.fetchPublishedPosts();
    expect(onlinePosts.length, 1);
    expect((await OfflineCacheService.getCachedPosts()).length, 1);

    // Go offline and clear cache
    firestore.isOffline = true;
    await CacheService.clearCache();

    // Offline fetch must return empty (must not recreate old cached posts)
    final afterClearOffline = await service.fetchPublishedPosts();
    expect(afterClearOffline, isEmpty);
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);

    // Reconnect: fetches fresh posts and caches them again
    firestore.isOffline = false;
    final reconnected = await service.fetchPublishedPosts();
    expect(reconnected.length, 1);
    expect(reconnected.single.id, 'p_remote');
    expect((await OfflineCacheService.getCachedPosts()).length, 1);
  });

  test('Corrupted or expired temporary post cache is safely discarded',
      () async {
    final dir = Directory('${tempDir.path}${Platform.pathSeparator}boriif_post_cache')
      ..createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}posts_cache.json');
    await file.writeAsString('{corrupted json');

    expect(await OfflineCacheService.getCachedPosts(), isEmpty);
    expect(file.existsSync(), isFalse);

    // Expired cache
    OfflineCacheService.cacheTtl = Duration.zero;
    await OfflineCacheService.savePosts([_samplePost('p_exp', 'Expired')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);
  });

  // =========================================================================
  // Provider-level regression tests for cache clearing (in-memory invalidation)
  // =========================================================================

  test(
      '10. Loaded posts disappear from PostProvider after clearing cache while offline',
      () async {
    // Seed the temporary disk cache with a post.
    final post = _samplePost('p_seed', 'Seed Post');
    await OfflineCacheService.savePosts([post]);

    final provider = PostProvider();
    await provider.init();

    // Load posts from the temporary cache (no Firestore -> offline path).
    await provider.fetchPublishedPosts();
    expect(provider.posts, isNotEmpty);
    expect(provider.posts.map((p) => p.id), contains('p_seed'));

    // Clear the temporary disk cache.
    await CacheService.clearCache();

    // Invalidate all in-memory post state.
    await provider.refreshAfterCacheClear();

    // Posts must be gone from the provider (offline -> nothing to refetch).
    expect(provider.posts, isEmpty);
    expect(provider.selectedPost, isNull);
  });

  test(
      '11. In-memory post details (_selectedPost) are invalidated by cache clear',
      () async {
    final post = _samplePost('p_detail', 'Detail Post');
    await OfflineCacheService.savePosts([post]);

    final provider = PostProvider();
    await provider.init();

    // Simulate viewing a post's details (in-memory post-detail cache).
    provider.setSelectedPost(post);
    expect(provider.selectedPost, isNotNull);
    expect(provider.selectedPost!.id, 'p_detail');

    // Clear temporary cache.
    await CacheService.clearCache();

    // Invalidate all in-memory state including post details.
    await provider.refreshAfterCacheClear();

    expect(provider.selectedPost, isNull);
    expect(provider.posts, isEmpty);
  });

  test(
      '12. Categories, settings, and favorites remain intact after cache clear',
      () async {
    final prefs = await SharedPreferences.getInstance();

    // Categories in persistent storage.
    final now = DateTime(2026, 12, 18);
    await OfflineCacheService.saveCategories([
      Category(id: 'cat_1', name: 'Tools', createdAt: now, updatedAt: now),
    ]);

    // Settings in persistent storage.
    final settings = SettingsProvider();
    await settings.init();
    await settings.setThemeMode(ThemeMode.light);
    await settings.setPushNotifications(false);

    // Favorites in persistent storage.
    final favorites = FavoritesService();
    await favorites.init();
    await favorites.addFavorite('p1');

    // Temporary post cache.
    await OfflineCacheService.savePosts([_samplePost('p1', 'Post 1')]);

    // Clear temporary cache.
    await CacheService.clearCache();

    // Temporary posts are gone.
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);

    // Categories survive.
    final cats = await OfflineCacheService.getCachedCategories();
    expect(cats.length, 1);
    expect(cats.single.name, 'Tools');

    // Settings survive.
    final reloadedSettings = SettingsProvider();
    await reloadedSettings.init();
    expect(reloadedSettings.themeMode, ThemeMode.light);
    expect(reloadedSettings.pushNotificationsEnabled, isFalse);
    expect(prefs.getString('app_theme_mode'), 'light');

    // Favorites survive.
    final reloadedFavs = await favorites.getFavorites();
    expect(reloadedFavs, ['p1']);
  });

  test(
      '13. Posts load and are cached again when connectivity returns after cache clear',
      () async {
    final firestore = _FakeFirebaseFirestore([
      {
        'id': 'p_fresh',
        'title': 'Fresh After Reconnect',
        'shortDescription': 'Short',
        'description': 'Full',
        'postType': 'app',
        'categoryId': 'cat_1',
        'isPublished': true,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
      },
    ]);

    // Online launch: fetches and caches post.
    final service = PostService(firestore: firestore);
    final onlinePosts = await service.fetchPublishedPosts();
    expect(onlinePosts.length, 1);
    expect((await OfflineCacheService.getCachedPosts()).length, 1);

    // Go offline and clear cache.
    firestore.isOffline = true;
    await CacheService.clearCache();
    expect(await OfflineCacheService.getCachedPosts(), isEmpty);

    // Provider-level: after cache clear while offline, posts are empty
    // (not resurrected from Firestore's local persistence cache).
    // The provider is wired to the SAME fake-backed service so its fetches
    // observe the simulated connectivity.
    final provider = PostProvider.forTesting(service);
    await provider.init();
    await provider.refreshAfterCacheClear();
    expect(provider.cacheCleared, isTrue);
    expect(provider.posts, isEmpty);
    expect(provider.selectedPost, isNull);

    // Reconnect: manual refresh fetches fresh posts and clears the flag.
    firestore.isOffline = false;
    await provider.fetchPublishedPosts();
    expect(provider.cacheCleared, isFalse);
    expect(provider.posts.length, 1);
    expect(provider.posts.single.id, 'p_fresh');
    expect((await OfflineCacheService.getCachedPosts()).length, 1);
  });

  test(
      '14. CacheCleared flag persists when no fresh data loads after clear',
      () async {
    final post = _samplePost('p_stream', 'Stream Post');
    await OfflineCacheService.savePosts([post]);

    final provider = PostProvider();
    await provider.init();
    await provider.fetchPublishedPosts();
    expect(provider.posts, isNotEmpty);

    // Clear cache: flag set, posts cleared.
    await CacheService.clearCache();
    await provider.refreshAfterCacheClear();
    expect(provider.cacheCleared, isTrue);
    expect(provider.posts, isEmpty);

    // Fetch with no fresh data (offline, empty cache): flag persists,
    // posts stay empty.
    await provider.fetchPublishedPosts();
    expect(provider.cacheCleared, isTrue);
    expect(provider.posts, isEmpty);
  });

  test(
      '15. fetchPublishedPosts clears cacheCleared flag when fresh data loads',
      () async {
    final firestore = _FakeFirebaseFirestore([
      {
        'id': 'p_flag',
        'title': 'Flag Post',
        'shortDescription': 'Short',
        'description': 'Full',
        'postType': 'app',
        'categoryId': 'cat_1',
        'isPublished': true,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
        'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 18)),
      },
    ]);

    // Route the provider through the fake-backed service so the fetch below
    // really loads the fresh post (and exercises the flag lifecycle).
    final service = PostService(firestore: firestore);
    final provider = PostProvider.forTesting(service);
    await provider.init();

    // Simulate cache-cleared state via public test accessor.
    provider.cacheClearedForTesting = true;
    expect(provider.cacheCleared, isTrue);

    // Fetch published posts (online via fake firestore).
    await provider.fetchPublishedPosts();

    // Flag should be cleared and data loaded.
    expect(provider.cacheCleared, isFalse);
    expect(provider.posts, isNotEmpty);
    expect(provider.posts.single.id, 'p_flag');
  });
}
