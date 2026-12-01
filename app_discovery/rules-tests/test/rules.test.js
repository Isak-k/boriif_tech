/**
 * Emulator-backed Firestore Security Rules tests for Boriif Tech.
 *
 * These tests issue REAL Firestore requests against the Firebase Firestore
 * emulator. Every request is evaluated by the production rules file
 * (`../../firestore.rules`), which is loaded verbatim below. No production
 * data or Firebase Console setting is ever touched.
 *
 * Run with:  npm test        (from the rules-tests/ directory)
 */

const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  collection,
  getDocs,
  query,
  where,
} = require('firebase/firestore');

const PROJECT_ID = 'borif-tech';
const RULES_PATH = path.resolve(__dirname, '..', '..', 'firestore.rules');
const SUPER_EMAIL = 'hisakkedi@gmail.com';

let testEnv;

// ---------------------------------------------------------------------------
// Context helpers. `authenticatedContext(uid, claims)` maps `claims` onto
// request.auth.token.*, which is exactly what the rules read.
// ---------------------------------------------------------------------------
const superAdminDb = () =>
  testEnv
    .authenticatedContext('super-uid', { email: SUPER_EMAIL, email_verified: true })
    .firestore();

const unverifiedSuperDb = () =>
  testEnv
    .authenticatedContext('super-uid', { email: SUPER_EMAIL, email_verified: false })
    .firestore();

const userDb = (uid = 'user-1', email = 'user1@example.com') =>
  testEnv.authenticatedContext(uid, { email, email_verified: true }).firestore();

const anonDb = (uid = 'anon-1') => testEnv.authenticatedContext(uid).firestore();

const nobodyDb = () => testEnv.unauthenticatedContext().firestore();

/** Seed documents bypassing the rules (emulator-only, local data). */
async function seed(fn) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await fn(ctx.firestore());
  });
}

const validUser = (id, email) => ({
  id,
  email,
  isAdmin: false,
  isSuperAdmin: false,
  lastLoginAt: new Date(),
  updatedAt: new Date(),
  status: 'active',
});

const post = (overrides = {}) => ({
  title: 'Post',
  shortDescription: 'short',
  description: 'long',
  postType: 'app',
  categoryId: 'cat-1',
  isPublished: true,
  createdAt: new Date(),
  updatedAt: new Date(),
  viewsCount: 5,
  likesCount: 2,
  ...overrides,
});

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: fs.readFileSync(RULES_PATH, 'utf8'),
      host: '127.0.0.1',
      port: 8080,
    },
  });
});

