import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';

/// Centralized constants and NON-authoritative local helpers for the
/// administrator experience.
///
/// SECURITY: nothing in this class grants administrator privileges. The
/// authoritative client decision mirrors the Firestore rules and lives in
/// [isAuthorizedAdmin] (used by AuthService.isCurrentUserAdmin). The local
/// SharedPreferences list below is only used to render the management screen
/// while offline and must never be treated as an authorization source.
class AdminConstants {
  /// The primary super-administrator email.
  ///
  /// Kept in sync with firestore.rules `isVerifiedSuperAdmin()`.
  static const String superAdminEmail = 'hisakkedi@gmail.com';

  /// Default pre-authorized admin emails (static, compile-time only).
  static const List<String> defaultAdminEmails = [superAdminEmail];

  /// Emails remembered locally for the management screen ONLY. Never an
  /// authorization source.
  static List<String> _dynamicAdminEmails = [];

  /// Whether an email is the hardcoded Super Administrator address.
  ///
  /// Email-only check: it says nothing about verification or the `admins`
  /// document. Use [isAuthorizedAdmin] for authorization decisions.
  static bool isSuperAdmin(String? email) {
    if (email == null) return false;
    return email.trim().toLowerCase() == superAdminEmail.toLowerCase();
  }

  /// Rules-aligned client authorization decision.
  ///
  /// Mirrors firestore.rules `isAdmin()`:
  ///   (verified super-admin email) OR (a valid `admins/{uid}` document).
  ///
  /// [hasValidAdminDocument] must already encode the `admins/{uid}` checks
  /// (`exists && isAdmin == true && uid == caller uid`).
  ///
  /// The legacy `users/{uid}.isAdmin` / `users/{uid}.isSuperAdmin` flags, the
  /// local SharedPreferences admin list and any locally stored password hashes
  /// are deliberately NOT inputs here — they can never grant admin access.
  static bool isAuthorizedAdmin({
    required String? email,
    required bool emailVerified,
    required bool hasValidAdminDocument,
  }) {
    return (emailVerified && isSuperAdmin(email)) || hasValidAdminDocument;
  }

  /// Generate an opaque placeholder password for a newly provisioned
  /// administrator account.
  ///
  /// It is never stored, logged or revealed; the administrator replaces it via
  /// Firebase's password-setup (reset) email before first use.
  static String generatePlaceholderPassword() {
    final random = Random.secure();
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%^&*-_';
    return List.generate(28, (_) => chars[random.nextInt(chars.length)]).join();
  }

  /// Load the locally remembered (display-only) administrator emails.
  static Future<void> loadPersistedAdmins() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _dynamicAdminEmails = prefs.getStringList('dynamic_admin_emails') ?? [];
    } catch (_) {}
  }

  /// Remember an email locally so the management screen can list it offline.
  ///
  /// Gated on the super-admin and grants NO privileges: administrator access is
  /// decided solely by the Firestore `admins/{uid}` record.
  static Future<bool> addAdmin(String email, {required String requestedBy}) async {
    if (!isSuperAdmin(requestedBy)) return false;
    final normalized = email.trim().toLowerCase();
    if (!_dynamicAdminEmails.contains(normalized)) {
      _dynamicAdminEmails.add(normalized);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('dynamic_admin_emails', _dynamicAdminEmails);
    }
    return true;
  }

  /// Forget a locally remembered email (display only). Cannot remove the
  /// super-admin. Grants/revokes NO privileges.
  static Future<bool> removeAdmin(String email, {required String requestedBy}) async {
    if (!isSuperAdmin(requestedBy)) return false;
    final normalized = email.trim().toLowerCase();
    if (normalized == superAdminEmail.toLowerCase()) return false;
    _dynamicAdminEmails.remove(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('dynamic_admin_emails', _dynamicAdminEmails);
    return true;
  }

  /// All emails shown in the management list (display only, never an
  /// authority).
  static List<String> getAllAdminEmails() {
    return <String>{
      superAdminEmail,
      ...defaultAdminEmails,
      ..._dynamicAdminEmails,
    }.toList();
  }
}
