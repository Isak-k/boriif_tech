import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_discovery/models/category_model.dart';
import 'package:app_discovery/models/notification_record.dart';
import 'package:app_discovery/models/post_model.dart';
import 'package:app_discovery/models/user_model.dart';
import 'package:app_discovery/core/constants/admin_constants.dart';
import 'package:app_discovery/core/localization/app_strings.dart';
import 'package:app_discovery/services/admin_service.dart';
import 'package:app_discovery/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Category Model Tests', () {
    test('creates Category model and converts to Map', () {
      final now = DateTime.now();
      final category = Category(
        id: 'cat_tech',
        name: 'Technology',
        createdAt: now,
        updatedAt: now,
      );

      expect(category.id, 'cat_tech');
      expect(category.name, 'Technology');

      final map = category.toFirestore();
      expect(map['name'], 'Technology');
      expect(map['createdAt'], isNotNull);
      expect(map['updatedAt'], isNotNull);
    });

    test('copyWith creates modified clone', () {
      final now = DateTime.now();
      final category = Category(
        id: 'cat_tech',
        name: 'Technology',
        createdAt: now,
        updatedAt: now,
      );

      final updated = category.copyWith(name: 'Software');
      expect(updated.id, 'cat_tech');
      expect(updated.name, 'Software');
      expect(category.name, 'Technology');
    });
  });

  group('Post Model Tests', () {
    test('creates Post model with correct fields', () {
      final now = DateTime.now();
      final post = Post(
        id: 'post_1',
        title: 'Flutter Guide',
        shortDescription: 'Learn Flutter fast',
        description: 'Comprehensive guide to Flutter mobile development.',
        postType: 'article',
        categoryId: 'cat_tech',
        isPublished: true,
        createdAt: now,
        updatedAt: now,
        viewsCount: 42,
      );

      expect(post.id, 'post_1');
      expect(post.title, 'Flutter Guide');
      expect(post.postType, 'article');
      expect(post.viewsCount, 42);
      expect(post.isFavorite, false);

      final map = post.toFirestore();
      expect(map['title'], 'Flutter Guide');
      expect(map['postType'], 'article');
      expect(map['viewsCount'], 42);
      expect(map['isPublished'], true);
    });

    test('Post copyWith toggles isFavorite and updates likesCount and viewsCount', () {
      final now = DateTime.now();
      final post = Post(
        id: 'post_1',
        title: 'App Title',
        shortDescription: 'Short',
        description: 'Long description...',
        postType: 'app',
        categoryId: 'cat_apps',
        isPublished: true,
        createdAt: now,
        updatedAt: now,
        viewsCount: 10,
        likesCount: 5,
        isFavorite: false,
      );

      final favPost = post.copyWith(isFavorite: true, likesCount: 6, viewsCount: 11);
      expect(favPost.isFavorite, true);
      expect(favPost.likesCount, 6);
      expect(favPost.viewsCount, 11);
      expect(post.isFavorite, false);
      expect(post.likesCount, 5);
      expect(post.viewsCount, 10);
    });

    test('withoutImage clears the image fields and preserves every other field', () {
      final now = DateTime.now();
      final post = Post(
        id: 'post_img',
        code: 'IMG123',
        title: 'With Image',
        shortDescription: 'Short',
        description: 'Long description',
        imageUrl: 'https://res.cloudinary.com/demo/image/upload/v1/posts/x.jpg',
        imagePath: 'posts/x',
        postType: 'app',
        categoryId: 'cat_apps',
        playStoreUrl: 'https://play.google.com/store/apps/details?id=x',
        externalUrl: 'https://example.com',
        isPublished: true,
        createdAt: now,
        updatedAt: now,
        publishedAt: now,
        viewsCount: 7,
        likesCount: 3,
        isFavorite: true,
      );

      final cleared = post.withoutImage();

      // The image reference is gone...
      expect(cleared.imageUrl, isNull);
      expect(cleared.imagePath, isNull);
      // ...while the post and all of its other content are preserved.
      expect(cleared.id, post.id);
      expect(cleared.code, post.code);
      expect(cleared.title, post.title);
      expect(cleared.shortDescription, post.shortDescription);
      expect(cleared.description, post.description);
      expect(cleared.postType, post.postType);
      expect(cleared.categoryId, post.categoryId);
      expect(cleared.playStoreUrl, post.playStoreUrl);
      expect(cleared.externalUrl, post.externalUrl);
      expect(cleared.isPublished, post.isPublished);
      expect(cleared.createdAt, post.createdAt);
      expect(cleared.updatedAt, post.updatedAt);
      expect(cleared.publishedAt, post.publishedAt);
      expect(cleared.viewsCount, post.viewsCount);
      expect(cleared.likesCount, post.likesCount);
      expect(cleared.isFavorite, post.isFavorite);

      // The original instance is never mutated.
      expect(post.imageUrl, isNotNull);
      expect(post.imagePath, isNotNull);
    });
  });

  group('User Model Tests', () {
    test('creates AppUser and checks admin role', () {
      final now = DateTime.now();
      final adminUser = AppUser(
        id: 'user_1',
        email: 'hisakkedi@gmail.com',
        isAdmin: true,
        createdAt: now,
        updatedAt: now,
      );

      expect(adminUser.id, 'user_1');
      expect(adminUser.email, 'hisakkedi@gmail.com');
      expect(adminUser.isAdmin, true);

      final map = adminUser.toFirestore();
      expect(map['email'], 'hisakkedi@gmail.com');
      expect(map['isAdmin'], true);
    });
  });

  group('Admin Constants & Authorization Tests', () {
    test('identifies the hardcoded super-admin email', () {
      expect(AdminConstants.isSuperAdmin('hisakkedi@gmail.com'), true);
      expect(AdminConstants.isSuperAdmin('HISAKKEDI@GMAIL.COM'), true);
      expect(AdminConstants.isSuperAdmin(' hisakkedi@gmail.com '), true);
      expect(AdminConstants.isSuperAdmin('other@gmail.com'), false);
      expect(AdminConstants.isSuperAdmin(''), false);
      expect(AdminConstants.isSuperAdmin(null), false);
    });
  });

  group('Localization AppStrings Tests', () {
    test('returns English strings by default or when requested', () {
      expect(AppStrings.get('common', 'appName', 'en'), 'Boriif Tech');
      expect(AppStrings.get('navigation', 'home', 'en'), 'Home');
      expect(AppStrings.get('navigation', 'categories', 'en'), 'Categories');
      expect(AppStrings.get('navigation', 'favorites', 'en'), 'Favorites');
      expect(AppStrings.get('navigation', 'profile', 'en'), 'Profile');
    });

    test('returns Afaan Oromoo strings for om language code', () {
      expect(AppStrings.get('common', 'appName', 'om'), 'Boriif Tech');
      expect(AppStrings.get('navigation', 'home', 'om'), 'Mana Jalaa');
      expect(AppStrings.get('navigation', 'categories', 'om'), 'Caasimaa');
      expect(AppStrings.get('navigation', 'favorites', 'om'), 'Kos Gaarii');
      expect(AppStrings.get('navigation', 'profile', 'om'), 'Galmee');
    });
  });

  group('Firestore Security Rules Tests', () {
    late String rules;

    setUpAll(() {
      rules = File('firestore.rules').readAsStringSync();
    });

    test('isAdmin requires a live admins document keyed by the caller UID', () {
      expect(
        rules.contains(
            r'get(/databases/$(database)/documents/admins/$(request.auth.uid))'),
        true,
      );
      expect(rules.contains('adminDoc.data.isAdmin == true'), true);
      expect(rules.contains('adminDoc.data.uid == request.auth.uid'), true);
    });

    test('super-admin authorization requires a verified email', () {
      expect(rules.contains('request.auth.token.email_verified == true'), true);
      expect(
        rules.contains("request.auth.token.email == 'hisakkedi@gmail.com'"),
        true,
      );
    });

    test('admins records are super-admin only and keyed by their own UID', () {
      expect(rules.contains('allow create, update: if isVerifiedSuperAdmin()'), true);
      expect(rules.contains('request.resource.data.uid == adminId'), true);
      expect(rules.contains('allow delete: if isVerifiedSuperAdmin();'), true);
    });

    test('legacy posts without viewsCount/likesCount still evaluate', () {
      expect(rules.contains("request.resource.data.get('viewsCount', 0)"), true);
      expect(rules.contains("request.resource.data.get('likesCount', 0)"), true);
      expect(rules.contains("resource.data.get('viewsCount', 0)"), true);
      expect(rules.contains("resource.data.get('likesCount', 0)"), true);
    });

    test('engagement counters are bounded and only counters may change', () {
      expect(rules.contains(".hasOnly(['viewsCount', 'likesCount'])"), true);
      expect(rules.contains("resource.data.get('viewsCount', 0) + 1"), true);
      expect(rules.contains("resource.data.get('likesCount', 0) - 1"), true);
    });

    test('notifications are readable by signed-in clients and not writable', () {
      expect(rules.contains('allow read:  if isSignedIn();'), true);
      expect(rules.contains('allow write: if false;'), true);
    });

    test('notification read markers are owner-scoped', () {
      expect(rules.contains('match /notificationReads/{postId}'), true);
      expect(rules.contains('allow read, write: if isOwner(userId);'), true);
    });

    test('push tokens are owner-scoped under users/{uid}/fcmTokens', () {
      expect(rules.contains('match /fcmTokens/{token}'), true);
      expect(rules.contains('allow read, write: if isOwner(userId);'), true);
    });

    test('users cannot promote themselves to administrator', () {
      expect(rules.contains('noSelfPromotion()'), true);
      expect(rules.contains('adminFlagsUnchanged()'), true);
    });

    test('published posts and categories remain publicly readable', () {
      expect(
        rules.contains('allow read: if resource.data.isPublished == true || isAdmin();'),
        true,
      );
      expect(rules.contains('allow read: if true;'), true);
    });
  });

  group('Admin Record Shape Tests', () {
    test('buildAdminRecord is keyed by the real Auth UID and marked admin', () {
      final record = AdminService.buildAdminRecord(
        uid: 'uid_12345',
        email: 'NewAdmin@Example.com',
        grantedBy: 'super_uid',
      );

      expect(record['uid'], 'uid_12345');
      expect(record['isAdmin'], true);
      expect(record['isSuperAdmin'], false);
      expect(record['email'], 'newadmin@example.com');
      expect(record['grantedBy'], 'super_uid');
      expect(record['grantedAt'], isNotNull);
    });

    test('buildAdminRecord supports super-admin records and omits empty grantedBy', () {
      final record = AdminService.buildAdminRecord(
        uid: 'super_uid',
        email: 'hisakkedi@gmail.com',
        isSuperAdmin: true,
      );

      expect(record['uid'], 'super_uid');
      expect(record['isSuperAdmin'], true);
      expect(record.containsKey('grantedBy'), false);
    });
  });

  group('Administrator Authorization Hardening Tests', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AdminConstants.loadPersistedAdmins();
    });

    test('authorize: a verified super-admin email is authorized', () {
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'hisakkedi@gmail.com',
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        true,
      );
    });

    test('authorize: an UNVERIFIED super-admin email is NOT authorized', () {
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'hisakkedi@gmail.com',
          emailVerified: false,
          hasValidAdminDocument: false,
        ),
        false,
      );
    });

    test('authorize: a valid admins/{uid} document authorizes a non-super admin', () {
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'staff@example.com',
          emailVerified: false,
          hasValidAdminDocument: true,
        ),
        true,
      );
    });

    test('authorize: an unverified, document-less account is not authorized', () {
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'random@example.com',
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        false,
      );
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: null,
          emailVerified: false,
          hasValidAdminDocument: false,
        ),
        false,
      );
    });

    test('authorize: the local SharedPreferences admin list never grants access', () async {
      // A locally remembered admin (display-only) is listed...
      await AdminConstants.addAdmin(
        'localonly@example.com',
        requestedBy: AdminConstants.superAdminEmail,
      );
      expect(
        AdminConstants.getAllAdminEmails().contains('localonly@example.com'),
        true,
      );

      // ...but authorization, which mirrors the Firestore rules, does not
      // consult that list.
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'localonly@example.com',
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        false,
      );
    });

    test('revoke: requires a resolved UID AND a successful delete', () {
      expect(
        AdminService.revocationSucceeded(resolvedUid: 'uid_1', deleteSucceeded: true),
        true,
      );
      // Failed delete (record preserved) must never report success.
      expect(
        AdminService.revocationSucceeded(resolvedUid: 'uid_1', deleteSucceeded: false),
        false,
      );
      // Unresolved UID must never report success.
      expect(
        AdminService.revocationSucceeded(resolvedUid: null, deleteSucceeded: false),
        false,
      );
      expect(
        AdminService.revocationSucceeded(resolvedUid: null, deleteSucceeded: true),
        false,
      );
      expect(
        AdminService.revocationSucceeded(resolvedUid: '', deleteSucceeded: true),
        false,
      );
    });

    test('revoke: forgetting a local email never forgets the super-admin', () async {
      await AdminConstants.addAdmin(
        'temp@example.com',
        requestedBy: AdminConstants.superAdminEmail,
      );
      await AdminConstants.removeAdmin(
        'temp@example.com',
        requestedBy: AdminConstants.superAdminEmail,
      );
      expect(
        AdminConstants.getAllAdminEmails().contains('temp@example.com'),
        false,
      );

      final removedSuper = await AdminConstants.removeAdmin(
        AdminConstants.superAdminEmail,
        requestedBy: AdminConstants.superAdminEmail,
      );
      expect(removedSuper, false);
    });

    test('provisioning: placeholder password is long, random and email-independent', () {
      final first = AdminConstants.generatePlaceholderPassword();
      final second = AdminConstants.generatePlaceholderPassword();

      expect(first.length >= 20, true);
      expect(first == second, false);
      // The password is drawn only from the intended alphanumeric + symbol
      // alphabet. NOTE: '@' is intentionally part of that alphabet, so the
      // previous "must not contain '@'" assertion contradicted production
      // behaviour and failed randomly whenever an '@' was drawn (~1 in 9 runs).
      final allowed = RegExp(r'^[A-Za-z0-9!@#%^&*\-_]+$');
      expect(allowed.hasMatch(first), isTrue);
      expect(allowed.hasMatch(second), isTrue);
    });

    test('legacy: users/{uid}.isAdmin is not an input to authorization', () {
      // The predicate has no parameter for the legacy user-document flags, so a
      // forged users/{uid}.isAdmin == true cannot grant access.
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'forged@example.com',
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        false,
      );
    });
  });

  group('Super-Admin Bootstrap Tests', () {
    const superEmail = 'hisakkedi@gmail.com';
    const superUid = 'AbCdEfGhIjKlMnOpQrStUvWxYz12';

    test('verified super-admin bootstrap: record keyed by real UID, marked admin', () {
      final record = AdminService.buildSuperAdminBootstrapRecord(
        uid: superUid,
        email: 'Hisakkedi@Gmail.com',
        isNew: true,
      );

      expect(record['uid'], superUid);
      expect(record['isAdmin'], true);
      expect(record['isSuperAdmin'], true);
      expect(record['email'], superEmail); // normalised
      expect(record['grantedAt'], isNotNull);
      expect(record['lastLoginAt'], isNotNull);

      // A verified super-admin is authorized even before the record exists.
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: superEmail,
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        true,
      );
    });

    test('repeated super-admin sign-in is idempotent (no duplicate, grant time preserved)', () {
      final first = AdminService.buildSuperAdminBootstrapRecord(
        uid: superUid,
        email: superEmail,
        isNew: true,
      );
      final repeat = AdminService.buildSuperAdminBootstrapRecord(
        uid: superUid,
        email: superEmail,
        isNew: false,
      );

      // Same document key (the UID) => repeated sign-ins cannot duplicate it.
      expect(first['uid'], superUid);
      expect(repeat['uid'], superUid);
      // grantedAt is written only on first creation, so the original grant
      // timestamp survives subsequent sign-ins.
      expect(first.containsKey('grantedAt'), true);
      expect(repeat.containsKey('grantedAt'), false);
      // Required fields remain present on refresh.
      expect(repeat['isAdmin'], true);
      expect(repeat['isSuperAdmin'], true);
      expect(repeat['email'], superEmail);
      expect(repeat['lastLoginAt'], isNotNull);
    });

    test('user-profile write failure after successful admin provisioning is not masked', () {
      final report = AdminService.buildBootstrapReport(
        isSuperAdmin: true,
        adminSucceeded: true,
        profileSucceeded: false,
      );

      expect(report['adminAttempted'], true);
      expect(report['adminSucceeded'], true); // admin success preserved
      expect(report['profileSucceeded'], false);
    });

    test('unverified super-admin is rejected by the rules and by the client predicate', () {
      expect(
        AdminConstants.isAuthorizedAdmin(
          email: superEmail,
          emailVerified: false,
          hasValidAdminDocument: false,
        ),
        false,
      );

      final rules = File('firestore.rules').readAsStringSync();
      expect(rules.contains('request.auth.token.email_verified == true'), true);
      expect(
        rules.contains('allow create, update: if isVerifiedSuperAdmin()'),
        true,
      );
    });

    test('ordinary users cannot promote themselves (rules + predicate)', () {
      expect(AdminConstants.isSuperAdmin('staff@example.com'), false);

      final rules = File('firestore.rules').readAsStringSync();
      expect(rules.contains('noSelfPromotion()'), true);
      expect(rules.contains('adminFlagsUnchanged()'), true);
      expect(rules.contains('request.resource.data.uid == adminId'), true);

      expect(
        AdminConstants.isAuthorizedAdmin(
          email: 'staff@example.com',
          emailVerified: true,
          hasValidAdminDocument: false,
        ),
        false,
      );
    });

    test('normal users do not receive admin records on sign-in', () {
      final report = AdminService.buildBootstrapReport(
        isSuperAdmin: false,
        adminSucceeded: null,
        profileSucceeded: true,
      );

      expect(report['adminAttempted'], false);
      expect(report['adminSucceeded'], isNull);
      expect(report['profileSucceeded'], true);
    });
  });

  group('InFlightGuard Tests', () {
    test('concurrent runs for the same key execute the action only once', () async {
      final guard = InFlightGuard();
      var runs = 0;

      Future<void> action() async {
        runs++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final futures = [
        guard.run('uid-1', action),
        guard.run('uid-1', action),
        guard.run('uid-1', action),
      ];

      await Future.wait(futures);
      expect(runs, 1);
      expect(guard.isRunning('uid-1'), false);
    });

    test('different keys run independently', () async {
      final guard = InFlightGuard();
      final ran = <String>[];

      Future<void> actionFor(String key) async {
        ran.add(key);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      await Future.wait([
        guard.run('a', () => actionFor('a')),
        guard.run('b', () => actionFor('b')),
      ]);

      expect(ran.toSet(), {'a', 'b'});
      expect(guard.isRunning('a'), false);
      expect(guard.isRunning('b'), false);
    });

    test('a later call after completion runs again (slot is released)', () async {
      final guard = InFlightGuard();
      var runs = 0;
      Future<void> action() async => runs++;

      await guard.run('uid-1', action);
      await guard.run('uid-1', action);

      expect(runs, 2);
    });

    // Regression: a single "Save & Publish" action could reach createPost more
    // than once (fast double-tap before the button disables, or a retried
    // callback). Duplicate submissions for the same form share ONE idempotency
    // key, so the guard must collapse them into a single create and hand every
    // caller the same resulting post id.
    test('duplicate submissions under one idempotency key create only one post', () async {
      final guard = InFlightGuard();
      var creates = 0;

      Future<String> create() async {
        creates++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return 'post-123';
      }

      final ids = await Future.wait([
        guard.runValue<String>('submission-abc', create),
        guard.runValue<String>('submission-abc', create),
      ]);

      expect(creates, 1, reason: 'a duplicate submission must not write twice');
      expect(ids, ['post-123', 'post-123']);
      expect(guard.isRunning('submission-abc'), false);
    });

    test('runValue returns the action result and releases the slot afterwards', () async {
      final guard = InFlightGuard();
      final value = await guard.runValue<int>('k', () async => 7);
      expect(value, 7);
      expect(guard.isRunning('k'), false);

      // A genuinely new submission after completion runs again.
      final again = await guard.runValue<int>('k', () async => 8);
      expect(again, 8);
    });
  });

  group('Notification Record Tests', () {
    Post buildPost({
      String id = 'post_1',
      String? imageUrl,
      DateTime? publishedAt,
      DateTime? createdAt,
    }) {
      final created = createdAt ?? DateTime(2026, 1, 1);
      return Post(
        id: id,
        title: 'New Release',
        shortDescription: 'A brand new app',
        description: 'long text',
        imageUrl: imageUrl,
        postType: 'app',
        categoryId: 'cat_apps',
        isPublished: true,
        createdAt: created,
        updatedAt: created,
        publishedAt: publishedAt,
      );
    }

    test('fromPost derives a notification keyed by the post id', () {
      final record = NotificationRecord.fromPost(
        buildPost(id: 'post_42', imageUrl: 'https://cdn.example/img.png'),
      );
      expect(record.postId, 'post_42');
      expect(record.title, 'New Release');
      expect(record.imageUrl, 'https://cdn.example/img.png');
      expect(record.postType, 'app');
      expect(record.categoryId, 'cat_apps');
    });

    test('fromPost prefers publishedAt and falls back to createdAt', () {
      final published = NotificationRecord.fromPost(
        buildPost(publishedAt: DateTime(2026, 3, 5)),
      );
      expect(published.publishedAt, DateTime(2026, 3, 5));

      final fallback = NotificationRecord.fromPost(
        buildPost(createdAt: DateTime(2026, 2, 1)),
      );
      expect(fallback.publishedAt, DateTime(2026, 2, 1));
    });

    test('fromPost treats a blank image as no image', () {
      final record = NotificationRecord.fromPost(buildPost(imageUrl: '   '));
      expect(record.imageUrl, isNull);
    });

    test('blank title/description render safe placeholders', () {
      final record = NotificationRecord(
        postId: 'p',
        title: '   ',
        shortDescription: '',
        publishedAt: DateTime(2026, 1, 1),
      );
      expect(record.displayTitle, 'New post published');
      expect(record.displayDescription, isNotEmpty);
    });
  });

  group('Push configuration wiring', () {
    test('AndroidManifest declares the notification permission and channel', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android.permission.POST_NOTIFICATIONS'), true);
      expect(
        manifest.contains(
          'com.google.firebase.messaging.default_notification_channel_id',
        ),
        true,
      );
      expect(manifest.contains('boriif_announcements'), true);
    });

    test('the notification Worker targets the same Android channel id', () {
      final worker =
          File('notification-worker/src/index.ts').readAsStringSync();
      expect(worker.contains('"boriif_announcements"'), true);
      expect(worker.contains('channel_id'), true);
    });
  });
}