after(async () => {
  await testEnv.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

// ===========================================================================
// Super-admin
// ===========================================================================
describe('Super-admin', () => {
  it('Verified super-admin can create their own admin record', async () => {
    const db = superAdminDb();
    await assertSucceeds(
      setDoc(doc(db, 'admins', 'super-uid'), {
        uid: 'super-uid',
        email: SUPER_EMAIL,
        isAdmin: true,
        isSuperAdmin: true,
      }),
    );
  });

  it('Unverified super-admin cannot create an admin record', async () => {
    const db = unverifiedSuperDb();
    await assertFails(
      setDoc(doc(db, 'admins', 'super-uid'), {
        uid: 'super-uid',
        email: SUPER_EMAIL,
        isAdmin: true,
        isSuperAdmin: true,
      }),
    );
  });

  it('Super-admin can grant another admin record (keyed by real UID)', async () => {
    const db = superAdminDb();
    await assertSucceeds(
      setDoc(doc(db, 'admins', 'other-uid'), {
        uid: 'other-uid',
        email: 'other@example.com',
        isAdmin: true,
      }),
    );
  });

  it('Super-admin can revoke (delete) another admin record', async () => {
    await seed((db) =>
      setDoc(doc(db, 'admins', 'other-uid'), { uid: 'other-uid', isAdmin: true }),
    );
    await assertSucceeds(deleteDoc(doc(superAdminDb(), 'admins', 'other-uid')));
  });
});

// ===========================================================================
// Ordinary users
// ===========================================================================
describe('Ordinary users', () => {
  it('Cannot create their own admin record', async () => {
    await assertFails(
      setDoc(doc(userDb(), 'admins', 'user-1'), { uid: 'user-1', isAdmin: true }),
    );
  });

  it('Cannot promote themselves through users/{uid} (create with admin flag)', async () => {
    await assertFails(
      setDoc(doc(userDb(), 'users', 'user-1'), {
        ...validUser('user-1', 'user1@example.com'),
        isAdmin: true,
        isSuperAdmin: true,
      }),
    );
  });

  it('Cannot promote themselves through users/{uid} (flip the flag on an existing profile)', async () => {
    await seed((db) => setDoc(doc(db, 'users', 'user-1'), validUser('user-1', 'user1@example.com')));
    const db = userDb();
    await assertFails(
      setDoc(doc(db, 'users', 'user-1'), { isAdmin: true }, { merge: true }),
    );
    await assertFails(
      setDoc(doc(db, 'users', 'user-1'), { isSuperAdmin: true }, { merge: true }),
    );
  });

  it('Can read and update their own valid user profile', async () => {
    await seed((db) => setDoc(doc(db, 'users', 'user-1'), validUser('user-1', 'user1@example.com')));
    const db = userDb();
    await assertSucceeds(getDoc(doc(db, 'users', 'user-1')));
    await assertSucceeds(
      setDoc(doc(db, 'users', 'user-1'), { status: 'inactive', updatedAt: new Date() }, { merge: true }),
    );
  });

  it("Cannot read another user's private profile", async () => {
    await seed((db) => setDoc(doc(db, 'users', 'user-2'), validUser('user-2', 'user2@example.com')));
    await assertFails(getDoc(doc(userDb('user-1'), 'users', 'user-2')));
  });

  it("Cannot modify another user's profile", async () => {
    await seed((db) => setDoc(doc(db, 'users', 'user-2'), validUser('user-2', 'user2@example.com')));
    await assertFails(
      setDoc(
        doc(userDb('user-1'), 'users', 'user-2'),
        { status: 'inactive' },
        { merge: true },
      ),
    );
  });
});

// ===========================================================================
// Administrators (admins/{uid} driven)
// ===========================================================================
describe('Administrators', () => {
  const raceToCategoryWrite = (db) =>
    setDoc(doc(db, 'categories', 'cat-admin'), {
      name: 'Admin Category',
      createdAt: new Date(),
      updatedAt: new Date(),
    });

  it('Valid admin can access admin-protected operations', async () => {
    await seed((db) =>
      setDoc(doc(db, 'admins', 'admin-1'), { uid: 'admin-1', isAdmin: true }),
    );
    await assertSucceeds(raceToCategoryWrite(userDb('admin-1', 'admin1@example.com')));
  });

  it('A user without a valid admins/{uid} record cannot access admin operations', async () => {
    await assertFails(raceToCategoryWrite(userDb('user-9', 'user9@example.com')));
  });

  it('An admin record with a mismatched UID cannot authorize access', async () => {
    await seed((db) =>
      setDoc(doc(db, 'admins', 'admin-2'), { uid: 'not-admin-2', isAdmin: true }),
    );
    await assertFails(raceToCategoryWrite(userDb('admin-2', 'admin2@example.com')));
  });
});

// ===========================================================================
// Posts
// ===========================================================================
describe('Posts', () => {
  it('Anyone can read published posts (single doc + the app\u2019s filtered list query)', async () => {
    await seed(async (db) => {
      await setDoc(doc(db, 'posts', 'p1'), post());
      await setDoc(doc(db, 'posts', 'p1-draft'), post({ isPublished: false }));
    });
    const db = nobodyDb();
    await assertSucceeds(getDoc(doc(db, 'posts', 'p1')));
    // The app's primary read path: where('isPublished', '==', true).
    await assertSucceeds(
      getDocs(query(collection(db, 'posts'), where('isPublished', '==', true))),
    );
    // An UNFILTERED list is rejected for non-admins (rules are not filters).
    await assertFails(getDocs(collection(db, 'posts')));
  });

  it('Ordinary users cannot read unpublished posts', async () => {
    await seed((db) => setDoc(doc(db, 'posts', 'p2'), post({ isPublished: false })));
    await assertFails(getDoc(doc(userDb(), 'posts', 'p2')));
  });

  it('Ordinary users cannot create, delete or edit post content', async () => {
    await seed((db) => setDoc(doc(db, 'posts', 'p3'), post()));
    const db = userDb();
    await assertFails(setDoc(doc(db, 'posts', 'p-new'), post()));
    await assertFails(updateDoc(doc(db, 'posts', 'p3'), { title: 'Hacked' }));
    await assertFails(updateDoc(doc(db, 'posts', 'p3'), { description: 'Hacked' }));
    await assertFails(deleteDoc(doc(db, 'posts', 'p3')));
  });

  it('Permitted counter updates succeed (no sign-in required)', async () => {
    await seed((db) => setDoc(doc(db, 'posts', 'p4'), post({ viewsCount: 5, likesCount: 2 })));
    const db = nobodyDb();
    await assertSucceeds(updateDoc(doc(db, 'posts', 'p4'), { viewsCount: 6 }));
    await assertSucceeds(updateDoc(doc(db, 'posts', 'p4'), { likesCount: 3 }));
    await assertSucceeds(updateDoc(doc(db, 'posts', 'p4'), { likesCount: 2 }));
  });

  it('Invalid or negative counter updates fail', async () => {
    await seed((db) => setDoc(doc(db, 'posts', 'p5'), post({ viewsCount: 5, likesCount: 0 })));
    const db = nobodyDb();
    await assertFails(updateDoc(doc(db, 'posts', 'p5'), { viewsCount: 10 })); // jump of +5
    await assertFails(updateDoc(doc(db, 'posts', 'p5'), { viewsCount: 4 })); // decrease
    await assertFails(updateDoc(doc(db, 'posts', 'p5'), { likesCount: -1 })); // negative
    await assertFails(updateDoc(doc(db, 'posts', 'p5'), { likesCount: 2 })); // jump of +2
    await assertFails(
      updateDoc(doc(db, 'posts', 'p5'), { viewsCount: 6, title: 'sneak' }),
    ); // counter move bundled with a content edit
  });
});

// ===========================================================================
// Categories
// ===========================================================================
describe('Categories', () => {
  it('Public reads succeed', async () => {
    await seed((db) => setDoc(doc(db, 'categories', 'c1'), { name: 'Tech' }));
    await assertSucceeds(getDoc(doc(nobodyDb(), 'categories', 'c1')));
    await assertSucceeds(getDocs(collection(nobodyDb(), 'categories')));
  });

  it('Ordinary user writes fail', async () => {
    await assertFails(setDoc(doc(userDb(), 'categories', 'c2'), { name: 'X' }));
    await assertFails(
      setDoc(doc(userDb(), 'categories', 'c2'), { name: 'X' }, { merge: true }),
    );
  });

  it('Admin writes succeed', async () => {
    await seed((db) => setDoc(doc(db, 'admins', 'admin-1'), { uid: 'admin-1', isAdmin: true }));
    await assertSucceeds(
      setDoc(doc(userDb('admin-1'), 'categories', 'c3'), { name: 'Y' }),
    );
  });
});

// ===========================================================================
// Notifications
// ===========================================================================
describe('Notifications', () => {
  it('Signed-in users can read notifications', async () => {
    await seed((db) => setDoc(doc(db, 'notifications', 'n1'), { publishedAt: new Date() }));
    await assertSucceeds(getDoc(doc(userDb(), 'notifications', 'n1')));
  });

  it('Anonymous authenticated users can read notifications', async () => {
    await seed((db) => setDoc(doc(db, 'notifications', 'n2'), { publishedAt: new Date() }));
    await assertSucceeds(getDoc(doc(anonDb(), 'notifications', 'n2')));
    await assertSucceeds(getDocs(collection(anonDb(), 'notifications')));
  });

  it('Clients cannot write notification records', async () => {
    await assertFails(setDoc(doc(userDb(), 'notifications', 'n3'), { publishedAt: new Date() }));
    await assertFails(setDoc(doc(anonDb(), 'notifications', 'n4'), { publishedAt: new Date() }));
    await assertFails(setDoc(doc(superAdminDb(), 'notifications', 'n5'), { publishedAt: new Date() }));
  });

  it('Users can only access their own notification read markers', async () => {
    const db = anonDb('anon-1');
    await assertSucceeds(
      setDoc(doc(db, 'users', 'anon-1', 'notificationReads', 'n1'), { readAt: new Date() }),
    );
    await assertSucceeds(getDoc(doc(db, 'users', 'anon-1', 'notificationReads', 'n1')));
    await assertSucceeds(
      getDocs(
        query(
          collection(db, 'users', 'anon-1', 'notificationReads'),
          where('__name__', 'in', ['n1']),
        ),
      ),
    );
    // Another user's markers are off limits.
    await assertFails(
      setDoc(doc(db, 'users', 'anon-2', 'notificationReads', 'n1'), { readAt: new Date() }),
    );
    await assertFails(getDoc(doc(db, 'users', 'anon-2', 'notificationReads', 'n1')));
  });
});

// ===========================================================================
// Push tokens (users/{uid}/fcmTokens)
// ===========================================================================
describe('Push tokens', () => {
  it('Owners can register, read, update and remove their own token', async () => {
    const db = anonDb('anon-1');
    const tokenRef = doc(db, 'users', 'anon-1', 'fcmTokens', 'token-abc');

    await assertSucceeds(
      setDoc(tokenRef, { token: 'token-abc', platform: 'android', updatedAt: new Date() }),
    );
    await assertSucceeds(getDoc(tokenRef));
    await assertSucceeds(
      setDoc(tokenRef, { platform: 'android', updatedAt: new Date() }, { merge: true }),
    );
    await assertSucceeds(deleteDoc(tokenRef));
  });

  it("An owner cannot touch another user's token", async () => {
    await assertFails(
      setDoc(doc(anonDb('anon-1'), 'users', 'anon-2', 'fcmTokens', 'token-x'), {
        token: 'token-x',
      }),
    );

    await seed((db) =>
      setDoc(doc(db, 'users', 'anon-2', 'fcmTokens', 'token-x'), { token: 'token-x' }),
    );
    await assertFails(getDoc(doc(anonDb('anon-1'), 'users', 'anon-2', 'fcmTokens', 'token-x')));
    await assertFails(
      deleteDoc(doc(anonDb('anon-1'), 'users', 'anon-2', 'fcmTokens', 'token-x')),
    );
  });

  it('Unauthenticated clients cannot write tokens', async () => {
    await assertFails(
      setDoc(doc(nobodyDb(), 'users', 'anon-1', 'fcmTokens', 'token-x'), { token: 'token-x' }),
    );
  });
});

// ===========================================================================
// Profile migration compatibility
//
// These tests DOCUMENT the current rules behaviour for a legacy `users/{uid}`
// document. They do NOT weaken the rules.
// ===========================================================================
describe('Profile migration compatibility (legacy `createdAt` field)', () => {
  const legacyWrite = (db) =>
    setDoc(
      doc(db, 'users', 'user-1'),
      { lastLoginAt: new Date(), updatedAt: new Date(), status: 'active' },
      { merge: true },
    );

  it('RULES REJECT an otherwise valid owner update when the legacy document has extra fields', async () => {
    // Shape produced by an earlier AppUser.toFirestore(), which emitted
    // `createdAt` — a key absent from validUserShape()'s allow-list.
    await seed((db) =>
      setDoc(doc(db, 'users', 'user-1'), {
        id: 'user-1',
        email: 'user1@example.com',
        isAdmin: false,
        isSuperAdmin: false,
        status: 'active',
        createdAt: new Date(),
        updatedAt: new Date(),
      }),
    );

    // validUserShape() evaluates keys().hasOnly([...7 keys...]) against the
    // MERGED document, so the surviving `createdAt` makes the shape invalid.
    await assertFails(legacyWrite(userDb('user-1', 'user1@example.com')));
  });

  it('CONTROL: the same update succeeds once the document carries only allowed keys', async () => {
    await seed((db) => setDoc(doc(db, 'users', 'user-1'), validUser('user-1', 'user1@example.com')));
    await assertSucceeds(legacyWrite(userDb('user-1', 'user1@example.com')));
  });
});
