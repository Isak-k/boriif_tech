import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;
import '../models/post_model.dart';
import '../models/category_model.dart';
import 'offline_cache_service.dart';

/// Service for admin-only operations with robust offline disk persistence
class AdminService {
  AdminService({
    http.Client? httpClient,
    Future<String?> Function()? idTokenProvider,
    String? notifyWorkerUrl,
    FirebaseFirestore? firestore,
  })  : _httpClient = httpClient ?? http.Client(),
        _idTokenProvider = idTokenProvider ??
            (() async => FirebaseAuth.instance.currentUser?.getIdToken()),
        _workerUrlOverride = notifyWorkerUrl,
        _firestoreOverride = firestore;

  final http.Client _httpClient;
  final Future<String?> Function() _idTokenProvider;
  final String? _workerUrlOverride;
  final FirebaseFirestore? _firestoreOverride;

  /// Post IDs for which a push request has already been dispatched or is
  /// currently in flight, preventing duplicate sends from double-taps/retries.
  final Set<String> _dispatchedPushPostIds = <String>{};
  final Set<String> _inFlightPushPostIds = <String>{};

  /// Non-null when a post was saved/published but its optional push request
  /// failed or timed out.
  String? lastPushWarning;

  static const String pushFailureWarning =
      'Post published, but push notification failed to send.';
  static const Duration _workerRequestTimeout = Duration(seconds: 15);

  FirebaseFirestore? get _firestore {
    if (_firestoreOverride != null) return _firestoreOverride;
    try {
      if (Firebase.apps.isNotEmpty) {
        return FirebaseFirestore.instance;
      }
    } catch (_) {}
    return null;
  }

  static const String _postsCollection = 'posts';
  static const String _categoriesCollection = 'categories';
  static const String _adminsCollection = 'admins';

  // In-memory cache synced with persistent disk storage
  static final List<Category> _localCategories = [];
  static final List<Post> _localPosts = [];

  static List<Category> get localCategories => _localCategories;
  static List<Post> get localPosts => _localPosts;

  /// Clears in-memory cached posts when temporary cache is cleared.
  static void clearLocalPostsCache() {
    _localPosts.clear();
  }

  /// Ensure in-memory lists are populated from disk storage
  static Future<void> hydrateFromDisk() async {
    try {
      final cachedPosts = await OfflineCacheService.getCachedPosts();
      _localPosts
        ..clear()
        ..addAll(cachedPosts);
      final cachedCats = await OfflineCacheService.getCachedCategories();
      if (cachedCats.isNotEmpty) {
        _localCategories.clear();
        _localCategories.addAll(cachedCats);
      }
    } catch (e) {
      print('Notice hydrating AdminService from disk: $e');
    }
  }

  /// Get dashboard statistics.
  ///
  /// When [since] is provided, only posts created on or after that moment are
  /// counted (used by the dashboard analytics range filter). When null, all
  /// posts are counted.
  Future<Map<String, dynamic>> getDashboardStats({DateTime? since}) async {
    await hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) {
        return _calculateLocalStats(since: since);
      }

      QuerySnapshot<Map<String, dynamic>> allPostsSnapshot;
      QuerySnapshot<Map<String, dynamic>> categoriesSnapshot;

      try {
        allPostsSnapshot = await firestore.collection(_postsCollection).get();
        categoriesSnapshot = await firestore.collection(_categoriesCollection).get();
      } catch (e) {
        print('Notice fetching Firestore stats ($e), falling back to local disk stats.');
        return _calculateLocalStats(since: since);
      }

      // Build a merged post set (remote posts + any local-only posts), de-duped by id.
      final merged = <Post>[];
      for (final doc in allPostsSnapshot.docs) {
        merged.add(Post.fromFirestore(doc));
      }
      for (final p in _localPosts) {
        if (!merged.any((r) => r.id == p.id)) {
          merged.add(p);
        }
      }

      // Apply the analytics time-range filter on the post creation date.
      final posts = since == null
          ? merged
          : merged.where((p) => !p.createdAt.isBefore(since)).toList();

