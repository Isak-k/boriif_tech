import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/constants/admin_constants.dart';

/// Result of an [AccountDeletionService.deleteOwnAccount] call.
///
/// [success] is only true when every Firestore cleanup step AND the Firebase
/// Authentication user deletion succeeded. When [success] is false the
/// administrator's Auth account was NOT deleted and they can retry safely.
///
/// [warnings] are non-fatal partial-cleanup messages returned by the Worker
/// (e.g. a sub-collection document that could not be reached). They are logged
/// but do not prevent marking the deletion as complete.
class AccountDeletionResult {
  const AccountDeletionResult({
    required this.success,
    this.errorMessage,
    this.warnings = const <String>[],
  });

  final bool success;
  final String? errorMessage;
  final List<String> warnings;
}

/// Orchestrates Google Play-compliant administrator account deletion.
///
/// Security model:
/// - The caller re-authenticates with Firebase before this service is invoked,
///   so the credential is fresh when the Worker independently re-verifies the
///   attached ID token.
/// - A fresh Firebase ID token is attached as a Bearer token so the Worker can
///   independently verify the caller's identity and authorization.
/// - The Worker derives the UID to delete exclusively from its own verified JWT
///   claims — the client never provides a UID, preventing cross-account attacks.
/// - The super-admin email is explicitly blocked on both the client and the
///   Worker side (case-insensitive on both).
///
/// Worker contract (two-phase, all-or-nothing):
/// - Phase 1: Firestore cleanup of users/{uid}/fcmTokens/*,
///   users/{uid}/notificationReads/*, users/{uid} and admins/{uid}. Every step
///   is individually idempotent (404 = already gone).
/// - Phase 2: the Firebase Authentication user record is deleted via the
///   Identity Toolkit admin REST API, and ONLY after Phase 1 fully succeeded.
///
/// Consequences for this client:
/// - `success == true` means the account and ALL associated records are gone.
/// - `firestore_cleanup_failed` means the Auth record was intentionally left
///   in place so the still-signed-in administrator can retry; a retry safely
///   resumes from any partial state because every Worker step is idempotent.
/// - `auth_delete_failed` means Firestore cleanup succeeded but the Auth
///   record could not be removed; retrying is safe for the same reason.
///
/// Data deleted (via Worker):
/// - admins/{uid}
/// - users/{uid}
/// - users/{uid}/fcmTokens/*
/// - users/{uid}/notificationReads/*
/// - Firebase Authentication user record
///
/// Data preserved (never touched):
/// - posts/*        — published content
/// - notifications/* — post notification records
/// - categories/*   — shared app data
class AccountDeletionService {
  AccountDeletionService({
    http.Client? httpClient,
    Future<String?> Function()? idTokenProvider,
    String? workerUrlOverride,
    String? Function()? currentUserEmailProvider,
  })  : _httpClient = httpClient ?? http.Client(),
        _idTokenProvider =
            idTokenProvider ?? (() async => FirebaseAuth.instance.currentUser?.getIdToken(true)),
        _workerUrlOverride = workerUrlOverride,
        _currentUserEmailProvider = currentUserEmailProvider ??
            (() {
              try {
                return FirebaseAuth.instance.currentUser?.email;
              } catch (_) {
                return null;
              }
            });

  final http.Client _httpClient;
  final Future<String?> Function() _idTokenProvider;
  final String? _workerUrlOverride;
  final String? Function() _currentUserEmailProvider;

  static const Duration _timeout = Duration(seconds: 20);

  static const String _notifyWorkerUrl =
      String.fromEnvironment('BORIIF_NOTIFY_WORKER_URL');

  String get _effectiveWorkerUrl =>
      (_workerUrlOverride ?? _notifyWorkerUrl).trim();

