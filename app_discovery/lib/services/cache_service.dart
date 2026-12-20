import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import 'admin_service.dart';
import 'offline_cache_service.dart';

/// Outcome of a [CacheService.clearCache] run, reported to the UI so it can
/// tell the truth about what was deleted instead of always claiming success.
class CacheClearResult {
  const CacheClearResult({
    required this.bytesBefore,
    required this.bytesDeleted,
    required this.bytesRemaining,
    required this.failedDeletions,
    required this.locations,
  });

  /// Disposable-cache size measured before the clear.
  final int bytesBefore;

  /// Bytes actually reclaimed (measured before minus after).
  final int bytesDeleted;

  /// Disposable-cache size measured after the clear.
  final int bytesRemaining;

  /// Number of top-level entries that could not be removed (locked, in use…).
  final int failedDeletions;

  /// The directories that were swept (for diagnostics/logging).
  final List<String> locations;

  /// True when at least one entry survived deletion.
  bool get hadFailures => failedDeletions > 0;

  /// True when nothing disposable is left behind.
  bool get fullyCleared => bytesRemaining <= 0 && failedDeletions == 0;
}

/// Manages the app's *disposable* cache.
///
/// Only temporary/cache locations are ever touched. Persistent app data —
/// documents and support directories (which hold the offline post/category
/// cache, favourites, settings, notification read markers and Firebase Auth
/// persistence) — is deliberately excluded, so clearing the cache can never
/// destroy content the user depends on.
class CacheService {
  /// `flutter_cache_manager` / `cached_network_image` store their downloaded
  /// images on disk through this manager. Emptying it is required on top of
  /// deleting the cache directories because it also resets its own index.
  static final CacheManager _cacheManager = DefaultCacheManager();

  /// The disposable cache directories the app can safely clear.
  ///
  /// * The temporary directory — the platform cache dir, where
  ///   `flutter_cache_manager` also writes and where plugins drop scratch files.
  /// * The Android external cache directories, when the device exposes them.
  ///
  /// Documents/support directories are intentionally absent: they hold the
  /// offline content that must survive a cache clear.
  static Future<List<Directory>> cacheDirectories() async {
    final result = <Directory>[];

    try {
      result.add(await getTemporaryDirectory());
    } catch (_) {
      // No temporary directory available (e.g. tests): skip it.
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final external = await getExternalCacheDirectories();
        if (external != null) result.addAll(external);
      } catch (_) {
        // Devices without external storage: nothing extra to clear.
      }
    }

    return result;
  }

  /// Total size, in bytes, of every file below [dir] (recursive).
  ///
  /// Files that vanish mid-walk are ignored rather than aborting the total.
  @visibleForTesting
  static int measureDirectory(Directory dir) {
    if (!dir.existsSync()) return 0;

    var total = 0;
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += entity.lengthSync();
          } catch (_) {
            // Deleted between listing and measuring: not ours to count.
          }
        }
      }
    } catch (_) {
      // Unreadable directory: report what we could measure.
    }
    return total;
  }

  /// Deletes every entry *inside* [dir] (recursively) but keeps [dir] itself.
  ///
  /// Returns the number of top-level entries removed and how many failed, so
  /// the caller can report partial failures accurately instead of pretending
  /// the cache is empty.
  @visibleForTesting
  static Future<({int deleted, int failed})> clearDirectoryContents(
    Directory dir,
  ) async {
    if (!dir.existsSync()) return (deleted: 0, failed: 0);

    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      return (deleted: 0, failed: 1);
    }

    var deleted = 0;
    var failed = 0;
    for (final entity in entries) {
      try {
        await entity.delete(recursive: true);
        deleted++;
      } catch (_) {
        failed++;
      }
    }
    return (deleted: deleted, failed: failed);
  }

  /// Current size of every disposable cache location, in bytes.
  static Future<int> getCacheSize() async {
    var total = 0;
    for (final dir in await cacheDirectories()) {
      total += measureDirectory(dir);
    }
    return total;
  }

  /// Actually clears the cache and reports what happened.
  ///
  /// Steps: measure → evict in-memory decoded images → empty the disk cache
  /// managers → delete whatever remains in the cache directories → measure
  /// again. Nothing persistent is exposed here, so offline content survives.
  static Future<CacheClearResult> clearCache() async {
    final directories = await cacheDirectories();
    final before = await getCacheSize();

    // 1. Drop decoded images Flutter is holding in memory. Without this the
    //    next size read can appear unchanged because the in-memory layer is
    //    still alive.
    try {
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.clear();
      imageCache.clearLiveImages();
    } catch (_) {
      // No painting binding (tests): nothing to evict.
    }

    // 2. Empty the disk cache manager (images downloaded by cache_manager /
    //    cached_network_image). This also resets the manager's index so it does
    //    not hand out files that no longer exist.
    try {
      await _cacheManager.emptyCache();
    } catch (_) {
      // A locked store is handled by the directory sweep below.
    }

    // 3. Clear temporary cached posts (and any legacy SharedPreferences post
    //    copy + in-memory post list), while preserving persistent categories,
    //    settings, favorites, auth, and FCM registration.
    await OfflineCacheService.clearPostsCache();
    AdminService.clearLocalPostsCache();

    // 4. Sweep every disposable directory for anything left behind.
    var failed = 0;
    for (final dir in directories) {
      final outcome = await clearDirectoryContents(dir);
      failed += outcome.failed;
    }

    final after = await getCacheSize();
    final deleted = before > after ? before - after : 0;

    return CacheClearResult(
      bytesBefore: before,
      bytesDeleted: deleted,
      bytesRemaining: after,
      failedDeletions: failed,
      locations: directories.map((d) => d.path).toList(),
    );
  }

  /// Formats a byte count using binary (1024-based) units.
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';

    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var size = bytes.toDouble();
    var index = 0;
    while (size >= 1024 && index < suffixes.length - 1) {
      size /= 1024;
      index++;
    }
    return '${size.toStringAsFixed(2)} ${suffixes[index]}';
  }
}
