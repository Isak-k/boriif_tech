import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import '../models/post_model.dart';
import 'admin_service.dart';
import 'offline_cache_service.dart';

/// Service for handling Post data from Firestore with temporary offline caching
class PostService {
  PostService({FirebaseFirestore? firestore})
      : _firestoreOverride = firestore;

  final FirebaseFirestore? _firestoreOverride;

  FirebaseFirestore? get _firestore {
    if (_firestoreOverride != null) return _firestoreOverride;
    try {
      if (Firebase.apps.isNotEmpty) {
        return FirebaseFirestore.instance;
      }
    } catch (_) {}
    return null;
  }

  /// Collection name
  static const String _postsCollection = 'posts';

  /// Fetch all published posts (resilient merge with automatic offline caching)
  Future<List<Post>> fetchPublishedPosts({
    int limit = 50,
    DocumentSnapshot? startAfter,
  }) async {
    await AdminService.hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) {
        final cached = await OfflineCacheService.getCachedPosts();
        if (cached.isNotEmpty) {
          return cached.where((p) => p.isPublished).toList();
        }
        return AdminService.localPosts.where((p) => p.isPublished).toList();
      }

      // Request server-only data so Firestore's local persistence cache cannot
      // return stale documents after the user clears the app cache while offline.
      // If the device is offline, Source.server throws FirebaseException
      // (unavailable / network-request-failed), which the outer catch handles
      // by falling through to the disk cache (which was also just deleted, so
      // the result is correctly empty until a real network round-trip succeeds).
      const getOptions = GetOptions(source: Source.server);

      QuerySnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await firestore
            .collection(_postsCollection)
            .where('isPublished', isEqualTo: true)
            .limit(limit)
            .get(getOptions);
      } catch (whereErr) {
        // Fallback without where clause if index or rules issue.
        // Still request server-only so persistence cannot resurrect posts.
        try {
          snapshot = await firestore
              .collection(_postsCollection)
              .limit(limit)
              .get(getOptions);
        } catch (_) {
          // Completely offline or rules block both queries: rethrow the
          // original error so the outer catch falls back to the disk cache.
          rethrow;
        }
      }

      final remotePosts = snapshot.docs
          .map((doc) => Post.fromFirestore(doc))
          .where((p) => p.isPublished)
          .toList();

      final combined = <Post>[...remotePosts];
      for (final local in AdminService.localPosts) {
        if (local.isPublished && !combined.any((p) => p.id == local.id)) {
          combined.add(local);
        }
      }

      // Sort newest first
      combined.sort((a, b) => (b.publishedAt ?? b.createdAt).compareTo(a.publishedAt ?? a.createdAt));

      // Cache temporarily on device disk for offline use
      await OfflineCacheService.savePosts(combined);

      return combined;
    } catch (e) {
      print('Notice fetching published posts from Firestore ($e). Loading cached posts.');
      final cached = await OfflineCacheService.getCachedPosts();
      if (cached.isNotEmpty) {
        return cached.where((p) => p.isPublished).toList();
      }

      final local = AdminService.localPosts.where((p) => p.isPublished).toList();
      local.sort((a, b) => (b.publishedAt ?? b.createdAt).compareTo(a.publishedAt ?? a.createdAt));
      return local;
    }
  }

  /// Returns the published posts currently available on the device (offline
  /// cache merged with local admin posts), newest first — without any network
  /// request. Used to paint the feed instantly before the live sync completes.
  Future<List<Post>> _cachedPublishedPosts() async {
    await AdminService.hydrateFromDisk();

    final combined = <Post>[];
    final cached = await OfflineCacheService.getCachedPosts();
    for (final c in cached) {
      if (c.isPublished) combined.add(c);
    }
    for (final local in AdminService.localPosts) {
      if (local.isPublished && !combined.any((p) => p.id == local.id)) {
        combined.add(local);
      }
    }
    combined.sort((a, b) =>
        (b.publishedAt ?? b.createdAt).compareTo(a.publishedAt ?? a.createdAt));
    return combined;
  }

  /// Listen to published posts in real time.
  ///
  /// Emits the locally cached posts first (so the feed renders instantly and
  /// offline) and then the live Firestore snapshot. Tries the
  /// `isPublished`-filtered query first. If that fails (missing index, security
  /// rules, etc.), falls back to fetching all documents and filtering in Dart —
  /// the same strategy used by [fetchPublishedPosts].
  Stream<List<Post>> streamPublishedPosts({int limit = 50}) {
    AdminService.hydrateFromDisk();

    final firestore = _firestore;
    if (firestore == null) {
      return Stream.fromFuture(_cachedPublishedPosts());
    }

    final controller = StreamController<List<Post>>();
    StreamSubscription? subscription;

    // Instant first paint from the on-device cache, before the network
    // snapshot arrives. The live snapshot below overwrites it when ready.
    _cachedPublishedPosts().then((cached) {
      if (cached.isNotEmpty && !controller.isClosed) controller.add(cached);
    });

    Future<void> emit(List<Post> remotePosts) async {
      final combined = <Post>[...remotePosts];
      for (final local in AdminService.localPosts) {
        if (local.isPublished && !combined.any((p) => p.id == local.id)) {
          combined.add(local);
        }
      }
      combined.sort((a, b) =>
          (b.publishedAt ?? b.createdAt).compareTo(a.publishedAt ?? a.createdAt));
      await OfflineCacheService.savePosts(combined);
      controller.add(combined);
    }

    void startWithoutWhere() {
      subscription?.cancel();
      subscription = firestore
          .collection(_postsCollection)
          .limit(limit)
          .snapshots()
          .listen(
        (snapshot) async {
          final remote = snapshot.docs
              .map((doc) => Post.fromFirestore(doc))
              .where((p) => p.isPublished)
              .toList();
          await emit(remote);
        },
        onError: (error) async {
          print('Notice streaming published posts: $error');
          final cached = await OfflineCacheService.getCachedPosts();
          controller.add(cached.isNotEmpty
              ? cached.where((p) => p.isPublished).toList()
              : AdminService.localPosts.where((p) => p.isPublished).toList());
        },
      );
    }

    subscription = firestore
        .collection(_postsCollection)
        .where('isPublished', isEqualTo: true)
        .limit(limit)
        .snapshots()
        .listen(
      (snapshot) async {
        final remote = snapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
        await emit(remote);
      },
      onError: (_) {
        // Fall back to the unfiltered query if the where clause fails.
        startWithoutWhere();
      },
    );

    controller.onCancel = () => subscription?.cancel();
    return controller.stream;
  }

  /// Fetch posts by category (supports 'all' for all categories)
  Future<List<Post>> fetchPostsByCategory(String categoryId, {int limit = 50}) async {
    final allPosts = await fetchPublishedPosts(limit: limit);
    if (categoryId == 'all' || categoryId.isEmpty) {
      return allPosts;
    }

    final query = categoryId.trim().toLowerCase();
    final categories = await OfflineCacheService.getCachedCategories();
    final matchedCat = categories.where((c) => c.id.toLowerCase() == query || c.name.toLowerCase() == query).firstOrNull;
    final matchedName = matchedCat?.name.toLowerCase() ?? '';

    return allPosts.where((p) {
      final pCat = p.categoryId.trim().toLowerCase();
      if (pCat == query) return true;
      if (matchedName.isNotEmpty && pCat == matchedName) return true;
      return false;
    }).toList();
  }

  /// Fetch a single post by ID
  Future<Post?> fetchPostById(String postId) async {
    await AdminService.hydrateFromDisk();

    try {
      // Check local memory cache first
      final local = AdminService.localPosts.where((p) => p.id == postId).firstOrNull;
      if (local != null) return local;

      // Check offline disk cached posts
      final cached = await OfflineCacheService.getCachedPosts();
      final cachedPost = cached.where((p) => p.id == postId).firstOrNull;
      if (cachedPost != null) return cachedPost;

      final firestore = _firestore;
      if (firestore != null) {
        final doc = await firestore.collection(_postsCollection).doc(postId).get();
        if (doc.exists) {
          final post = Post.fromFirestore(doc);
          await OfflineCacheService.upsertPost(post);
          return post;
        }
      }

      return null;
    } catch (e) {
      print('Notice fetching post: $e');
      final cached = await OfflineCacheService.getCachedPosts();
      return cached.where((p) => p.id == postId).firstOrNull ??
          AdminService.localPosts.where((p) => p.id == postId).firstOrNull;
    }
  }

  /// Fetch all posts by a specific post type (app, article, job)
  Future<List<Post>> fetchPostsByType(String postType, {int limit = 50}) async {
    final allPosts = await fetchPublishedPosts(limit: limit);
    return allPosts.where((p) => p.postType.toLowerCase() == postType.toLowerCase()).toList();
  }

  /// Increment view count for a post in Firestore, local cache, and offline storage
  Future<bool> incrementViewCount(String postId) async {
    try {
      final firestore = _firestore;
      if (firestore != null) {
        try {
          await firestore.collection(_postsCollection).doc(postId).update({
            'viewsCount': FieldValue.increment(1),
          });
        } catch (_) {}
      }

      // Update local memory
      final idx = AdminService.localPosts.indexWhere((p) => p.id == postId);
      if (idx != -1) {
        final newViews = AdminService.localPosts[idx].viewsCount + 1;
        AdminService.localPosts[idx] = AdminService.localPosts[idx].copyWith(
          viewsCount: newViews,
        );
        await OfflineCacheService.updatePostViews(postId, newViews);
      } else {
        final cached = await OfflineCacheService.getCachedPosts();
        final cIdx = cached.indexWhere((p) => p.id == postId);
        if (cIdx != -1) {
          final newViews = cached[cIdx].viewsCount + 1;
          await OfflineCacheService.updatePostViews(postId, newViews);
        }
      }

      return true;
    } catch (e) {
      print('Notice incrementing view count: $e');
      return false;
    }
  }

  /// Increment or decrement likes count for a post in Firestore, local cache, and offline storage
  Future<bool> incrementLikes(String postId, int delta) async {
    try {
      final firestore = _firestore;
      if (firestore != null) {
        try {
          await firestore.collection(_postsCollection).doc(postId).update({
            'likesCount': FieldValue.increment(delta),
          });
        } catch (_) {}
      }

      // Update local posts cache
      final idx = AdminService.localPosts.indexWhere((p) => p.id == postId);
      if (idx != -1) {
        final currentLikes = AdminService.localPosts[idx].likesCount;
        final newLikes = currentLikes + delta;
        final safeLikes = newLikes >= 0 ? newLikes : 0;
        AdminService.localPosts[idx] = AdminService.localPosts[idx].copyWith(
          likesCount: safeLikes,
        );
        await OfflineCacheService.updatePostLikes(postId, safeLikes, delta > 0);
      } else {
        final cached = await OfflineCacheService.getCachedPosts();
        final cIdx = cached.indexWhere((p) => p.id == postId);
        if (cIdx != -1) {
          final currentLikes = cached[cIdx].likesCount;
          final newLikes = currentLikes + delta;
          final safeLikes = newLikes >= 0 ? newLikes : 0;
          await OfflineCacheService.updatePostLikes(postId, safeLikes, delta > 0);
        }
      }

      return true;
    } catch (e) {
      print('Notice incrementing likes: $e');
      return false;
    }
  }

  /// Get view count for a post
  Future<int> getViewCount(String postId) async {
    try {
      final post = await fetchPostById(postId);
      return post?.viewsCount ?? 0;
    } catch (e) {
      return 0;
    }
  }

  /// Stream a single post by ID for real-time updates
  Stream<Post?> streamPostById(String postId) {
    try {
      final firestore = _firestore;
      if (firestore == null) {
        return Stream.value(AdminService.localPosts.where((p) => p.id == postId).firstOrNull);
      }

      return firestore
          .collection(_postsCollection)
          .doc(postId)
          .snapshots()
          .map((doc) {
        if (!doc.exists) {
          return AdminService.localPosts.where((p) => p.id == postId).firstOrNull;
        }
        return Post.fromFirestore(doc);
      }).handleError((error) {
        print('Notice streaming post: $error');
        return AdminService.localPosts.where((p) => p.id == postId).firstOrNull;
      });
    } catch (e) {
      print('Notice streaming post: $e');
      return Stream.value(AdminService.localPosts.where((p) => p.id == postId).firstOrNull);
    }
  }

  /// Search posts locally & resiliently by title, post code, or description
  Future<List<Post>> searchPosts(String query) async {
    final posts = await fetchPublishedPosts();
    if (query.isEmpty) return posts;

    final q = query.toLowerCase();
    return posts.where((post) {
      final matchesTitle = post.title.toLowerCase().contains(q);
      final matchesCode = post.code.toLowerCase().contains(q);
      final matchesShortDesc = post.shortDescription.toLowerCase().contains(q);
      final matchesDesc = post.description.toLowerCase().contains(q);
      return matchesTitle || matchesCode || matchesShortDesc || matchesDesc;
    }).toList();
  }
}
