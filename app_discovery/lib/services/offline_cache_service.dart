import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' hide Category;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/post_model.dart';
import '../models/category_model.dart';

/// Service for caching posts (temporarily) and categories (persistently).
///
/// - **Posts** are stored in a bounded, expiring JSON file inside the app's
///   disposable temporary cache directory (`boriif_post_cache/posts_cache.json`)
///   so they are available offline but cleared by Clear Cache and never grow
///   indefinitely in SharedPreferences.
/// - **Categories** remain in persistent `SharedPreferences` so they survive
///   clearing the temporary cache.
class OfflineCacheService {
  static const String _legacyPostsCacheKey = 'app_discovery_cached_posts';
  static const String _categoriesCacheKey = 'app_discovery_cached_categories';
  static const String _legacyLastSyncTimeKey = 'app_discovery_last_sync_time';

  static const String _postCacheFolder = 'boriif_post_cache';
  static const String _postCacheFileName = 'posts_cache.json';
  static const int maxCachedPosts = 100;
  static const int maxCacheBytes = 2 * 1024 * 1024; // 2 MB cap
  static Duration cacheTtl = const Duration(days: 7);

  /// Overridable in tests so temporary post caching can run against an
  /// isolated host temp directory without platform channels.
  @visibleForTesting
  static Future<Directory> Function()? tempDirProvider;

  static SharedPreferences? _prefs;