      int totalViews = 0;
      int totalFavorites = 0;
      int publishedCount = 0;
      for (final post in posts) {
        totalViews += post.viewsCount;
        totalFavorites += post.likesCount;
        if (post.isPublished) publishedCount++;
      }

      final totalCats = categoriesSnapshot.size > _localCategories.length
          ? categoriesSnapshot.size
          : _localCategories.length;

      return {
        'totalPosts': posts.length,
        'publishedPosts': publishedCount,
        'totalViews': totalViews,
        'totalFavorites': totalFavorites,
        'totalCategories': totalCats,
      };
    } catch (e) {
      print('Notice getting dashboard stats: $e');
      return _calculateLocalStats(since: since);
    }
  }

  Map<String, dynamic> _calculateLocalStats({DateTime? since}) {
    final posts = since == null
        ? _localPosts
        : _localPosts.where((p) => !p.createdAt.isBefore(since)).toList();

    int localViews = 0;
    int localLikes = 0;
    for (final p in posts) {
      localViews += p.viewsCount;
      localLikes += p.likesCount;
    }
    return {
      'totalPosts': posts.length,
      'publishedPosts': posts.where((p) => p.isPublished).length,
      'totalViews': localViews,
      'totalFavorites': localLikes,
      'totalCategories': _localCategories.length,
    };
  }

  /// Fetch all posts (including drafts) - admin only
  Future<List<Post>> fetchAllPosts({int limit = 100}) async {
    await hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) {
        return _localPosts;
      }

      List<Post> remotePosts = [];
      try {
        final snapshot = await firestore
            .collection(_postsCollection)
            .orderBy('updatedAt', descending: true)
            .limit(limit)
            .get();
        remotePosts = snapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
      } catch (orderErr) {
        // Fallback without orderBy if index is missing
        final fallbackSnapshot = await firestore
            .collection(_postsCollection)
            .limit(limit)
            .get();
        remotePosts = fallbackSnapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
      }

      final merged = <Post>[...remotePosts];
      for (final local in _localPosts) {
        if (!merged.any((p) => p.id == local.id)) {
          merged.add(local);
        }
      }

      merged.sort((a, b) => (b.updatedAt).compareTo(a.updatedAt));

      _localPosts.clear();
      _localPosts.addAll(merged);
      await OfflineCacheService.savePosts(merged);

      return merged;
    } catch (e) {
      print('Notice fetching posts from Firestore ($e). Returning persistent cached posts.');
      return _localPosts;
    }
  }

  /// Stream all posts (including drafts) for real-time updates
  Stream<List<Post>> streamAllPosts({int limit = 100}) {
    hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) return Stream.value(_localPosts);

      return firestore
          .collection(_postsCollection)
          .snapshots()
          .asyncMap((snapshot) async {
            final remotePosts = snapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
            final merged = <Post>[...remotePosts];
            for (final local in _localPosts) {
              if (!merged.any((p) => p.id == local.id)) {
                merged.add(local);
              }
            }
            merged.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

            _localPosts.clear();
            _localPosts.addAll(merged);
            await OfflineCacheService.savePosts(merged);
            return merged;
          })
          .handleError((e) {
            print('Notice streaming all posts error: $e');
            return _localPosts;
          });
    } catch (e) {
      print('Notice streaming all posts: $e');
      return Stream.value(_localPosts);
    }
  }

  /// Fetch recent posts for dashboard
  Future<List<Post>> fetchRecentPosts({int limit = 5}) async {
    await hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) return _localPosts.take(limit).toList();

      try {
        final snapshot = await firestore
            .collection(_postsCollection)
            .orderBy('createdAt', descending: true)
            .limit(limit)
            .get();
        return snapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
      } catch (_) {
        final snapshot = await firestore.collection(_postsCollection).limit(limit).get();
        final list = snapshot.docs.map((doc) => Post.fromFirestore(doc)).toList();
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      }
    } catch (e) {
      print('Notice fetching recent posts: $e');
      return _localPosts.take(limit).toList();
    }
  }

  /// Fetch all categories for admin management
  Future<List<Category>> fetchAllCategories() async {
    await hydrateFromDisk();

    try {
      final firestore = _firestore;
      if (firestore == null) return _localCategories;

      List<Category> remoteCategories = [];
      try {
        final snapshot = await firestore
            .collection(_categoriesCollection)
            .orderBy('name')
            .get();
        remoteCategories = snapshot.docs.map((doc) => Category.fromFirestore(doc)).toList();
      } catch (_) {
        final fallback = await firestore.collection(_categoriesCollection).get();
        remoteCategories = fallback.docs.map((doc) => Category.fromFirestore(doc)).toList();
      }

      final merged = <Category>[...remoteCategories];
      for (final local in _localCategories) {
        if (!merged.any((c) => c.id == local.id || c.name.toLowerCase() == local.name.toLowerCase())) {
          merged.add(local);
        }
      }

      merged.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      _localCategories.clear();
      _localCategories.addAll(merged);
      await OfflineCacheService.saveCategories(merged);

      return merged;
    } catch (e) {
      print('Notice fetching categories from Firestore ($e). Returning local categories.');
      return _localCategories;
    }
  }

  /// Check if category has associated posts
  Future<int> getPostsCountByCategory(String categoryId) async {
    await hydrateFromDisk();
    return _localPosts.where((p) => p.categoryId == categoryId).length;
  }

  /// URL of the trusted notification sender (Cloudflare Worker).
  ///
  /// Supplied at build time; it is not a secret — the service-account key never
  /// leaves the Worker:
  ///   flutter run --dart-define=BORIIF_NOTIFY_WORKER_URL=https://WORKER.workers.dev
  ///
  /// When unset, publishing still succeeds and push announcements are skipped.
  static const String _notifyWorkerUrl =
      String.fromEnvironment('BORIIF_NOTIFY_WORKER_URL');

  String get _effectiveWorkerUrl =>
      (_workerUrlOverride ?? _notifyWorkerUrl).trim();

  /// Validates the optional Push Notification title/message pair.
  ///
  /// Both fields may be empty, or both fields may be filled. Completing only
  /// one of the two is invalid.
  static String? validateNotificationPair(String? title, String? message) {
    final t = title?.trim() ?? '';
    final m = message?.trim() ?? '';
    if ((t.isEmpty && m.isEmpty) || (t.isNotEmpty && m.isNotEmpty)) {
      return null;
    }
    return 'Please complete both Notification Title and Notification Message, or leave both empty.';
  }

  /// Whether a push notification should be dispatched for a post operation.
  static bool shouldSendPushNotification({
    required bool isPublished,
    String? notificationTitle,
    String? notificationMessage,
    bool isEdit = false,
    bool alreadyPublished = false,
  }) {
    if (isEdit || !isPublished || alreadyPublished) return false;
    final title = notificationTitle?.trim() ?? '';
    final message = notificationMessage?.trim() ?? '';
    return title.isNotEmpty && message.isNotEmpty;
  }

  /// Asks the trusted sender to announce [postId] to every subscribed device
  /// that has notifications enabled.
  ///
  /// Nothing here is trusted: the Worker re-verifies the caller's Firebase ID
  /// token, re-checks that they are an administrator, and independently re-reads
  /// the post to confirm it is published before sending. This call is
  /// best-effort — any failure leaves the post published and is only logged.
  Future<bool> _notifyTrustedSender(
    String postId, {
    required String notificationTitle,
    required String notificationMessage,
  }) async {
    final workerUrl = _effectiveWorkerUrl;
    if (workerUrl.isEmpty) {
      print(
        'Push diagnostic [missing_worker_url]: BORIIF_NOTIFY_WORKER_URL is '
        'empty at compile time. Rebuild/run with --dart-define=BORIIF_NOTIFY_WORKER_URL=...',
      );
      return false;
    }

    if (_dispatchedPushPostIds.contains(postId)) {
      return true;
    }
    if (_inFlightPushPostIds.contains(postId)) {
      return true;
    }
    _inFlightPushPostIds.add(postId);

    try {
      final idToken = await _idTokenProvider();
      if (idToken == null || idToken.isEmpty) {
        print(
          'Push diagnostic [missing_auth]: no Firebase ID token available for '
          'post $postId; skipping push.',
        );
        return false;
      }

      final uri = Uri.parse(workerUrl);
      print('Push diagnostic [sending]: POST ${uri.host} for post $postId');

      final response = await _httpClient
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'postId': postId,
              'notificationTitle': notificationTitle.trim(),
              'notificationMessage': notificationMessage.trim(),
            }),
          )
          .timeout(_workerRequestTimeout);

      if (response.statusCode == 200) {
        _dispatchedPushPostIds.add(postId);
        print('Push diagnostic [ok]: Worker accepted push for post $postId.');
        return true;
      } else {
        String errorCode = 'unknown';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['error'] != null) {
            errorCode = decoded['error'].toString();
          }
        } catch (_) {}
        print(
          'Push diagnostic [worker_http_error]: status=${response.statusCode} '
          'error=$errorCode for post $postId.',
        );
        return false;
      }
    } catch (e) {
      print(
        'Push diagnostic [network_or_timeout]: $e for post $postId. '
        'Post remains published.',
      );
      return false;
    } finally {
      _inFlightPushPostIds.remove(postId);
    }
  }

  /// Publish a post
  Future<void> publishPost(
    String postId, {
    String? notificationTitle,
    String? notificationMessage,
  }) async {
    lastPushWarning = null;
    final idx = _localPosts.indexWhere((p) => p.id == postId);
    final wasAlreadyPublished =
        idx != -1 && _localPosts[idx].publishedAt != null;
    if (idx != -1) {
      final updated = _localPosts[idx].copyWith(
        isPublished: true,
        publishedAt: _localPosts[idx].publishedAt ?? DateTime.now(),
        updatedAt: DateTime.now(),
      );
      _localPosts[idx] = updated;
      await OfflineCacheService.upsertPost(updated);
    }

    try {
      final firestore = _firestore;
      if (firestore != null) {
        await firestore.collection(_postsCollection).doc(postId).update({
          'isPublished': true,
          'publishedAt': Timestamp.now(),
          'updatedAt': Timestamp.now(),
        });
        // Only announce once the post is really published server-side, and
        // only when optional notification fields were provided for a first
        // publication.
        if (shouldSendPushNotification(
          isPublished: true,
          notificationTitle: notificationTitle,
          notificationMessage: notificationMessage,
          alreadyPublished: wasAlreadyPublished,
        )) {
          final sent = await _notifyTrustedSender(
            postId,
            notificationTitle: notificationTitle!.trim(),
            notificationMessage: notificationMessage!.trim(),
          );
          if (!sent) {
            lastPushWarning = pushFailureWarning;
          }
        }
      }
      print('✓ Post published: $postId');
    } catch (e) {
      print('Notice publishing post to Firestore ($e). Preserved locally on device.');
    }
  }

  /// Unpublish a post
  Future<void> unpublishPost(String postId) async {
    final idx = _localPosts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      final updated = _localPosts[idx].copyWith(
        isPublished: false,
        updatedAt: DateTime.now(),
      );
      _localPosts[idx] = updated;
      await OfflineCacheService.upsertPost(updated);
    }

    try {
      final firestore = _firestore;
      if (firestore != null) {
        await firestore.collection(_postsCollection).doc(postId).update({
          'isPublished': false,
          'updatedAt': Timestamp.now(),
        });
      }
      print('✓ Post unpublished: $postId');
    } catch (e) {
      print('Notice unpublishing post from Firestore ($e). Preserved locally on device.');
    }
  }

  /// Canonical shape of an `/admins` record.
  ///
  /// The document MUST be keyed by the administrator's real Firebase Auth UID
  /// and the stored `uid` field MUST equal that key: the security rules enforce
  /// `request.resource.data.uid == adminId` so a record can never be created
  /// for (or claimed by) anyone else.
  static Map<String, dynamic> buildAdminRecord({
    required String uid,
    required String email,
    bool isSuperAdmin = false,
    String? grantedBy,
  }) {
    return <String, dynamic>{
      'uid': uid,
      'email': email.trim().toLowerCase(),
      'isAdmin': true,
      'isSuperAdmin': isSuperAdmin,
      'grantedAt': Timestamp.now(),
      if (grantedBy != null && grantedBy.isNotEmpty) 'grantedBy': grantedBy,
    };
  }

  /// Authoritative `/admins` bootstrap record for the verified super-admin's
  /// own sign-in.
  ///
  /// Idempotent by construction: the document is keyed by the caller's real
  /// Firebase Auth UID and written with `merge: true`, so repeated sign-ins
  /// never duplicate the document or overwrite unrelated fields. `grantedAt` is
  /// only written when the record is first created (preserving the original
  /// grant timestamp); every sign-in refreshes `lastLoginAt`.
  static Map<String, dynamic> buildSuperAdminBootstrapRecord({
    required String uid,
    required String email,
    required bool isNew,
  }) {
    return <String, dynamic>{
      'uid': uid,
      'email': email.trim().toLowerCase(),
      'isAdmin': true,
      'isSuperAdmin': true,
      'lastLoginAt': Timestamp.now(),
      if (isNew) 'grantedAt': Timestamp.now(),
    };
  }

  /// Independent outcomes of the sign-in bootstrap, for logging and tests.
  ///
  /// The authoritative admin step is kept separate from the profile step so a
  /// profile failure can never mask whether admin provisioning succeeded.
  /// `adminSucceeded` is null when no admin record was attempted.
  static Map<String, Object?> buildBootstrapReport({
    required bool isSuperAdmin,
    required bool? adminSucceeded,
    required bool profileSucceeded,
  }) {
    return <String, Object?>{
      'adminAttempted': isSuperAdmin,
      'adminSucceeded': isSuperAdmin ? adminSucceeded : null,
      'profileSucceeded': profileSucceeded,
    };
  }

  /// Verify if user has admin access.
  ///
  /// Mirrors the Firestore rule: the record must exist, be flagged
  /// `isAdmin == true` and carry the caller's own UID.
  Future<bool> verifyAdminAccess(String userId) async {
    try {
      final firestore = _firestore;
      if (firestore == null) return false;

      final doc = await firestore
          .collection(_adminsCollection)
          .doc(userId)
          .get();
      if (!doc.exists) return false;
      final data = doc.data();
      return data != null && data['isAdmin'] == true && data['uid'] == userId;
    } catch (e) {
      print('Notice verifying admin access: $e');
      return false;
    }
  }

  /// List all administrator records (super-admin only per the security rules).
  ///
  /// Every entry is normalised to `{uid, email, isAdmin, isSuperAdmin}` with the
  /// real Firebase Auth UID as the key.
  Future<List<Map<String, dynamic>>> fetchAllAdmins() async {
    try {
      final firestore = _firestore;
      if (firestore == null) return const [];

      final snapshot = await firestore.collection(_adminsCollection).get();
      return snapshot.docs
          .map((doc) => <String, dynamic>{'uid': doc.id, ...doc.data()})
          .toList();
    } catch (e) {
      print('Notice fetching administrators: $e');
      return const [];
    }
  }

  /// Resolve an administrator's real Firebase Auth UID from their email.
  ///
  /// Records are provisioned by the super-admin and always carry both `uid` and
  /// `email`. Returns null when no matching record exists.
  Future<String?> findAdminUidByEmail(String email) async {
    try {
      final firestore = _firestore;
      if (firestore == null) return null;

      final snapshot = await firestore
          .collection(_adminsCollection)
          .where('email', isEqualTo: email.trim().toLowerCase())
          .limit(1)
          .get();
      if (snapshot.docs.isNotEmpty) {
        final doc = snapshot.docs.first;
        return (doc.data()['uid'] as String?) ?? doc.id;
      }
    } catch (e) {
      print('Notice resolving administrator UID: $e');
    }
    return null;
  }

  /// Whether a revocation attempt is allowed to update local/UI state.
  ///
  /// Both conditions must hold: the target's real Auth UID must have been
  /// resolved, and the authoritative `/admins/{uid}` delete must have
  /// succeeded. When either fails the administrator record is preserved and no
  /// success may be reported.
  static bool revocationSucceeded({
    required String? resolvedUid,
    required bool deleteSucceeded,
  }) {
    return resolvedUid != null &&
        resolvedUid.isNotEmpty &&
        deleteSucceeded;
  }

  /// Create a new post - saves immediately to disk cache AND Firestore.
  ///
  /// [idempotencyKey] makes creation safe against duplicate submissions. When
  /// supplied, the post is written to a document whose id IS the key, so a
  /// repeated submission (fast double-tap, retried callback) overwrites the
  /// SAME document instead of appending a duplicate post. When omitted the
  /// legacy auto-id behaviour is preserved.
  Future<String> createPost({
    required String title,
    required String shortDescription,
    required String description,
    required String postType,
    required String categoryId,
    String? code,
    String? imageUrl,
    String? playStoreUrl,
    String? externalUrl,
    bool isPublished = true,
    String? idempotencyKey,
    String? notificationTitle,
    String? notificationMessage,
  }) async {
    lastPushWarning = null;
    final now = DateTime.now();
    final postCode = (code != null && code.trim().isNotEmpty)
        ? code.trim().toUpperCase()
        : 'APP-${now.millisecondsSinceEpoch.toString().substring(8)}';

    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : null;

    // With a stable key the document id is fixed up-front; otherwise generate
    // a unique local id and let Firestore assign the server id (legacy path).
    final assignedId = key ?? 'post_${now.millisecondsSinceEpoch}';

    var post = Post(
      id: assignedId,
      code: postCode,
      title: title,
      shortDescription: shortDescription,
      description: description,
      postType: postType,
      categoryId: categoryId,
      imageUrl: imageUrl,
      playStoreUrl: playStoreUrl,
      externalUrl: externalUrl,
      isPublished: isPublished,
      createdAt: now,
      updatedAt: now,
      publishedAt: isPublished ? now : null,
      viewsCount: 0,
      likesCount: 0,
    );

    // 1. Save IMMEDIATELY to local persistent disk storage
    _localPosts.removeWhere((p) => p.id == assignedId);
    _localPosts.insert(0, post);
    await OfflineCacheService.upsertPost(post);

    // 2. Sync to Firestore
    try {
      final firestore = _firestore;
      if (firestore != null) {
        if (key != null) {
          // Idempotent by construction: repeated submissions target the same
          // document id, so a duplicate can never be created.
          await firestore
              .collection(_postsCollection)
              .doc(assignedId)
              .set(post.toFirestore());
          print('✓ Post stored in Firestore: $assignedId');
          if (shouldSendPushNotification(
            isPublished: isPublished,
            notificationTitle: notificationTitle,
            notificationMessage: notificationMessage,
          )) {
            final sent = await _notifyTrustedSender(
              assignedId,
              notificationTitle: notificationTitle!.trim(),
              notificationMessage: notificationMessage!.trim(),
            );
            if (!sent) {
              lastPushWarning = pushFailureWarning;
            }
          }
          return assignedId;
        }

        final docRef = await firestore
            .collection(_postsCollection)
            .add(post.toFirestore());

        // Update with Firestore document ID
        post = post.copyWith(id: docRef.id);
        _localPosts.removeWhere((p) => p.id == assignedId || p.id == docRef.id);
        _localPosts.insert(0, post);

        await OfflineCacheService.deletePost(assignedId);
        await OfflineCacheService.upsertPost(post);

        print('✓ Post stored in Firestore: ${docRef.id}');
        if (shouldSendPushNotification(
          isPublished: isPublished,
          notificationTitle: notificationTitle,
          notificationMessage: notificationMessage,
        )) {
          final sent = await _notifyTrustedSender(
            docRef.id,
            notificationTitle: notificationTitle!.trim(),
            notificationMessage: notificationMessage!.trim(),
          );
          if (!sent) {
            lastPushWarning = pushFailureWarning;
          }
        }
        return docRef.id;
      }
    } catch (e) {
      print('Notice: Firestore rejected post creation ($e). Post securely cached on local disk.');
    }

    return assignedId;
  }

  /// Update an existing post
  Future<void> updatePost({
    required String postId,
    required String title,
    required String shortDescription,
    required String description,
    required String postType,
    required String categoryId,
    String? code,
    String? imageUrl,
    String? playStoreUrl,
    String? externalUrl,
    bool? isPublished,
  }) async {
    final idx = _localPosts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      final updated = _localPosts[idx].copyWith(
        title: title,
        code: code ?? _localPosts[idx].code,
        shortDescription: shortDescription,
        description: description,
        postType: postType,
        categoryId: categoryId,
        imageUrl: imageUrl,
        playStoreUrl: playStoreUrl,
        externalUrl: externalUrl,
        isPublished: isPublished ?? _localPosts[idx].isPublished,
        updatedAt: DateTime.now(),
      );
      _localPosts[idx] = updated;
      await OfflineCacheService.upsertPost(updated);
    }

    try {
      final firestore = _firestore;
      if (firestore != null) {
        final updateData = <String, dynamic>{
          'title': title,
          'shortDescription': shortDescription,
          'description': description,
          'postType': postType,
          'categoryId': categoryId,
          'imageUrl': imageUrl,
          'playStoreUrl': playStoreUrl,
          'externalUrl': externalUrl,
          'updatedAt': Timestamp.now(),
        };

        if (code != null && code.trim().isNotEmpty) {
          updateData['code'] = code.trim().toUpperCase();
        }

        if (isPublished != null) {
          updateData['isPublished'] = isPublished;
        }

        await firestore
            .collection(_postsCollection)
            .doc(postId)
            .set(updateData, SetOptions(merge: true));
        print('✓ Post updated in Firestore: $postId');
      }
    } catch (e) {
      print('Notice updating post in Firestore: $e. Saved on local disk.');
    }
  }

  /// Delete a post
  Future<void> deletePost(String postId) async {
    _localPosts.removeWhere((p) => p.id == postId);
    await OfflineCacheService.deletePost(postId);

    try {
      final firestore = _firestore;
      if (firestore != null) {
        await firestore
            .collection(_postsCollection)
            .doc(postId)
            .delete();
        print('✓ Post deleted from Firestore: $postId');
      }
    } catch (e) {
      print('Notice deleting post from Firestore: $e. Removed from local disk.');
    }
  }

  /// Delete only a post's image through the trusted backend.
  ///
  /// The Flutter app never holds Cloudinary credentials. This asks the Worker
  /// (same trusted sender as [publishPost]) to destroy the Cloudinary asset and
  /// then clear the post's image fields. The Worker performs the Cloudinary
  /// deletion first and only clears the Firestore reference after it succeeds,
  /// so a failure can never leave the post pointing at a missing asset. The
  /// post itself and every other field are preserved.
  ///
  /// On success the local cache is updated to match (image fields cleared).
  /// Throws a user-facing [Exception] when the deletion could not be performed,
  /// so the caller can leave the post untouched and report the reason.
  Future<void> deletePostImage(String postId) async {
    if (_notifyWorkerUrl.isEmpty) {
      throw Exception(
        'Image deletion is unavailable: the backend URL is not configured.',
      );
    }

    final idToken = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw Exception('You must be signed in as an administrator.');
    }

    final http.Response response;
    try {
      response = await http.post(
        Uri.parse(_notifyWorkerUrl),
        headers: {
          'Authorization': 'Bearer $idToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'action': 'deleteImage', 'postId': postId}),
      );
    } catch (e) {
      throw Exception('Could not reach the image deletion service.');
    }

    if (response.statusCode != 200) {
      throw Exception(_deleteImageErrorMessage(response));
    }

    // The backend has confirmed the Cloudinary asset is gone and cleared the
    // Firestore fields; mirror that in the local cache so the UI and offline
    // data stay consistent.
    final idx = _localPosts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      final updated = _localPosts[idx].withoutImage();
      _localPosts[idx] = updated;
      await OfflineCacheService.upsertPost(updated);
    }
    print('✓ Post image deleted for $postId');
  }

  /// Turn a non-200 delete-image response into a clear, non-leaky message.
  String _deleteImageErrorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      switch (decoded['error']) {
        case 'no_image':
          return 'This post has no image to delete.';
        case 'not_found':
          return 'The post no longer exists.';
        case 'unsupported_image':
          return 'The image is not a Cloudinary asset and cannot be deleted.';
        case 'not_configured':
          return 'Image deletion is not configured on the server.';
        case 'forbidden':
          return 'You are not authorized to delete this image.';
        case 'cloudinary_delete_failed':
          return 'The image could not be deleted from storage. Please try again.';
      }
    } catch (_) {
      // Fall through to the generic message.
    }
    return 'Image deletion failed (${response.statusCode}).';
  }

  /// Create a new category - saves immediately to disk cache AND Firestore
  Future<String> createCategory(String name) async {
    final now = DateTime.now();
    final assignedId = 'cat_${now.millisecondsSinceEpoch}';

    var category = Category(
      id: assignedId,
      name: name,
      createdAt: now,
      updatedAt: now,
    );

    // 1. Save immediately to disk cache
    _localCategories.removeWhere((c) => c.name.toLowerCase() == name.toLowerCase());
    _localCategories.insert(0, category);
    await OfflineCacheService.upsertCategory(category);

    // 2. Sync to Firestore
    try {
      final firestore = _firestore;
      if (firestore != null) {
        final docRef = await firestore
            .collection(_categoriesCollection)
            .add(category.toFirestore());

        category = category.copyWith(id: docRef.id);
        _localCategories.removeWhere((c) => c.id == assignedId || c.id == docRef.id);
        _localCategories.insert(0, category);

        await OfflineCacheService.deleteCategory(assignedId);
        await OfflineCacheService.upsertCategory(category);

        print('✓ Category created in Firestore: ${docRef.id}');
        return docRef.id;
      }
    } catch (e) {
      print('Notice: Firestore rejected category creation ($e). Category securely saved to device disk.');
    }

    return assignedId;
  }

  /// Update an existing category
  Future<void> updateCategory({
    required String categoryId,
    required String name,
  }) async {
    final idx = _localCategories.indexWhere((c) => c.id == categoryId);
    if (idx != -1) {
      final updated = _localCategories[idx].copyWith(
        name: name,
        updatedAt: DateTime.now(),
      );
      _localCategories[idx] = updated;
      await OfflineCacheService.upsertCategory(updated);
    }

    try {
      final firestore = _firestore;
      if (firestore != null) {
        await firestore
            .collection(_categoriesCollection)
            .doc(categoryId)
            .set({
              'name': name,
              'updatedAt': Timestamp.now(),
            }, SetOptions(merge: true));
        print('✓ Category updated in Firestore: $categoryId');
      }
    } catch (e) {
      print('Notice updating category in Firestore: $e. Saved on local disk.');
    }
  }

  /// Delete a category
  Future<void> deleteCategory(String categoryId) async {
    _localCategories.removeWhere((c) => c.id == categoryId);
    await OfflineCacheService.deleteCategory(categoryId);

    try {
      final firestore = _firestore;
      if (firestore != null) {
        await firestore
            .collection(_categoriesCollection)
            .doc(categoryId)
            .delete();
        print('✓ Category deleted from Firestore: $categoryId');
      }
    } catch (e) {
      print('Notice deleting category from Firestore: $e. Removed from local disk.');
    }
  }

  /// Grant admin access to a user (keyed by their real Firebase Auth UID).
  ///
  /// Returns true only when the `/admins/{uid}` record was written.
  Future<bool> grantAdminAccess(String userId, String email) async {
    try {
      final firestore = _firestore;
      if (firestore == null) return false;

      await firestore
          .collection(_adminsCollection)
          .doc(userId)
          .set(buildAdminRecord(uid: userId, email: email));
      print('✓ Admin access granted to: $email');
      return true;
    } catch (e) {
      print('Notice granting admin access: $e');
      return false;
    }
  }

  /// Revoke admin access by deleting the `/admins/{uid}` record.
  ///
  /// The security rules read this document live on every request, so once it is
  /// gone the administrator's Firestore privileges are removed immediately.
  /// Returns true only when the delete succeeded.
  Future<bool> revokeAdminAccess(String userId) async {
    try {
      final firestore = _firestore;
      if (firestore == null) return false;

      await firestore
          .collection(_adminsCollection)
          .doc(userId)
          .delete();
      print('✓ Admin access revoked');
      return true;
    } catch (e) {
      print('Notice revoking admin access: $e');
      return false;
    }
  }
}
