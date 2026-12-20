import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_discovery/services/cache_service.dart';

/// Functional tests for the cache-clearing logic.
///
/// These exercise the *real* file-system behaviour of the helpers that
/// [CacheService.clearCache] is built from — measuring a directory tree and
/// deleting its contents — against temporary directories on the host. They
/// prove the deletion actually removes files (the previous implementation
/// reported success without removing anything) and that a non-cache
/// "documents" directory is left untouched.
void main() {
  group('CacheService.formatBytes', () {
    test('clamps non-positive values to zero', () {
      expect(CacheService.formatBytes(0), '0 B');
      expect(CacheService.formatBytes(-1), '0 B');
    });

    test('uses the correct binary unit at each boundary', () {
      expect(CacheService.formatBytes(512), '512.00 B');
      expect(CacheService.formatBytes(1023), '1023.00 B');
      expect(CacheService.formatBytes(1024), '1.00 KB');
      // Regression: the old heuristic jumped to MB too early and showed
      // 512000 bytes as "0.49 MB" instead of "500.00 KB".
      expect(CacheService.formatBytes(512000), '500.00 KB');
      expect(CacheService.formatBytes(1048576), '1.00 MB');
      expect(CacheService.formatBytes(1073741824), '1.00 GB');
    });
  });

  group('CacheService.measureDirectory', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('boriif_measure_');
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    test('sums files recursively and ignores directories', () async {
      await File('${root.path}${Platform.pathSeparator}a.bin')
          .writeAsBytes(List<int>.filled(100, 0));
      final nested = Directory('${root.path}${Platform.pathSeparator}sub')
        ..createSync();
      await File('${nested.path}${Platform.pathSeparator}b.bin')
          .writeAsBytes(List<int>.filled(250, 0));

      expect(CacheService.measureDirectory(root), 350);
    });

    test('returns 0 for a directory that does not exist', () {
      expect(
        CacheService.measureDirectory(Directory('${root.path}/missing')),
        0,
      );
    });
  });

  group('CacheService.clearDirectoryContents', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('boriif_clear_');
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    test('deletes every file and nested directory but keeps the root', () async {
      await File('${root.path}${Platform.pathSeparator}a.bin')
          .writeAsBytes(List<int>.filled(10, 0));
      final nested = Directory('${root.path}${Platform.pathSeparator}sub')
        ..createSync();
      await File('${nested.path}${Platform.pathSeparator}b.bin')
          .writeAsBytes(List<int>.filled(10, 0));

      final result = await CacheService.clearDirectoryContents(root);

      expect(result.failed, 0);
      expect(result.deleted, 2); // a.bin + the nested sub/ directory
      expect(root.existsSync(), true);
      expect(root.listSync().isEmpty, true);
      expect(CacheService.measureDirectory(root), 0);
    });

    test('is a no-op for a missing directory', () async {
      final result = await CacheService.clearDirectoryContents(
        Directory('${root.path}/missing'),
      );
      expect(result.deleted, 0);
      expect(result.failed, 0);
    });
  });

  group('cache clearing preserves persistent data', () {
    test('only the cache directory is swept; an offline documents dir survives',
        () async {
      final base = await Directory.systemTemp.createTemp('boriif_preserve_');
      try {
        final cacheDir = Directory('${base.path}${Platform.pathSeparator}cache')
          ..createSync();
        final documentsDir =
            Directory('${base.path}${Platform.pathSeparator}documents')
              ..createSync();

        await File('${cacheDir.path}${Platform.pathSeparator}img.bin')
            .writeAsBytes(List<int>.filled(2048, 0));
        final offlineFile =
            File('${documentsDir.path}${Platform.pathSeparator}offline_posts.json');
        await offlineFile.writeAsString('{"saved":true}');

        // Clear only the disposable cache directory, exactly as clearCache does.
        await CacheService.clearDirectoryContents(cacheDir);

        expect(CacheService.measureDirectory(cacheDir), 0);
        // The offline content the user depends on must be untouched.
        expect(offlineFile.existsSync(), true);
        expect(await offlineFile.readAsString(), '{"saved":true}');
      } finally {
        if (base.existsSync()) await base.delete(recursive: true);
      }
    });
  });
}
