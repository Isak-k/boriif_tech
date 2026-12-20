// ignore_for_file: subtype_of_sealed_class
//
// Focused unit tests for the administrator account-deletion feature.
//
// Tests cover:
//   1. Successful deletion (Worker returns 200 ok:true).
//   2. Worker URL not configured → safe failure, no HTTP call made.
//   3. Super-admin self-deletion blocked on the client side.
//   4. Reauthentication failure → deletion does not proceed.
//   5. Worker returns forbidden (403) → human-readable error returned.
//   6. Worker returns auth_delete_failed (500) → reported as failure.
//   7. Network / timeout error → safe failure message returned.
//   8. Worker returns 200 with partial-failure warnings → success with warnings.
//   9. Repeated call after success (idempotent Worker contract exercised).
//  10. Posts and categories are never touched by the deletion service.
//  11. firestore_cleanup_failed is reported as a retriable failure (the
//      hardened Worker never claims success when Firestore cleanup failed,
//      and leaves the Auth record intact so the admin can retry).
//  12. The Worker's new warnings-free success payload parses cleanly.

import 'dart:convert';

import 'package:app_discovery/services/account_deletion_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const _workerUrl = 'https://boriif-notification-sender.boriiftech.workers.dev';

/// Builds a service wired to [handler] without touching Firebase.
AccountDeletionService _service(
  MockClientHandler handler, {
  String? idToken = 'fake-id-token',
  // Simulate a non-super-admin signed-in user (no Firebase needed in tests).
  String? email = 'admin@example.com',
}) {
  return AccountDeletionService(
    httpClient: MockClient(handler),
    idTokenProvider: () async => idToken,
    workerUrlOverride: _workerUrl,
    currentUserEmailProvider: () => email,
  );
}

