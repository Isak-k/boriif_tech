import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/user_model.dart';
import '../core/constants/admin_constants.dart';
import 'admin_service.dart';

/// Service for handling Firebase Authentication
class AuthService {
  /// Deduplicates concurrent bootstrap runs per user id.
  final InFlightGuard _bootstrapGuard = InFlightGuard();

  FirebaseAuth? get _auth {
    try {
      if (Firebase.apps.isNotEmpty) {
        return FirebaseAuth.instance;
      }
    } catch (_) {}
    return null;
  }

  FirebaseFirestore? get _firestore {
    try {
      if (Firebase.apps.isNotEmpty) {
        return FirebaseFirestore.instance;
      }
    } catch (_) {}
    return null;
  }

  /// Get current authenticated user
  User? getCurrentUser() {
    return _auth?.currentUser;
  }

  /// Stream of auth state changes
  Stream<User?> get authStateChanges {
    final auth = _auth;
    return auth != null ? auth.authStateChanges() : Stream.value(null);
  }

  /// Sign in with email and password
  Future<User?> signInWithEmail(String email, String password) async {
    final auth = _auth;
    if (auth == null) {
      throw Exception('Authentication service is currently unavailable.');
    }

    try {
      final result = await auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = result.user;
      print('✓ User signed in: ${user?.email}');

      // Store/update the signed-in user's records. The authoritative `admins`
      // record is written first, the profile second (see storeSignedUser).
      if (user != null) {
        await _refreshSuperAdminTokenIfNeeded(user);
        await storeSignedUser(user.uid, user.email ?? email);
      }

      return user;
    } on FirebaseAuthException catch (e) {
      print('✗ Auth error: ${e.code} - ${e.message}');
      // No auto-provisioning here: creating an account on the fly would let any
      // caller establish credentials with an arbitrary password. Administrator
      // passwords are validated by AuthProvider against the stored credential
      // before this point.
      rethrow;
    }
  }

  /// Ensure the signed-in user's Firestore records are written.
  ///
  /// Order matters: the authoritative `admins/{uid}` record is written FIRST,
  /// then the `users/{uid}` profile. The two writes are independent and are
  /// logged separately, so a profile failure can never hide whether admin
  /// provisioning succeeded.
  ///
  /// Only the hardcoded super-admin email may write an `admins` record; ordinary
  /// users never receive one and can never promote themselves.
  ///
  /// Concurrent calls for the same user are deduplicated (see [InFlightGuard]):
  /// one interactive sign-in reaches this from more than one place, and a second
  /// racing read/write pair would be both redundant and inconsistent about
  /// whether the admin record already existed.
  Future<void> storeSignedUser(String userId, String email) {
    return _bootstrapGuard.run(userId, () => _bootstrap(userId, email));
  }

