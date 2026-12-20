// ignore_for_file: subtype_of_sealed_class, must_be_immutable

import 'dart:async';
import 'dart:convert';

import 'package:app_discovery/features/admin/screens/create_edit_post_screen.dart';
import 'package:app_discovery/models/category_model.dart';
import 'package:app_discovery/models/post_model.dart';
import 'package:app_discovery/providers/admin_provider.dart';
import 'package:app_discovery/providers/category_provider.dart';
import 'package:app_discovery/services/admin_service.dart';
import 'package:app_discovery/services/push_notification_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

class _FakeDocumentReference implements DocumentReference<Map<String, dynamic>> {
  _FakeDocumentReference(this.id, this._store, {this.shouldThrow = false});

  @override
  final String id;
  final Map<String, Map<String, dynamic>> _store;
  final bool shouldThrow;

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    if (shouldThrow) {
      throw FirebaseException(plugin: 'cloud_firestore', message: 'write failed');
    }
    if (options?.merge == true && _store.containsKey(id)) {
      _store[id] = {..._store[id]!, ...data};
    } else {
      _store[id] = Map<String, dynamic>.from(data);
    }
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    if (shouldThrow) {
      throw FirebaseException(plugin: 'cloud_firestore', message: 'update failed');
    }
    final existing = _store[id] ?? <String, dynamic>{};
    for (final entry in data.entries) {
      existing[entry.key.toString()] = entry.value;
    }
    _store[id] = existing;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCollectionReference
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionReference(this._store, {this.shouldThrow = false});