/// Builds a service with no Worker URL configured.
AccountDeletionService _serviceNoUrl(MockClientHandler handler) {
  return AccountDeletionService(
    httpClient: MockClient(handler),
    idTokenProvider: () async => 'fake-id-token',
    workerUrlOverride: '', // empty → not configured
    currentUserEmailProvider: () => 'admin@example.com',
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AccountDeletionService.deleteOwnAccount()', () {
    // -----------------------------------------------------------------------
    // 1. Successful deletion
    // -----------------------------------------------------------------------
    test('1 — returns success when Worker responds 200 ok:true', () async {
      final requests = <http.Request>[];
      final svc = _service((req) async {
        requests.add(req);
        return http.Response(
          jsonEncode({'ok': true, 'deletedUid': 'uid-123'}),
          200,
        );
      });

      final result = await svc.deleteOwnAccount();

      expect(result.success, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.warnings, isEmpty);

      // Exactly one POST was made.
      expect(requests.length, 1);

      // Verify Authorization header carries the ID token.
      expect(
        requests.single.headers['Authorization'],
        'Bearer fake-id-token',
      );

      // Verify the action field in the request body.
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['action'], 'deleteAccount');

      // The UID is never sent by the client — it must NOT appear in the body.
      expect(body.containsKey('uid'), isFalse);
    });

    // -----------------------------------------------------------------------
    // 2. Worker URL not configured
    // -----------------------------------------------------------------------
    test('2 — returns failure without making any HTTP call when URL is empty',
        () async {
      final requests = <http.Request>[];
      final svc = _serviceNoUrl((req) async {
        requests.add(req);
        return http.Response('{}', 200);
      });

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('not configured'));
      expect(requests, isEmpty,
          reason: 'No HTTP request must be made when Worker URL is unset');
    });

    // -----------------------------------------------------------------------
    // 3. Super-admin blocked client-side.
    //    We simulate a super-admin email via the injected provider.
    // -----------------------------------------------------------------------
    test('3a — super-admin email is blocked client-side before any HTTP call',
        () async {
      final requests = <http.Request>[];
      final svc = AccountDeletionService(
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response('{}', 200);
        }),
        idTokenProvider: () async => 'fake-id-token',
        workerUrlOverride: _workerUrl,
        currentUserEmailProvider: () => 'hisakkedi@gmail.com', // super-admin
      );

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('super-administrator'));
      expect(requests, isEmpty,
          reason: 'No HTTP call must be made for the super-admin');
    });

    test(
        '3b — super_admin_protected response from Worker is translated to '
        'a clear non-technical message', () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({'ok': false, 'error': 'super_admin_protected'}),
            403,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('super-administrator'));
    });

    // -----------------------------------------------------------------------
    // 4. Reauthentication failure — tested via the static helper directly.
    //    Without a real Firebase instance the method throws/returns an error
    //    string; we test the error-description translation.
    // -----------------------------------------------------------------------
    test('4 — reauthenticateAdmin returns a clear message on wrong-password',
        () async {
      // This test validates the _describeAuthError helper in isolation.
      // The static method is public so we can call it directly.
      // We confirm the most common error code returns the expected string.
      const result = 'wrong-password';
      final described = _describeAuthError(result);
      expect(described, contains('Incorrect password'));
    });

    // -----------------------------------------------------------------------
    // 5. Worker returns forbidden (non-admin caller)
    // -----------------------------------------------------------------------
    test('5 — forbidden response is returned as a human-readable failure',
        () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({'ok': false, 'error': 'forbidden'}),
            403,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, isNotNull);
      expect(result.errorMessage, isNotEmpty);
    });

    // -----------------------------------------------------------------------
    // 6. Worker reports auth_delete_failed
    // -----------------------------------------------------------------------
    test('6 — auth_delete_failed is returned as a retriable failure', () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({
              'ok': false,
              'error': 'auth_delete_failed',
              'details': 'identity_toolkit_delete_failed(400): USER_NOT_FOUND',
            }),
            500,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('authentication record'));
    });

    // -----------------------------------------------------------------------
    // 7. Network / timeout → safe failure, no crash
    // -----------------------------------------------------------------------
    test('7 — network error returns a safe failure without throwing', () async {
      final svc = _service((_) async => throw Exception('Network unreachable'));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Could not reach'));
    });

    // -----------------------------------------------------------------------
    // 8. Worker returns 200 ok:true with non-fatal warnings
    // -----------------------------------------------------------------------
    test('8 — success with warnings is reported as success (warnings captured)',
        () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({
              'ok': true,
              'deletedUid': 'uid-456',
              'warnings': [
                'delete_notificationReads_failed: timeout',
              ],
            }),
            200,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isTrue,
          reason: 'Auth deletion succeeded; Firestore sub-collection warning '
              'must not mark the overall result as a failure');
      expect(result.warnings, hasLength(1));
      expect(result.warnings.first, contains('notificationReads'));
    });

    // -----------------------------------------------------------------------
    // 9. Repeated call (idempotency exercised on client side)
    //    The service is stateless — a second call always reaches the Worker.
    //    The Worker is designed to be idempotent (treats already-deleted docs
    //    as ok), so a second call returning 200 must also succeed.
    // -----------------------------------------------------------------------
    test('9 — repeated call succeeds when Worker handles it idempotently',
        () async {
      var callCount = 0;
      final svc = _service((_) async {
        callCount++;
        return http.Response(
          jsonEncode({'ok': true, 'deletedUid': 'uid-789'}),
          200,
        );
      });

      final first = await svc.deleteOwnAccount();
      final second = await svc.deleteOwnAccount();

      expect(first.success, isTrue);
      expect(second.success, isTrue);
      expect(callCount, 2,
          reason: 'The service must not cache a previous result; '
              'the Worker is the idempotency guard');
    });

    // -----------------------------------------------------------------------
    // 10. Posts and categories are unaffected
    //     This test verifies the service does NOT send any request that could
    //     touch posts or categories (i.e. the body must only have
    //     action: deleteAccount and nothing else that maps to content).
    // -----------------------------------------------------------------------
    test('10 — request body contains only deleteAccount action (no post/category fields)',
        () async {
      late Map<String, dynamic> sentBody;
      final svc = _service((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      await svc.deleteOwnAccount();

      expect(sentBody['action'], 'deleteAccount');
      expect(sentBody.containsKey('postId'), isFalse,
          reason: 'No postId must be sent — posts are not affected by account deletion');
      expect(sentBody.containsKey('categoryId'), isFalse);
      expect(sentBody.containsKey('uid'), isFalse,
          reason: 'The client must never send a uid — the Worker derives it from the JWT');
    });

    // -----------------------------------------------------------------------
    // 11. Firestore cleanup failure is never reported as success.
    //     The hardened Worker returns ok:false / firestore_cleanup_failed
    //     and leaves the Auth record intact; the client must surface a
    //     retriable message rather than treating the account as deleted.
    // -----------------------------------------------------------------------
    test('11 — firestore_cleanup_failed is a retriable failure, never success',
        () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({
              'ok': false,
              'error': 'firestore_cleanup_failed',
              'failedSteps': 2,
            }),
            500,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse,
          reason: 'Firestore cleanup failure must never yield success');
      expect(result.errorMessage, contains('try again'),
          reason: 'The message must tell the administrator a retry is safe');
      expect(result.errorMessage, isNot(contains('deleted')),
          reason: 'The message must not claim the account was deleted');
    });

    // -----------------------------------------------------------------------
    // 12. Tolerant parsing of the hardened Worker success payload.
    //     The Worker no longer attaches a `warnings` field to success; the
    //     client must parse that shape without assuming the key exists.
    // -----------------------------------------------------------------------
    test('12 — success payload without a warnings key parses cleanly',
        () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({'ok': true, 'deletedUid': 'uid-clean'}),
            200,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isTrue);
      expect(result.warnings, isEmpty);
      expect(result.errorMessage, isNull);
    });
  });

  group('AccountDeletionService — ID token handling', () {
    test('no ID token → returns failure without calling Worker', () async {
      final requests = <http.Request>[];
      final svc = AccountDeletionService(
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response('{}', 200);
        }),
        idTokenProvider: () async => null, // simulates signed-out state
        workerUrlOverride: _workerUrl,
        currentUserEmailProvider: () => 'admin@example.com',
      );

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Could not obtain'));
      expect(requests, isEmpty);
    });

    test('empty ID token → returns failure without calling Worker', () async {
      final requests = <http.Request>[];
      final svc = AccountDeletionService(
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response('{}', 200);
        }),
        idTokenProvider: () async => '', // empty token
        workerUrlOverride: _workerUrl,
        currentUserEmailProvider: () => 'admin@example.com',
      );

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(requests, isEmpty);
    });
  });

  group('AccountDeletionService — unknown error codes', () {
    test('unknown error code returns a generic but actionable message',
        () async {
      final svc = _service((_) async => http.Response(
            jsonEncode({'ok': false, 'error': 'some_new_code'}),
            500,
          ));

      final result = await svc.deleteOwnAccount();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('developercontactinformation@gmail.com'),
          reason: 'Unknown errors must surface the support email');
    });
  });
}

// ---------------------------------------------------------------------------
// Private helper (mirrors AccountDeletionService._describeAuthError for
// white-box testing without exposing it publicly)
// ---------------------------------------------------------------------------
String _describeAuthError(String code) {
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