  /// Deletes the currently signed-in administrator's account.
  ///
  /// Requirements before calling:
  /// 1. The caller MUST have already re-authenticated using
  ///    [reauthenticateAdmin] so their credential is fresh.
  /// 2. The calling account must NOT be the super-admin.
  ///
  /// Flow:
  /// 1. Client-side super-admin guard.
  /// 2. Obtain a fresh Firebase ID token.
  /// 3. POST `{action: "deleteAccount"}` to the Worker, which:
  ///    a. Verifies the ID token server-side.
  ///    b. Authorizes the caller as an administrator.
  ///    c. Deletes Firestore documents (admins/{uid}, users/{uid}, sub-cols).
  ///    d. Deletes the Firebase Auth user via Identity Toolkit REST.
  /// 4. Reports success or the first actionable error.
  Future<AccountDeletionResult> deleteOwnAccount() async {
    // Client-side super-admin guard. The Worker also enforces this.
    final email = _currentUserEmailProvider();
    if (AdminConstants.isSuperAdmin(email)) {
      return const AccountDeletionResult(
        success: false,
        errorMessage:
            'The super-administrator account cannot be deleted through this interface.',
      );
    }

    final workerUrl = _effectiveWorkerUrl;
    if (workerUrl.isEmpty) {
      return const AccountDeletionResult(
        success: false,
        errorMessage:
            'Account deletion service is not configured. '
            'Rebuild the app with --dart-define=BORIIF_NOTIFY_WORKER_URL=...',
      );
    }

    // Obtain a fresh ID token (force-refresh so it reflects the latest claims).
    final idToken = await _idTokenProvider();
    if (idToken == null || idToken.isEmpty) {
      return const AccountDeletionResult(
        success: false,
        errorMessage: 'Could not obtain authentication credentials. Please sign in again.',
      );
    }

    // Dispatch to Worker.
    final http.Response response;
    try {
      response = await _httpClient
          .post(
            Uri.parse(workerUrl),
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'action': 'deleteAccount'}),
          )
          .timeout(_timeout);
    } catch (e) {
      return AccountDeletionResult(
        success: false,
        errorMessage: 'Could not reach the account deletion service. '
            'Check your connection and try again.',
      );
    }

    if (response.statusCode == 200) {
      final body = _parseBody(response.body);
      final warnings = _extractWarnings(body);
      if (warnings.isNotEmpty) {
        debugPrint('AccountDeletionService: warnings from Worker: $warnings');
      }
      return AccountDeletionResult(success: true, warnings: warnings);
    }

    // Extract a human-readable message from the Worker error code.
    final body = _parseBody(response.body);
    final code = body['error'] as String? ?? 'unknown';
    return AccountDeletionResult(
      success: false,
      errorMessage: _describeWorkerError(code, response.statusCode),
    );
  }

  /// Re-authenticates the currently signed-in administrator with their
  /// current password.
  ///
  /// Firebase requires a recent authentication before sensitive operations
  /// like [User.delete]. Call this before [deleteOwnAccount].
  ///
  /// Returns `null` on success, or a user-facing error string on failure.
  static Future<String?> reauthenticateAdmin({
    required String email,
    required String password,
  }) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return 'No authenticated user found.';
      final credential =
          EmailAuthProvider.credential(email: email, password: password);
      await user.reauthenticateWithCredential(credential);
      return null;
    } on FirebaseAuthException catch (e) {
      return _describeAuthError(e.code);
    } catch (e) {
      return 'Re-authentication failed: ${e.toString()}';
    }
  }

  static Map<String, dynamic> _parseBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return {};
  }

  static List<String> _extractWarnings(Map<String, dynamic> body) {
    final raw = body['warnings'];
    if (raw is List) return raw.whereType<String>().toList();
    return <String>[];
  }

  static String _describeWorkerError(String code, int status) {
    switch (code) {
      case 'super_admin_protected':
        return 'The super-administrator account cannot be deleted.';
      case 'forbidden':
        return 'Your account is not authorized for deletion through this service.';
      case 'firestore_cleanup_failed':
        // The Worker intentionally left the authentication record intact so
        // this administrator can retry. Every cleanup step is idempotent, so
        // retrying is both safe and effective.
        return 'Some of your account data could not be removed yet. '
            'Your sign-in is unaffected — please try again in a few moments.';
      case 'auth_delete_failed':
        return 'The account deletion service could not remove your authentication record. '
            'Please try again or contact support.';
      case 'unauthorized':
        return 'Authentication expired. Please sign out, sign back in, and try again.';
      default:
        return 'Account deletion failed (error: $code, status: $status). '
            'Please try again or contact developercontactinformation@gmail.com.';
    }
  }

  static String _describeAuthError(String code) {
    switch (code) {
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect password. Please try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a few minutes before retrying.';
      case 'user-not-found':
        return 'No account found for this email address.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      default:
        return 'Re-authentication failed ($code). Please try again.';
    }
  }
}
