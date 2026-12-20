import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_discovery/services/cache_service.dart';

/// On-device verification of the real Clear Cache implementation.
///
/// Unlike the host unit tests, this runs inside the app process on the physical
/// Android device, so it exercises the *real* `getTemporaryDirectory()` and the
/// *real* plugin/SharedPreferences storage — proving the button's code path
/// actually deletes stored cache and leaves persistent data alone.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('clearCache deletes real on-device cache and keeps prefs',
      (tester) async {
    final tempDir = await getTemporaryDirectory();
    final cachePath = tempDir.path;

    // 1. Seed a sentinel file inside the real app cache directory so we can
    //    prove deletion of a file we control.
    final sentinel = File('$cachePath/boriif_cache_probe.bin');
    await sentinel.writeAsBytes(List<int>.filled(64 * 1024, 0));

    // 2. Seed a persistent preference that must survive the cache clear.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('boriif_persist_probe', 'keep-me');

    final before = await CacheService.getCacheSize();
    expect(before, greaterThan(0), reason: 'cache directory must not be empty');

    // 3. Clear (this is exactly what the Clear Cache button calls).
    final result = await CacheService.clearCache();

    // 4. The sentinel and the pre-existing cache must be gone.
    expect(sentinel.existsSync(), false,
        reason: 'a real cache file must be deleted');

    final after = await CacheService.getCacheSize();
    expect(after, lessThan(before), reason: 'reported cache size must drop');
    expect(result.bytesRemaining, lessThan(result.bytesBefore));

    // 5. Persistent preferences (offline content/settings) must survive.
    final reloaded = await SharedPreferences.getInstance();
    await reloaded.reload();
    expect(reloaded.getString('boriif_persist_probe'), 'keep-me',
        reason: 'persistent data must never be cleared');

    // Diagnostics for the run log.
    // ignore: avoid_print
    print('BORIIF_CACHE before=${result.bytesBefore} '
        'deleted=${result.bytesDeleted} after=${result.bytesRemaining} '
        'failures=${result.failedDeletions} dirs=${result.locations}');
  });
}