  static Future<SharedPreferences?> _getPrefs() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      return _prefs;
    } catch (_) {
      return null;
    }
  }

  static Future<Directory?> _getPostCacheDir() async {
    if (kIsWeb) return null;
    try {
      final base = tempDirProvider != null
          ? await tempDirProvider!()
          : await getTemporaryDirectory();
      return Directory('${base.path}${Platform.pathSeparator}$_postCacheFolder');
    } catch (_) {
      return null;
    }
  }

  static Future<File?> _getPostCacheFile() async {
    final dir = await _getPostCacheDir();
    if (dir == null) return null;
    return File('${dir.path}${Platform.pathSeparator}$_postCacheFileName');
  }

  static Future<void> _removeLegacyPostPrefs() async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    if (prefs.containsKey(_legacyPostsCacheKey)) {
      await prefs.remove(_legacyPostsCacheKey);
    }
    if (prefs.containsKey(_legacyLastSyncTimeKey)) {
      await prefs.remove(_legacyLastSyncTimeKey);
    }
  }

  /// Save published posts to temporary cache storage for offline use.
  static Future<void> savePosts(List<Post> posts) async {
    try {
      await _removeLegacyPostPrefs();
      final file = await _getPostCacheFile();
      if (file == null) return;

      if (!file.parent.existsSync()) {
        await file.parent.create(recursive: true);
      }

      var bounded = posts.take(maxCachedPosts).toList();
      var payload = jsonEncode({
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'posts': bounded.map((p) => p.toMap()).toList(),
      });

      // Enforce byte cap so a few very large posts cannot bloat temp storage.
      while (utf8.encode(payload).length > maxCacheBytes && bounded.length > 1) {
        bounded = bounded.sublist(0, bounded.length - 1);
        payload = jsonEncode({
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'posts': bounded.map((p) => p.toMap()).toList(),
        });
      }

      await file.writeAsString(payload);
    } catch (e) {
      print('Notice saving cached posts: $e');
    }
  }

  /// Retrieve cached posts from temporary storage when offline.
  ///
  /// Returns an empty list if the cache is missing, corrupted, or expired.
  static Future<List<Post>> getCachedPosts() async {
    try {
      await _removeLegacyPostPrefs();
      final file = await _getPostCacheFile();
      if (file == null || !file.existsSync()) {
        return [];
      }

      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        await clearPostsCache();
        return [];
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await clearPostsCache();
        return [];
      }

      final savedAtMs = decoded['savedAt'];
      if (savedAtMs is! int) {
        await clearPostsCache();
        return [];
      }

      final age = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(savedAtMs),
      );
      if (age > cacheTtl) {
        await clearPostsCache();
        return [];
      }

      final items = decoded['posts'];
      if (items is! List) {
        await clearPostsCache();
        return [];
      }

      final result = <Post>[];
      for (final item in items) {
        if (item is Map<String, dynamic>) {
          result.add(Post.fromMap(item));
        } else if (item is Map) {
          result.add(Post.fromMap(Map<String, dynamic>.from(item)));
        }
      }
      return result;
    } catch (e) {
      print('Notice reading cached posts: $e');
      await clearPostsCache();
      return [];
    }
  }

  /// Delete only temporary cached posts (never categories, settings, or favorites).
  static Future<void> clearPostsCache() async {
    try {
      await _removeLegacyPostPrefs();
      final dir = await _getPostCacheDir();
      if (dir != null && dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      print('Notice clearing cached posts: $e');
    }
  }

  /// Insert or update a post in local persistent storage
  static Future<void> upsertPost(Post post) async {
    try {
      final posts = await getCachedPosts();
      final index = posts.indexWhere((p) => p.id == post.id);
      if (index != -1) {
        posts[index] = post;
      } else {
        posts.insert(0, post);
      }
      await savePosts(posts);
    } catch (e) {
      print('Notice upserting cached post: $e');
    }
  }

  /// Delete a post from local persistent storage
  static Future<void> deletePost(String postId) async {
    try {
      final posts = await getCachedPosts();
      posts.removeWhere((p) => p.id == postId);
      await savePosts(posts);
    } catch (e) {
      print('Notice deleting cached post: $e');
    }
  }

  /// Update view count for a specific post in local storage
  static Future<void> updatePostViews(String postId, int newViews) async {
    try {
      final posts = await getCachedPosts();
      final index = posts.indexWhere((p) => p.id == postId);
      if (index != -1) {
        posts[index] = posts[index].copyWith(viewsCount: newViews);
        await savePosts(posts);
      }
    } catch (e) {
      print('Notice updating post views in cache: $e');
    }
  }

  /// Update likes count and favorite status in local storage
  static Future<void> updatePostLikes(String postId, int newLikes, bool isFavorite) async {
    try {
      final posts = await getCachedPosts();
      final index = posts.indexWhere((p) => p.id == postId);
      if (index != -1) {
        posts[index] = posts[index].copyWith(
          likesCount: newLikes,
          isFavorite: isFavorite,
        );
        await savePosts(posts);
      }
    } catch (e) {
      print('Notice updating post likes in cache: $e');
    }
  }

  /// Save categories to local storage for offline use
  static Future<void> saveCategories(List<Category> categories) async {
    try {
      final prefs = await _getPrefs();
      if (prefs == null) return;
      final catListJson = categories.map((c) => c.toMap()).toList();
      await prefs.setString(_categoriesCacheKey, jsonEncode(catListJson));
    } catch (e) {
      print('Notice saving cached categories: $e');
    }
  }

  /// Retrieve cached categories from local storage when offline
  static Future<List<Category>> getCachedCategories() async {
    try {
      final prefs = await _getPrefs();
      if (prefs == null) return [];
      final jsonString = prefs.getString(_categoriesCacheKey);
      if (jsonString == null || jsonString.isEmpty) {
        return [];
      }
      final List<dynamic> decoded = jsonDecode(jsonString);
      return decoded.map((item) => Category.fromMap(item as Map<String, dynamic>)).toList();
    } catch (e) {
      print('Notice reading cached categories: $e');
      return [];
    }
  }

  /// Insert or update a category in local persistent storage
  static Future<void> upsertCategory(Category category) async {
    try {
      final categories = await getCachedCategories();
      final index = categories.indexWhere((c) => c.id == category.id);
      if (index != -1) {
        categories[index] = category;
      } else {
        categories.insert(0, category);
      }
      await saveCategories(categories);
    } catch (e) {
      print('Notice upserting cached category: $e');
    }
  }

  /// Delete a category from local persistent storage
  static Future<void> deleteCategory(String categoryId) async {
    try {
      final categories = await getCachedCategories();
      categories.removeWhere((c) => c.id == categoryId);
      await saveCategories(categories);
    } catch (e) {
      print('Notice deleting cached category: $e');
    }
  }

  /// Get last sync timestamp from temporary post cache
  static Future<DateTime?> getLastSyncTime() async {
    try {
      final file = await _getPostCacheFile();
      if (file == null || !file.existsSync()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic> && decoded['savedAt'] is int) {
        return DateTime.fromMillisecondsSinceEpoch(decoded['savedAt'] as int);
      }
    } catch (_) {}
    return null;
  }
}