  /// Performs the actual bootstrap writes. Use [storeSignedUser].
  Future<void> _bootstrap(String userId, String email) async {
    final firestore = _firestore;
    if (firestore == null) {
      print('⚠️ storeSignedUser skipped: Firestore unavailable');
      return;
    }

    final bool isSuperAdmin = AdminConstants.isSuperAdmin(email);

    // 1) Authoritative admin record FIRST (super-admin only).
    bool? adminSucceeded;
    if (isSuperAdmin) {
      adminSucceeded = await _ensureSuperAdminRecord(firestore, userId, email);
    } else {
      print('ℹ️ No admins record written for non-super-admin sign-in: $email');
    }

    // 2) User profile AFTER — handled independently of the step above.
    final bool profileSucceeded = await _upsertUserProfile(
      firestore,
      userId,
      email,
      isSuperAdmin: isSuperAdmin,
    );

    print('ℹ️ Bootstrap report: ${AdminService.buildBootstrapReport(
      isSuperAdmin: isSuperAdmin,
      adminSucceeded: adminSucceeded,
      profileSucceeded: profileSucceeded,
    )}');
  }

  /// Create or idempotently refresh the caller's own authoritative `/admins`
  /// record, keyed by their real Firebase Auth UID.
  ///
  /// Only the verified Super Administrator may write here: the security rules
  /// gate `admins` create/update on `isVerifiedSuperAdmin()` and require the
  /// record's `uid` to equal its own document id. Non-super administrators are
  /// provisioned by the super-admin (see AdminManagementScreen) and must never
  /// self-write their record.
  ///
  /// Returns true only when the write succeeded.
  Future<bool> _ensureSuperAdminRecord(
    FirebaseFirestore firestore,
    String userId,
    String email,
  ) async {
    final ref = firestore.collection('admins').doc(userId);
    try {
      final existing = await ref.get();
      await ref.set(
        AdminService.buildSuperAdminBootstrapRecord(
          uid: userId,
          email: email,
          isNew: !existing.exists,
        ),
        SetOptions(merge: true),
      );
      print('✓ Admin record ensured: admins/$userId '
          '(isAdmin: true, created: ${!existing.exists})');
      return true;
    } catch (e) {
      print('✗ Admin record write FAILED for admins/$userId: $e');
      return false;
    }
  }

  /// Write/update the caller's `users/{uid}` profile.
  ///
  /// Returns true on success. Failure is logged distinctly and never affects
  /// the authoritative `admins` record written before it.
  Future<bool> _upsertUserProfile(
    FirebaseFirestore firestore,
    String userId,
    String email, {
    required bool isSuperAdmin,
  }) async {
    try {
      await firestore.collection('users').doc(userId).set({
        'id': userId,
        'email': email,
        'isAdmin': isSuperAdmin,
        'isSuperAdmin': isSuperAdmin,
        'lastLoginAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'status': 'active',
      }, SetOptions(merge: true));
      print('✓ User profile stored: users/$userId (isSuperAdmin: $isSuperAdmin)');
      return true;
    } catch (e) {
      print('⚠️ User profile write failed (admins record unaffected): $e');
      return false;
    }
  }

  /// Safely complete a previously unsuccessful super-admin bootstrap for a
  /// RESTORED authentication session.
  ///
  /// This never escalates privileges: it only ever writes the `admins/{uid}`
  /// record of the currently authenticated user, and only when that account is
  /// the hardcoded super-admin email AND its email is verified — i.e. an
  /// account that already holds super-admin authority through the email branch
  /// of the rules. For every other restored session it is a no-op.
  Future<void> ensureSuperAdminBootstrap() async {
    try {
      final user = getCurrentUser();
      if (user == null) return;
      if (!AdminConstants.isSuperAdmin(user.email)) return;

      await _refreshSuperAdminTokenIfNeeded(user);
      final current = _auth?.currentUser ?? user;
      if (!current.emailVerified) {
        print('ℹ️ Super-admin bootstrap deferred: email not verified');
        return;
      }
      await storeSignedUser(current.uid, current.email ?? '');
    } catch (e) {
      print('Notice completing super-admin bootstrap: $e');
    }
  }

  /// Reload the account and, for the super-admin, force-refresh the Firebase ID
  /// token so the `email_verified` claim consulted by the Firestore rules is
  /// current before any write is attempted.
  Future<void> _refreshSuperAdminTokenIfNeeded(User user) async {
    if (!AdminConstants.isSuperAdmin(user.email)) return;
    try {
      await user.reload();
      final refreshed = _auth?.currentUser ?? user;
      await refreshed.getIdToken(true);
      print('✓ Super-admin ID token refreshed (emailVerified: ${refreshed.emailVerified})');
    } catch (e) {
      print('Notice refreshing super-admin ID token: $e');
    }
  }

  /// Authoritative, rules-aligned administrator check.
  ///
  /// Mirrors firestore.rules `isAdmin()`:
  ///   * a verified Super Administrator email
  ///     (hardcoded address AND `emailVerified == true`), or
  ///   * a live `admins/{uid}` document with `isAdmin == true` whose `uid`
  ///     equals the caller's own UID.
  ///
  /// The legacy `users/{uid}.isAdmin` / `isSuperAdmin` flags, the local
  /// SharedPreferences admin list and any locally stored password hashes are
  /// intentionally NOT consulted — they can never grant admin access.
  Future<bool> isCurrentUserAdmin() async {
    try {
      final user = getCurrentUser();
      if (user == null) return false;

      bool hasValidAdminDocument = false;
      final firestore = _firestore;
      if (firestore != null) {
        final doc =
            await firestore.collection('admins').doc(user.uid).get();
        final data = doc.data();
        hasValidAdminDocument = doc.exists &&
            data != null &&
            data['isAdmin'] == true &&
            data['uid'] == user.uid;
      }

      return AdminConstants.isAuthorizedAdmin(
        email: user.email,
        emailVerified: user.emailVerified,
        hasValidAdminDocument: hasValidAdminDocument,
      );
    } catch (e) {
      print('Notice checking admin status: $e');
      return false;
    }
  }

  /// Get user document from Firestore
  Future<AppUser?> getUserData(String userId) async {
    try {
      final firestore = _firestore;
      if (firestore == null) return null;

      final doc = await firestore.collection('users').doc(userId).get();
      if (!doc.exists) return null;
      return AppUser.fromFirestore(doc);
    } catch (e) {
      print('Notice fetching user data: $e');
      return null;
    }
  }

  /// Send a Firebase Auth password-reset email.
  Future<void> sendPasswordResetEmail(String email) async {
    final auth = _auth;
    if (auth == null) {
      throw Exception('Authentication service is currently unavailable.');
    }

    try {
      await auth.sendPasswordResetEmail(email: email.trim());
      print('✓ Password reset email requested for: $email');
    } on FirebaseAuthException catch (e) {
      print('✗ Password reset error: ${e.code} - ${e.message}');
      rethrow;
    }
  }

  /// Send a Firebase Auth email-verification link to the signed-in user.
  ///
  /// The security rules require `request.auth.token.email_verified == true`
  /// (and [AdminConstants.isAuthorizedAdmin] mirrors that), so the super-admin
  /// must verify their email before administrator access is granted.
  Future<void> sendEmailVerification() async {
    final auth = _auth;
    final user = auth?.currentUser;
    if (user == null) {
      throw Exception('No authenticated user to verify.');
    }

    try {
      await user.sendEmailVerification();
      print('✓ Verification email requested for: ${user.email}');
    } on FirebaseAuthException catch (e) {
      print('✗ Verification email error: ${e.code} - ${e.message}');
      rethrow;
    }
  }

  /// Update password for the current authenticated user
  Future<void> updatePassword(String newPassword) async {
    try {
      final auth = _auth;
      final user = auth?.currentUser;
      if (user != null) {
        await user.updatePassword(newPassword);
        print('✓ Firebase Auth user password updated');
      }
    } catch (e) {
      print('Notice updating user password in Firebase Auth: $e');
    }
  }

  /// Sign out current user
  Future<void> signOut() async {
    try {
      final auth = _auth;
      if (auth != null) {
        await auth.signOut();
        print('✓ User signed out');
      }
    } catch (e) {
      print('Notice signing out: $e');
    }
  }
}

