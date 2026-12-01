import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/routing/app_router.dart';
import 'notification_repository.dart';

/// Android notification channel used for published-post announcements.
///
/// Must stay in sync with the channel id the trusted sender (Notification
/// Worker) sets on each FCM message (`android.notification.channel_id`) and with
/// `com.google.firebase.messaging.default_notification_channel_id` in
/// AndroidManifest.xml, so background and foreground notifications land in the
/// same channel.
const String boriifNotificationChannelId = 'boriif_announcements';
const String boriifNotificationChannelName = 'Boriif Tech announcements';
const String boriifNotificationChannelDescription =
    'Alerts when Boriif Tech publishes a new post.';

/// Data key carrying the post id inside every FCM message.
const String _postIdKey = 'postId';

/// Runs when a message arrives while the app is backgrounded or terminated.
///
/// FCM renders `notification`-type messages itself, so nothing else is required
/// here. The handler must be a top-level function so it can run in its own
/// isolate.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // The OS still displays the notification regardless.
  }
}

/// Owns this device's push-notification lifecycle for publish announcements.
///
/// Responsibilities:
/// - register the background handler,
/// - create the Android channel and request notification permission (Android 13+),
/// - obtain, persist and refresh the FCM registration token,
/// - display foreground messages through [FlutterLocalNotificationsPlugin],
/// - navigate to the exact post when a notification is tapped.
///
/// Everything is best-effort: if any step fails (for example the token write is
/// denied until the Firestore rule is deployed) the app keeps working and the
/// failure is only logged.
class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  final NotificationRepository _repository = NotificationRepository();

  bool _initialized = false;
  String? _token;

  /// The most recently obtained FCM registration token, if any.
  String? get token => _token;

  /// Wires FCM up. Safe to call once, from `main()`; never throws.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      // Must be registered before the app is fully up for terminated messages.
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      await _initLocalNotifications();
      await _requestPermission();

      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

      final messaging = FirebaseMessaging.instance;
      _token = await messaging.getToken();
      await _registerToken(_token);

      // Re-register whenever FCM rotates the token.
      messaging.onTokenRefresh.listen((token) {
        _token = token;
        _registerToken(token);
      });

      // App launched from a terminated state by tapping a notification.
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleNotificationTap(initial);
        });
      }
    } catch (error) {
      debugPrint('Notice initializing push notifications: $error');
    }
  }

  Future<void> _initLocalNotifications() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);

    await _local.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        final postId = response.payload?.trim();
        if (postId != null && postId.isNotEmpty) {
          _navigateToPost(postId);
        }
      },
    );

    // Create the channel up front so background pushes delivered before any
    // foreground message still land in a configured, high-importance channel.
    await _local
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            boriifNotificationChannelId,
            boriifNotificationChannelName,
            description: boriifNotificationChannelDescription,
            importance: Importance.high,
          ),
        );
  }

  Future<void> _requestPermission() async {
    // On Android 13+ this raises the POST_NOTIFICATIONS runtime prompt.
    await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final notification = message.notification;
    final postId = _postIdFrom(message);
    if (notification == null || postId == null) return;

    try {
      await _local.show(
        postId.hashCode & 0x7fffffff,
        notification.title,
        notification.body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            boriifNotificationChannelId,
            boriifNotificationChannelName,
            channelDescription: boriifNotificationChannelDescription,
            importance: Importance.high,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
          ),
        ),
        payload: postId,
      );
    } catch (error) {
      debugPrint('Notice displaying foreground notification: $error');
    }
  }

  void _handleNotificationTap(RemoteMessage message) {
    final postId = _postIdFrom(message);
    if (postId != null) _navigateToPost(postId);
  }

  Future<void> _registerToken(String? token) async {
    final value = token?.trim();
    if (value == null || value.isEmpty) return;

    try {
      await _repository.saveToken(value, platform: _platformName());
    } catch (error) {
      // Expected until the owner-scoped fcmTokens rule is deployed.
      debugPrint('Notice registering push token: $error');
    }
  }

  String? _postIdFrom(RemoteMessage message) {
    final raw = message.data[_postIdKey]?.toString().trim();
    if (raw != null && raw.isNotEmpty) return raw;
    return null;
  }

  void _navigateToPost(String postId) {
    final navigator = AppRouter.navigatorKey.currentState;
    if (navigator == null) return;
    navigator.pushNamed(AppRouter.postDetails, arguments: postId);
  }

  String _platformName() {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }
}
