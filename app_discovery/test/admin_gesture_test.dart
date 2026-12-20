import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_discovery/services/admin_gesture_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AdminVolumeGesture', () {
    AdminVolumeGesture build(void Function() onCompleted) =>
        AdminVolumeGesture(onCompleted: onCompleted);

    test('completes the max → zero → max sequence within the window', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      expect(gesture.stage, AdminGestureStage.reachedMax);

      gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
      expect(gesture.stage, AdminGestureStage.reachedZero);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      expect(completed, 1);
      expect(gesture.stage, AdminGestureStage.idle);

      gesture.reset();
    });

    test('does not start until the volume actually reaches maximum', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 4, maxVolume: 10);
      expect(gesture.stage, AdminGestureStage.idle);

      gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
      expect(gesture.stage, AdminGestureStage.idle);

      gesture.handle(volumeUp: true, volume: 6, maxVolume: 10);
      expect(completed, 0);

      gesture.reset();
    });

    test('a segment that does not reach its limit does not advance', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10); // stage 1
      gesture.handle(volumeUp: false, volume: 3, maxVolume: 10); // not zero
      expect(gesture.stage, AdminGestureStage.reachedMax);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10); // still stage 1
      expect(gesture.stage, AdminGestureStage.reachedMax);
      expect(completed, 0);

      gesture.reset();
    });

    test('a final press that does not reach maximum never completes', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
      gesture.handle(volumeUp: true, volume: 7, maxVolume: 10);

      expect(completed, 0);
      gesture.reset();
    });

    test('reset discards partial progress', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      gesture.reset();

      gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);

      expect(completed, 0);
      gesture.reset();
    });

    test('a rapid double completion only fires once (cooldown)', () {
      var completed = 0;
      final gesture = build(() => completed++);

      void fullCycle() {
        gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
        gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
        gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      }

      fullCycle();
      fullCycle();

      expect(completed, 1);
      gesture.reset();
    });

    testWidgets('the sequence expires when it takes longer than the window',
        (tester) async {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      expect(gesture.stage, AdminGestureStage.reachedMax);

      await tester.pump(const Duration(seconds: 11));
      expect(gesture.stage, AdminGestureStage.idle);

      // The late segments can no longer complete the gesture.
      gesture.handle(volumeUp: false, volume: 0, maxVolume: 10);
      gesture.handle(volumeUp: true, volume: 10, maxVolume: 10);
      expect(completed, 0);

      gesture.reset();
    });

    test('a stream with no usable maximum is ignored', () {
      var completed = 0;
      final gesture = build(() => completed++);

      gesture.handle(volumeUp: true, volume: 0, maxVolume: 0);
      expect(gesture.stage, AdminGestureStage.idle);

      gesture.reset();
    });
  });

  group('VolumeStreamTracker', () {
    test('identifies the stream the keys actually changed', () {
      final tracker = VolumeStreamTracker();

      tracker.resolve({
        'music': const StreamVolume(volume: 5, maxVolume: 15),
        'ring': const StreamVolume(volume: 7, maxVolume: 7),
      });

      final stream = tracker.resolve({
        'music': const StreamVolume(volume: 6, maxVolume: 15),
        'ring': const StreamVolume(volume: 7, maxVolume: 7),
      });

      expect(stream, 'music');
      expect(tracker.controlledStream, 'music');
    });

    test('defaults to the music stream before anything changes', () {
      final tracker = VolumeStreamTracker();
      final stream = tracker.resolve({
        'music': const StreamVolume(volume: 5, maxVolume: 15),
        'ring': const StreamVolume(volume: 7, maxVolume: 7),
      });

      expect(stream, VolumeStreamTracker.defaultStream);
    });

    test('reset forgets the previously resolved stream', () {
      final tracker = VolumeStreamTracker();
      tracker.resolve({'music': const StreamVolume(volume: 1, maxVolume: 9)});
      tracker.resolve({'music': const StreamVolume(volume: 2, maxVolume: 9)});
      expect(tracker.controlledStream, 'music');

      tracker.reset();
      expect(tracker.controlledStream, isNull);
    });
  });

  group('Hidden Admin Login wiring', () {
    test('the Android host exposes the volume-gesture channel', () {
      final activity = File(
        'android/app/src/main/kotlin/com/boriiftech/app/MainActivity.kt',
      ).readAsStringSync();

      expect(activity.contains('boriif/admin_gesture'), true);
      expect(activity.contains('KEYCODE_VOLUME_UP'), true);
      expect(activity.contains('KEYCODE_VOLUME_DOWN'), true);
      // Normal volume behaviour is preserved: the event is never swallowed.
      expect(activity.contains('return super.dispatchKeyEvent(event)'), true);
    });

    test('the gesture does not require any new Android permission', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

      expect(manifest.contains('POST_NOTIFICATIONS'), true);
      expect(manifest.contains('BIND_ACCESSIBILITY_SERVICE'), false);
      expect(manifest.contains('SYSTEM_ALERT_WINDOW'), false);
    });

    test('there is no visible Admin Login entry left in the profile screen', () {
      final profile = File(
        'lib/features/profile/screens/profile_screen.dart',
      ).readAsStringSync();

      expect(profile.contains('AppRouter.adminLogin'), false);
    });

    test('the gesture routes to Admin Login without granting privileges', () {
      final service =
          File('lib/services/admin_gesture_service.dart').readAsStringSync();

      expect(service.contains('AppRouter.adminLogin'), true);
      // It must never touch authentication or authorization.
      expect(service.contains('signIn'), false);
      expect(service.contains('isAdmin ='), false);
      expect(service.contains('SharedPreferences'), false);
    });
  });
}