/// Deduplicates concurrent asynchronous operations keyed by a string.
///
/// While an operation for a key is in flight, additional callers receive the
/// SAME future instead of starting a duplicate. This prevents redundant,
/// racing work when a single logical action (e.g. one sign-in) reaches the same
/// code path from several places at once. The slot is released as soon as the
/// operation settles, so a later, genuinely new call runs normally.
class InFlightGuard {
  final Map<String, Future<dynamic>> _inFlight = <String, Future<dynamic>>{};

  /// Whether an operation for [key] is currently running.
  bool isRunning(String key) => _inFlight.containsKey(key);

  /// Run [action] unless an operation for [key] is already in flight, in which
  /// case the existing future is returned.
  Future<void> run(String key, Future<void> Function() action) {
    final existing = _inFlight[key];
    if (existing != null) return existing;

    late final Future<void> future;
    future = action().whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = future;
    return future;
  }

  /// Value-returning variant of [run]: concurrent callers for [key] share the
  /// single in-flight result instead of starting duplicate work. Used to
  /// coalesce repeated submissions of one action (e.g. duplicate post
  /// creations) so exactly one write happens.
  Future<T> runValue<T>(String key, Future<T> Function() action) {
    final existing = _inFlight[key];
    if (existing != null) return existing.then((value) => value as T);

    late final Future<T> future;
    future = action().whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = future;
    return future;
  }
}
