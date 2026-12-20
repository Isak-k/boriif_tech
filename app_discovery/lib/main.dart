import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/theme/app_theme.dart';
import 'core/routing/app_router.dart';
import 'services/firebase_service.dart';
import 'services/cloudinary_service.dart';
import 'services/admin_service.dart';
import 'services/push_notification_service.dart';
import 'services/admin_gesture_service.dart';
import 'providers/auth_provider.dart';
import 'providers/post_provider.dart';
import 'providers/category_provider.dart';
import 'providers/admin_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/notification_provider.dart';
import 'core/constants/admin_constants.dart';
import 'core/ads/ad_manager.dart';
import 'features/home/screens/main_screen.dart';
import 'widgets/app_background.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Custom ErrorWidget builder so release mode renders an informative dark error screen instead of Flutter's blank grey box
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('=== FLUTTER ERROR ===: ${details.exceptionAsString()}');
  };

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFF06090E),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.cyanAccent, size: 48),
              const SizedBox(height: 16),
              const Text(
                'Something went wrong',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                details.exceptionAsString(),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  };

  // Firebase/Firestore must be ready before any provider reads it (auth session
  // restoration, real-time streams, admin authorization).
  await FirebaseService.initialize();

  // The remaining startup work is independent of one another, so run it
  // concurrently: total startup time becomes the slowest single task instead of
  // the sum of all of them. None of these weaken auth or admin authorization.
  final settingsProvider = SettingsProvider();
  await Future.wait<void>([
    CloudinaryService.loadConfig(),
    AdminConstants.loadPersistedAdmins(),
    AdminService.hydrateFromDisk(),
    settingsProvider.init(),
  ]);

  // Paint the first frame immediately. Ads, push notifications and the hidden
  // admin gesture are non-critical: they are started after the first frame so
  // they can never delay the UI. Each is idempotent and swallows its own errors.
  runApp(MyApp(settingsProvider: settingsProvider));

  WidgetsBinding.instance.addPostFrameCallback((_) {
    // Google Mobile Ads SDK. Widgets that show ads await this same future, so
    // starting it off the critical path is safe.
    AdManager.instance.initialize();

    // Wire FCM (permission, token registration, notification taps).
    PushNotificationService.instance.initialize(
      notificationsEnabled: settingsProvider.pushNotificationsEnabled,
    );

    // Wire the hidden administrator gesture (hardware volume keys). Opens the
    // existing Admin Login screen only; it grants no privileges.
    AdminGestureService.instance.initialize();
  });
}

class MyApp extends StatelessWidget {
  final SettingsProvider settingsProvider;

  const MyApp({super.key, required this.settingsProvider});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => PostProvider()),
        ChangeNotifierProvider(create: (_) => CategoryProvider()),
        ChangeNotifierProvider(create: (_) => AdminProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()..init()),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          return MaterialApp(
            title: 'Boriif Tech',
            navigatorKey: AppRouter.navigatorKey,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: settings.themeMode,
            home: const MainScreen(),
            onGenerateRoute: AppRouter.generateRoute,
            navigatorObservers: [AdminGestureRouteObserver()],
            debugShowCheckedModeBanner: false,
            builder: (context, child) {
              return AppBackground(
                child: child ?? const SizedBox(),
              );
            },
          );
        },
      ),
    );
  }
}