  final Map<String, Map<String, dynamic>> _store;
  final bool shouldThrow;
  int _counter = 0;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    final docId = path ?? 'auto_${++_counter}';
    return _FakeDocumentReference(docId, _store, shouldThrow: shouldThrow);
  }

  @override
  Future<DocumentReference<Map<String, dynamic>>> add(
    Map<String, dynamic> data,
  ) async {
    if (shouldThrow) {
      throw FirebaseException(plugin: 'cloud_firestore', message: 'add failed');
    }
    final docId = 'auto_${++_counter}';
    _store[docId] = Map<String, dynamic>.from(data);
    return _FakeDocumentReference(docId, _store, shouldThrow: shouldThrow);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseFirestore implements FirebaseFirestore {
  _FakeFirebaseFirestore({this.shouldThrow = false});

  final Map<String, Map<String, Map<String, dynamic>>> collections = {};
  final bool shouldThrow;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    final store = collections.putIfAbsent(collectionPath, () => {});
    return _FakeCollectionReference(store, shouldThrow: shouldThrow);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AdminProviderWithAccess extends AdminProvider {
  _AdminProviderWithAccess({super.adminService}) {
    setHasAdminAccessForTesting(true);
  }

  @override
  Future<void> fetchAllPosts() async {}
}

class _TestAdminProvider extends AdminProvider {
  @override
  List<Category> get categories => [
        Category(
          id: 'cat_1',
          name: 'Apps',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      ];

  @override
  Future<void> fetchCategories() async {}
}

class _TestCategoryProvider extends CategoryProvider {
  @override
  Future<void> fetchCategories() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Optional Push Notifications - AdminService', () {
    test('1. Both notification fields empty -> post publishes, no push request',
        () async {
      final firestore = _FakeFirebaseFirestore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      final postId = await service.createPost(
        title: 'New App',
        shortDescription: 'Short summary',
        description: 'Full description',
        postType: 'app',
        categoryId: 'cat_1',
        isPublished: true,
        idempotencyKey: 'post_empty_notif',
      );

      expect(postId, 'post_empty_notif');
      expect(firestore.collections['posts']?['post_empty_notif'], isNotNull);
      expect(requests, isEmpty);
    });

    test('2. Both notification fields completed -> push request sent after publish',
        () async {
      final firestore = _FakeFirebaseFirestore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true,"sent":3,"failed":0}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      final postId = await service.createPost(
        title: 'App Title',
        shortDescription: 'App Short',
        description: 'App Full',
        postType: 'app',
        categoryId: 'cat_1',
        imageUrl: 'https://example.com/img.png',
        isPublished: true,
        idempotencyKey: 'post_with_notif',
        notificationTitle: 'Custom Alert Title',
        notificationMessage: 'Custom Alert Body',
      );

      expect(postId, 'post_with_notif');
      expect(firestore.collections['posts']?['post_with_notif'], isNotNull);
      expect(requests.length, 1);
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['postId'], 'post_with_notif');
      expect(body['notificationTitle'], 'Custom Alert Title');
      expect(body['notificationMessage'], 'Custom Alert Body');
      expect(requests.single.headers['Authorization'], 'Bearer fake-id-token');
    });

    test('3. Only one notification field completed -> validation rejects', () {
      expect(
        AdminService.validateNotificationPair('Title only', ''),
        isNotNull,
      );
      expect(
        AdminService.validateNotificationPair('', 'Message only'),
        isNotNull,
      );
      expect(AdminService.validateNotificationPair('', ''), isNull);
      expect(
        AdminService.validateNotificationPair('Title', 'Message'),
        isNull,
      );
      expect(
        AdminService.shouldSendPushNotification(
          isPublished: true,
          notificationTitle: 'Title only',
          notificationMessage: '',
        ),
        isFalse,
      );
    });

    test('4. Failed post publication -> no push request', () async {
      final failingFirestore = _FakeFirebaseFirestore(shouldThrow: true);
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: failingFirestore,
      );

      await service.createPost(
        title: 'Fail Post',
        shortDescription: 'Short',
        description: 'Full',
        postType: 'app',
        categoryId: 'cat_1',
        isPublished: true,
        idempotencyKey: 'post_fail',
        notificationTitle: 'Alert Title',
        notificationMessage: 'Alert Message',
      );

      expect(requests, isEmpty);
    });

    test('5. Editing an existing post -> no new push', () async {
      final firestore = _FakeFirebaseFirestore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      await service.updatePost(
        postId: 'existing_post_1',
        title: 'Updated Title',
        shortDescription: 'Updated Short',
        description: 'Updated Full',
        postType: 'app',
        categoryId: 'cat_1',
        isPublished: true,
      );

      expect(requests, isEmpty);
    });

    test('6. Unpublishing a post -> no push', () async {
      final firestore = _FakeFirebaseFirestore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      await service.unpublishPost('existing_post_1');
      expect(requests, isEmpty);
    });

    test('7. Repeated publish requests for same postId -> no duplicate push',
        () async {
      final firestore = _FakeFirebaseFirestore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{"ok":true,"sent":1,"failed":0}', 200);
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      await service.publishPost(
        'post_repeat',
        notificationTitle: 'Alert',
        notificationMessage: 'Body',
      );
      await service.publishPost(
        'post_repeat',
        notificationTitle: 'Alert',
        notificationMessage: 'Body',
      );

      expect(requests.length, 1);
    });

    test(
        '8. Worker failure/timeout produces admin warning while post creation succeeds',
        () async {
      final firestore = _FakeFirebaseFirestore();
      final client = MockClient((_) async {
        throw TimeoutException('Worker timed out');
      });

      final service = AdminService(
        httpClient: client,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );

      final postId = await service.createPost(
        title: 'Saved Post',
        shortDescription: 'Short',
        description: 'Full',
        postType: 'app',
        categoryId: 'cat_1',
        isPublished: true,
        idempotencyKey: 'post_worker_timeout',
        notificationTitle: 'Alert Title',
        notificationMessage: 'Alert Message',
      );

      expect(postId, 'post_worker_timeout');
      expect(firestore.collections['posts']?['post_worker_timeout'], isNotNull);
      expect(
        service.lastPushWarning,
        'Post published, but push notification failed to send.',
      );

      // AdminProvider surfaces the same warning without failing post creation.
      final failingClient = MockClient((_) async => http.Response('err', 500));
      final providerService = AdminService(
        httpClient: failingClient,
        idTokenProvider: () async => 'fake-id-token',
        notifyWorkerUrl: 'https://worker.example.com',
        firestore: firestore,
      );
      final provider = _AdminProviderWithAccess(adminService: providerService);

      final createdId = await provider.createPost(
        title: 'Provider Post',
        shortDescription: 'Short',
        description: 'Full',
        postType: 'app',
        categoryId: 'cat_1',
        isPublished: true,
        idempotencyKey: 'post_provider_warn',
        notificationTitle: 'Alert',
        notificationMessage: 'Body',
      );

      expect(createdId, 'post_provider_warn');
      expect(
        provider.pushWarning,
        'Post published, but push notification failed to send.',
      );
    });
  });

  group('PushNotificationService preference sync', () {
    test('Disabling notifications works when _token is initially null',
        () async {
      String? savedToken;
      bool? savedEnabled;

      final service = PushNotificationService.forTesting(
        tokenLoader: () async => 'late_token_123',
        tokenSaver: (token, {required platform, required enabled}) async {
          savedToken = token;
          savedEnabled = enabled;
        },
        initialized: true,
      );

      await service.setNotificationsEnabled(false);

      expect(service.notificationsEnabled, isFalse);
      expect(service.token, 'late_token_123');
      expect(savedToken, 'late_token_123');
      expect(savedEnabled, isFalse);
    });

    test('Token retrieval failure when disabling does not crash', () async {
      final service = PushNotificationService.forTesting(
        tokenLoader: () async => throw Exception('FCM unavailable'),
        tokenSaver: (_, {required platform, required enabled}) async {},
        initialized: true,
      );

      await service.setNotificationsEnabled(false);
      expect(service.notificationsEnabled, isFalse);
    });
  });

  group('CreateEditPostScreen Push Notification UI validation', () {
    testWidgets(
      'Shows validation error and prevents submission when only one notification field is completed',
      (WidgetTester tester) async {
        final adminProvider = _TestAdminProvider();
        final categoryProvider = _TestCategoryProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AdminProvider>.value(value: adminProvider),
              ChangeNotifierProvider<CategoryProvider>.value(
                  value: categoryProvider),
            ],
            child: MaterialApp(
              home: CreateEditPostScreen(
                post: Post(
                  id: 'p1',
                  title: 'Post Title',
                  shortDescription: 'Short desc',
                  description: 'Full description',
                  postType: 'app',
                  categoryId: 'cat_1',
                  isPublished: true,
                  createdAt: DateTime(2026, 1, 1),
                  updatedAt: DateTime(2026, 1, 1),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Push Notification'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('notification_title_field')),
          'Only Title Filled',
        );
        await tester.ensureVisible(find.text('Update Post'));
        await tester.tap(find.text('Update Post'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Please complete both Notification Title and Notification Message, or leave both empty.',
          ),
          findsWidgets,
        );
      },
    );
  });
}
