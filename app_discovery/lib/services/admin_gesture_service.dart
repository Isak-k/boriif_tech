import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/routing/app_router.dart';

/// Method channel used by the Android host to report hardware volume-key
/// presses. See `MainActivity.dispatchKeyEvent` (Kotlin).
const MethodChannel adminGestureChannel =
    MethodChannel('boriif/admin_gesture');

/// Snapshot of a single audio stream's volume, as reported by the host.
class StreamVolume {
  const StreamVolume({required this.volume, required this.maxVolume});

  final int volume;
  final int maxVolume;
}

/// Works out which audio stream the hardware volume keys actually control.
///
/// Android routes the keys to the active stream, which varies by device and
/// state, so the host reports every plausible stream and this tracker picks the
/// one whose level the user is really changing.
class VolumeStreamTracker {
  static const String defaultStream = 'music';

  String? _controlled;
  final Map<String, int> _previous = <String, int>{};

  /// The stream last observed to be under the hardware keys' control, if any.
  String? get controlledStream => _controlled;

  /// Returns the stream the keys control given the latest [readings].
  String resolve(Map<String, StreamVolume> readings) {
    final changed = <String>[];
    for (final entry in readings.entries) {
      final before = _previous[entry.key];
      if (before != null && before != entry.value.volume) {
        changed.add(entry.key);
      }
    }

    if (changed.length == 1) {
      _controlled = changed.single;
    } else if (changed.isNotEmpty) {
      _controlled = changed.first;
    }

    _previous
      ..clear()
      ..addAll(<String, int>{
        for (final entry in readings.entries) entry.key: entry.value.volume,
      });

    return _controlled ?? defaultStream;
  }

  void reset() {
    _controlled = null;
    _previous.clear();
  }
}

/// The three stages of the hidden administrator gesture.
enum AdminGestureStage { idle, reachedMax, reachedZero }

/// Pure, side-effect-free state machine for the hidden administrator gesture.
///
/// The gesture is:
///   1. Volume Up until the key-controlled stream is at its maximum,
///   2. Volume Down until it is at zero,
///   3. Volume Up until it is at maximum again.
///
/// The whole sequence must finish within [window]; otherwise the progress is
/// dropped. It never changes the volume itself — it only observes levels the
/// Android host reports after the system has already applied the key press.
class AdminVolumeGesture {
  AdminVolumeGesture({
    required this.onCompleted,
    this.window = const Duration(seconds: 10),
    this.cooldown = const Duration(seconds: 2),
  });

  /// Invoked once the full sequence has been observed.
  final VoidCallback onCompleted;

  /// Maximum time the whole sequence may take.
  final Duration window;

  /// Minimum gap between two completions, guarding against a single long
  /// key-hold firing more than once.
  final Duration cooldown;

  AdminGestureStage _stage = AdminGestureStage.idle;
  Timer? _timer;
  DateTime? _lastCompletedAt;

  AdminGestureStage get stage => _stage;

  /// Feeds one observed volume-key press.
  void handle({
    required bool volumeUp,
    required int volume,
    required int maxVolume,
  }) {
    if (maxVolume <= 0) return;

    final atMax = volume >= maxVolume;
    final atZero = volume <= 0;

    switch (_stage) {
      case AdminGestureStage.idle:
        if (volumeUp && atMax) {
          _stage = AdminGestureStage.reachedMax;
          _restartWindow();
        }
      case AdminGestureStage.reachedMax:
        if (!volumeUp && atZero) {
          _stage = AdminGestureStage.reachedZero;
        }
      case AdminGestureStage.reachedZero:
        if (volumeUp && atMax) {
          _complete();
        }
    }
  }

  void _restartWindow() {
    _timer?.cancel();
    _timer = Timer(window, reset);
  }

  void _complete() {
    reset();
    final now = DateTime.now();
    final previous = _lastCompletedAt;
    if (previous != null && now.difference(previous) < cooldown) return;
    _lastCompletedAt = now;
    onCompleted();
  }

  /// Drops any partial progress. Safe to call at any time.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _stage = AdminGestureStage.idle;
  }
}

/// Records the name of the topmost route so the gesture never stacks a second
/// Admin Login screen on top of an already-open one, and so partial gesture
/// progress is discarded whenever the user navigates.
class AdminGestureRouteObserver extends NavigatorObserver {
  static String? currentRouteName;

  void _enter(Route<dynamic> route) {
    currentRouteName = route.settings.name ?? currentRouteName;
    AdminGestureService.instance.resetGesture();
  }

  void _exit(Route<dynamic>? previousRoute) {
    currentRouteName = previousRoute?.settings.name ?? currentRouteName;
    AdminGestureService.instance.resetGesture();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _enter(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exit(previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exit(previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    currentRouteName = newRoute?.settings.name ?? currentRouteName;
    AdminGestureService.instance.resetGesture();
  }
}

/// Detects the hidden administrator gesture and opens the existing Admin Login
/// screen.
///
/// SECURITY: this service only navigates. It never signs anyone in, never
/// grants administrator privileges, never creates a session and never consults
/// a locally stored flag. Authorization stays entirely with Firebase
/// Authentication and the Firestore `admins` records.
class AdminGestureService with WidgetsBindingObserver {
  AdminGestureService._();
  static final AdminGestureService instance = AdminGestureService._();

  static const String _volumeKeyMethod = 'onVolumeKey';

  final VolumeStreamTracker _tracker = VolumeStreamTracker();
  late final AdminVolumeGesture _gesture =
      AdminVolumeGesture(onCompleted: _openAdminLogin);

  bool _initialized = false;

  /// Attaches the host channel and lifecycle observer. Safe to call once.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    WidgetsBinding.instance.addObserver(this);
    try {
      adminGestureChannel.setMethodCallHandler(_handleHostCall);
    } catch (_) {
      // No host channel (e.g. tests): the gesture simply stays unavailable.
    }
  }

  Future<void> _handleHostCall(MethodCall call) async {
    if (call.method != _volumeKeyMethod) return;

    final arguments = call.arguments;
    if (arguments is! Map) return;

    final key = arguments['key'];
    final rawStreams = arguments['streams'];
    if (key is! String || rawStreams is! Map) return;

    final readings = <String, StreamVolume>{};
    for (final entry in rawStreams.entries) {
      final name = entry.key;
      final value = entry.value;
      if (name is! String || value is! Map) continue;
      final volume = value['volume'];
      final max = value['max'];
      if (volume is int && max is int && max > 0) {
        readings[name] = StreamVolume(volume: volume, maxVolume: max);
      }
    }
    if (readings.isEmpty) return;

    final stream = _tracker.resolve(readings);
    final reading = readings[stream];
    if (reading == null) return;

    _gesture.handle(
      volumeUp: key == 'up',
      volume: reading.volume,
      maxVolume: reading.maxVolume,
    );
  }

  void _openAdminLogin() {
    final current = AdminGestureRouteObserver.currentRouteName;
    if (current == AppRouter.adminLogin || current == AppRouter.adminDashboard) {
      return;
    }

    final navigator = AppRouter.navigatorKey.currentState;
    if (navigator == null) return;
    navigator.pushNamed(AppRouter.adminLogin);
  }

  /// Discards partial gesture progress (used on navigation).
  void resetGesture() => _gesture.reset();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The gesture is a foreground-only affordance: drop any partial progress
    // when the app leaves the foreground so it can never complete later, and
    // re-learn which stream the keys control.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _gesture.reset();
      _tracker.reset();
    }
  }
}
