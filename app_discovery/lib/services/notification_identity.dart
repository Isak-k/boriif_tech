import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

/// Establishes a stable, per-install identity used to scope notification
/// read-state to a single device.
///
/// Boriif Tech has no end-user sign-in requirement, so the app signs in
/// **anonymously**: Firebase Auth issues a persistent uid for the installation
/// and that uid owns the `users/{uid}/notificationReads` records. If the
/// Anonymous provider is not enabled in the Firebase Console the helper returns
/// `null` and the app keeps working — only the read markers become unavailable.
class NotificationIdentity {
  static Future<String?>? _pending;

  /// Returns the current Firebase uid, signing in anonymously when needed.
  static Future<String?> ensureUid() {
    final auth = _auth;
    if (auth == null) return Future<String?>.value(null);

    final existing = auth.currentUser;
    if (existing != null) return Future<String?>.value(existing.uid);

    return _pending ??= _signInAnonymously(auth).whenComplete(() {
      _pending = null;
    });
  }

  static Future<String?> _signInAnonymously(FirebaseAuth auth) async {
    try {
      final credential = await auth.signInAnonymously();
      return credential.user?.uid;
    } catch (e) {
      print('Notice establishing an anonymous notification identity: $e');
      return null;
    }
  }

  static FirebaseAuth? get _auth {
    try {
      if (Firebase.apps.isNotEmpty) return FirebaseAuth.instance;
    } catch (_) {}
    return null;
  }
}
