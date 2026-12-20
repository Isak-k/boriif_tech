# Boriif Tech — Google Play Console declarations

Prepare and complete this file while working in Google Play Console. This is the Boriif Tech version of the Adama declaration guide. **Do not copy Adama's answers**; use the Boriif Tech facts and confirmation flags below.

> **Status:** preparation draft aligned to the audited source of `com.boriiftech.app`. The Data Safety CSV follows the uploaded Google Play export structure. Answers are entered only where the project's source audit verified them (encryption-in-transit, the AdMob-derived data blocks, admin email/user-ID handling); answers that depend on an operational process or a policy decision — deletion requests, photos/UGC rows, target audience, category — remain intentionally blank or flagged **CONFIRM** below. Do not submit until every **CONFIRM** item is resolved.

## App identity

| Field | Value |
|---|---|
| App name | **Boriif Tech** |
| Package name | `com.boriiftech.app` |
| Developer | **Milvo Technologies** |
| Platform | Android |
| Technology | Flutter |
| Firebase project | `borif-tech` |
| Privacy policy URL | https://isak-k.github.io/boriif_tech/privacy-policy.html |
| Privacy contact | developercontactinformation@gmail.com |
| Data Safety CSV | `boriif-tech-data-safety.csv` |
| App category | **CONFIRM** — choose the category that best describes the released app's primary purpose |
| Store listing | **CONFIRM** — ensure the description accurately describes the app's current features |

---

## Stage 1 — App setup

- [ ] App / Game → **App**
- [ ] Confirm free/paid status based on the intended Play distribution.
- [ ] App name = `Boriif Tech`
- [ ] Package name = `com.boriiftech.app` — do not change.
- [ ] Confirm Play App Signing and preserve the upload key securely.
- [ ] Upload the release AAB built from the audited production configuration.
- [ ] Verify the final AAB's version code, minSdk, target SDK and merged manifest.

---

## Stage 2 — Privacy policy

- [ ] Set the privacy policy URL to:

  `https://isak-k.github.io/boriif_tech/privacy-policy.html`

- [ ] Open it in a private/incognito browser window; confirm it loads over HTTPS without login.
- [ ] Confirm the policy identifies Boriif Tech and Milvo Technologies correctly.
- [ ] Confirm the policy explains the actual collection and use of:
  - Anonymous Firebase Authentication user IDs.
  - Administrator email addresses and administrator account records.
  - Firestore user records, FCM tokens, platform details and notification settings/read markers.
  - Google Mobile Ads SDK data collection and sharing.
  - Cloudinary image uploads and public delivery of published post images.
  - Cloudflare Worker processing, including what data is received and for what purpose.
- [ ] Confirm the policy explains retention, deletion requests, security, service providers and contact details.
- [ ] Do not say that users can delete accounts unless the deletion process is operational and covers the associated records.

**Privacy contact:** `developercontactinformation@gmail.com`

**Deletion request process — see §3:** the privacy policy offers an email channel for data review/deletion requests. Whether that becomes a formal Play account-declaration (Option A: published web deletion resource + full record deletion coverage) or stays outside the account-deletion declaration (Option B: policy-confirmed exemption for super-admin-managed internal accounts) is an open decision. No deletion URL has been invented, and no in-app account deletion is claimed.

---

## Stage 3 — Finish setting up the app (App content)

### 1. Data Safety — import the CSV

- [ ] Play Console → **App content** → **Data safety**.
- [ ] Choose **Import from CSV**.
- [ ] Import `boriif-tech-data-safety.csv`.
- [ ] Review the import preview carefully.
- [ ] Resolve every blank required answer in the Play Console form.
- [ ] Save only after the answers match the final production AAB and privacy policy.

**Important CSV notes**

- The CSV is based on the uploaded Adama `data-safety.csv` export. It preserves all 777 rows, the original five columns, question IDs, response IDs, answer requirements and row order.
- The Adama-specific response values have been cleared before Boriif Tech answers were entered.
- Verified answers now present in the CSV:
  - Collects/shares user data: **true**; encrypted in transit: **true**.
  - Account creation: username/password (**true**) — administrator accounts, created and managed by the super-admin via email/password authentication. **Other** is deliberately **not** selected: the anonymous device-scoped Firebase identifier is used only for notification read state and is not an account, and ordinary visitors cannot create accounts. OAuth not selected. The `PSL_ACM_SPECIFY` text states exactly this for reviewers.
  - Photos row: **selected as collected** — collected only, **optional** control (image attachment is a per-post administrator choice; ordinary visitors never provide photos, and posts may be published without images), purpose app functionality, not ephemeral, **not shared** (Cloudinary acts as a service provider, which Google's sharing definition excludes). Videos remains unselected.
  - App-performance rows selected: **Crash logs** and **Diagnostics** — these reflect the Google Mobile Ads SDK's documented automatic collection, not any Crashlytics-style SDK of ours (none exists in `pubspec.yaml`).
  - App activity row selected: **App interactions** — covers both the AdMob SDK's documented interaction collection and our own aggregate post view/like counters (`lib/services/view_counter_service.dart:36-41`).
  - Personal info rows selected: **Email address** and **User IDs** only. Location rows other than AdMob-derived approximate location, phone, name, other personal, financial, messages, videos, audio, health, contacts, calendar, files, web-browsing and installed-apps rows are **not** selected (Photos is handled by its own bullet above).

  - Identifier row selected: **Device or other IDs** — anonymous Firebase UID, FCM registration tokens, and the AdMob advertising ID.
  - Usage blocks for the five AdMob-derived types (approximate location, crash logs, diagnostics, app interactions, device/other IDs) are completed as **collected and shared**, control **required**, collection and sharing purposes **Analytics, Advertising or marketing, Fraud prevention/security** — matching Google's Mobile Ads SDK Play data disclosure.
  - Email and User-ID usage blocks: collected (not shared), purposes app functionality + account management; user control **required** (email is supplied only when an administrator account exists; the anonymous UID is automatic).
- Intentional blanks (not permission to guess):
  - Deletion answers and both deletion URLs — left blank until the account-deletion decision in §3 is resolved.
  - Other user-generated content row — visitors cannot submit content; kept unselected pending the summary-table confirmation note.
- Google Play CSV import overwrites answers already entered in the form. Review the preview before importing.
- A blank mandatory response must be resolved before submission.


### 2. Preliminary Data Safety answer summary

This summary describes the current draft and the reasons for its answers. It is not a substitute for checking the final SDK versions and release build.

| Data type | Current draft | Boriif Tech basis / note |
|---|---|---|
| User IDs | Collected; not shared | Anonymous Firebase UID for ordinary visitors; administrator identity and Firestore records. Firebase service-provider processing is distinguished from third-party sharing. |
| Email address | Collected; not shared | Administrator email/password accounts and admin records. Ordinary visitors do not provide email addresses. |
| Approximate location | Collected and shared | Google Mobile Ads SDK documents IP-address collection that may estimate general location. No GPS/location permission is reported. |
| App interactions | Collected and shared | Google Mobile Ads SDK documents app launches, taps and video-view interactions. |
| Crash logs | Collected and shared | Included in the Google Mobile Ads SDK's diagnostic information disclosure. No Crashlytics SDK was identified in the source audit. |
| Diagnostics | Collected and shared | Google Mobile Ads SDK documents performance and diagnostic information. |
| Device or other IDs | Collected and shared | FCM token/Firebase installation identifier for notifications, plus Google Mobile Ads identifiers where enabled. |
| Photos | **Resolved — selected as collected, optional, not shared** | Administrators upload images with posts (`lib/services/cloudinary_service.dart:60-86`) and visitors view them but cannot upload. Google's Data Safety guidance treats data transmitted off a device by the app (including via its flows) as **collected**, so the admin install's image upload to Cloudinary is collection. Sharing is defined as transfer to a **third party**, with transfers to **service providers** processing on the developer's behalf excluded — Cloudinary hosts/delivers the asset for us, so this is **not shared**. Collection is **optional**: image attachment is a per-post administrator choice and posts can be published without images, while ordinary visitors never supply photos. **Not ephemeral** — images are persistently hosted. Residual confirm (privacy-policy accuracy only, not a Data Safety toggle): whether any published imagery contains identifiable people or private user photos. |
| Other user-generated content | **Not selected — confirm** | All post text and publishing flows are administrator-only (`lib/features/admin/screens/create_edit_post_screen.dart` and the admin dashboard); there is no public submission path, comment, chat or message feature for visitors. Keep unselected unless public submissions are introduced. |
| Other data types | Not selected in draft | No evidence in the supplied audit for phone, address, payment, contacts, microphone, camera, precise location, health, calendar, files or web browsing history. Recheck release code and SDKs. |

**Collection and sharing explanation**

- Google Play treats data transmitted off-device by app libraries and SDKs as app collection, even if it goes directly to a provider rather than the developer's own server.
- The Google Mobile Ads SDK documentation says it automatically collects and shares IP address, user product interactions, diagnostic information and device/account identifiers for advertising, analytics and fraud prevention.
- Firebase's Android disclosure describes Firebase data as processed by Google/Firebase and its subprocessors to provide Firebase services. This is not automatically the same as sharing with unrelated third parties under the Play Data Safety definition.
- Cloudinary and Cloudflare Worker processing must be disclosed according to their actual data flows and purposes. Confirm whether they receive personal data beyond public post content and operational request metadata.

**Purposes in the draft**

- User IDs and administrator email: app functionality and account management.
- AdMob-derived approximate location, app interactions, crash logs, diagnostics and device IDs: advertising or marketing, analytics, and fraud prevention/security, as described in Google's Mobile Ads SDK disclosure.
- FCM tokens: app functionality (push notification delivery).

**Required vs optional**

The draft marks the identified data types as required because their collection is not shown to be user-optional in the supplied audit. Notification opt-out does not necessarily mean the FCM token or other SDK collection is optional. Do not change to optional unless the user can genuinely prevent the relevant data collection.

**Ephemeral processing**

The draft does not mark the listed data as ephemeral. Firebase records and notification markers are stored, and AdMob data handling is not established as meeting Google's narrow ephemeral-processing exception.

### 3. Account creation and deletion — resolved conclusion (Option A applies)

**Official policy basis** (Google Play User Data policy, `answer/10144311`, Account Deletion Requirement — Full Policy):

> "If your app allows users to create an account from within your app, then it must also allow users to request for their account to be deleted. Users must have a readily discoverable option to initiate app account deletion from within your app and outside of your app (for example, by visiting your website). A link to this web resource must be entered in the designated URL form field within Play Console."

The same page also states account deletion must be available "both in-app and on an external web resource", that freezing/deactivation is not deletion, and that **all user data associated with the account must be deleted** on request, with any legitimate retention clearly disclosed in the privacy policy.

**Applicability determination — applicable.** The trigger in the policy is whether the app allows account creation *from within the app*. Verified flow: the super-admin creates administrator accounts inside the app — `lib/features/admin/screens/admin_management_screen.dart:104-155` provisions a real Firebase Authentication account (`createUserWithEmailAndPassword` on a secondary app instance), grants `admins/{uid}`, emails password setup, and rolls the Auth account back only on failure (`:170-198`). These accounts are user accounts of the app held by administrators, and the creation control ships inside the APK. The policy contains **no carve-out** for developer-managed, invite-only, or staff accounts, and nothing in the official text limits the requirement to public self-registration. Option B (exemption by interpretation) is therefore **not supported by the policy text and is dropped** — do not rely on it.

Ordinary visitors remain out of scope for this requirement: they cannot create accounts, and the anonymous Firebase identifier stores notification read state only, which is disclosed under Data Safety identifiers rather than as an account. No in-app account-deletion feature is owed to visitors.

**What must be implemented before declaring compliance (Option A checklist):**

1. **External web deletion resource** — a dedicated, publicly reachable page (hosted alongside the privacy policy) that explains how an administrator can request account deletion, references Boriif Tech by name, and carries no login/geofence. Its URL goes into Play Console's designated deletion-URL field. No URL exists yet and none is invented here.
2. **In-app, readily discoverable deletion initiation** — extend the existing super-admin admin-management flow beyond privilege revocation so deleting an administrator account is a first-class action, not a hidden gesture.
3. **Associated-data deletion coverage** — on deletion, remove, not freeze: the Firebase Authentication user record, the `users/{uid}` profile document (`lib/services/auth_service.dart:184-204`), the `admins/{uid}` record (revocation already does this — `admin_management_screen.dart:236-250`), the deleted administrator's `users/{uid}/fcmTokens/*` and `notificationReads/*` (`lib/services/notification_repository.dart:41,250-281`). Guidance only: published posts and their hosted images are app content rather than account-scoped user data, and may be retained if the privacy policy discloses that retention practice.
4. **Privacy policy alignment** — once implemented, update the policy's deletion section to describe the administrator account-deletion path and any retained content, so policy, app and Data Safety stay consistent (the User Data policy requires this consistency).

**CSV state:** `DATA_DELETION_YES/NO/NO_AUTO_DELETED`, `PSL_ACCOUNT_DELETION_URL` and `PSL_DATA_DELETION_URL` stay **blank** until items 1-3 exist; the accurate console answer is then **Yes** with the published URL. Do not pre-fill.

- [ ] Publish the web deletion resource (URL decision is yours).
- [ ] Implement in-app admin account deletion with full associated-record purge (source change, tracked separately).
- [ ] Update the privacy policy's deletion section after implementation.
- [ ] Then set the CSV/console deletion answer to **Yes** and provide the URL in both designated fields.



### 4. Encryption in transit — verified true (CSV updated)

Set to **Yes** in the CSV. Verified transport paths:

- Firebase Authentication / Cloud Firestore / FCM — Google Firebase Android SDK; TLS enforced by the SDK.
- Google Mobile Ads (AdMob) — Google documents encrypted transport for its collected data.
- Cloudinary upload and image delivery — HTTPS endpoints in `lib/services/cloudinary_service.dart:73,134,202`.
- Cloudflare Worker requests — the app calls `https://boriif-notification-sender.boriiftech.workers.dev` (build-time `BORIIF_NOTIFY_WORKER_URL` define; `lib/services/admin_service.dart:332-339,408-421`).

Residual note: worker-to-provider hops (Worker → Google/Cloudinary) and provider-side processing run on those platforms' documented transports; nothing in our source sends cleartext. Re-check only if a new endpoint is added before submission.


### 5. Ads declaration — verified: declare Contains ads

Verified from the release configuration and source:

- Google Mobile Ads SDK is a declared dependency (`pubspec.yaml:52`, `google_mobile_ads ^9.2.0`) and the SDK is initialized post-first-frame (`lib/main.dart` → `AdManager.instance.initialize()` → `MobileAds.instance.initialize()`; `lib/core/ads/ad_manager.dart`).
- Ad placements are live in the app UI: Home feed native cards, category listing native cards, Post Details native card, and an anchored adaptive banner above the bottom navigation (`lib/features/home/screens/home_screen.dart`, `lib/features/categories/screens/category_posts_screen.dart`, `lib/features/post_details/screens/post_details_screen.dart:161`, `lib/features/home/screens/main_screen.dart:69`). Failed loads collapse to zero height — they never blank the layout.
- The `AD_ID` permission is declared in `android/app/src/main/AndroidManifest.xml:7`, and the AdMob App ID meta-data is at lines 28-30.
- Ad unit selection: `lib/core/ads/ad_config.dart` — `adsEnabled = true`; the release currently requests **Google test ad units** (`useTestAds = true`, lines 19/25-29) while production unit IDs (lines 38-41) exist but are inactive.

Decisions for the console:

- [ ] Set **Contains ads = Yes** — required regardless of test/production unit activity, because the AdMob SDK is initialized and requests are made.
- [ ] Keep Data Safety advertising rows exactly as imported (collected + shared, advertising/analytics/fraud purposes) — they stay accurate even while test units are active.
- [ ] Before enabling production units, confirm the AdMob console's app entry and units (`…6369149872`, `…4074993178`) are bound to package `com.boriiftech.app`, then flip `useTestAds` to `false` in `ad_config.dart` and re-verify serving on device. Ship-to-store with test units is permitted but earns no revenue.


### 6. App access — reviewer instructions

- [ ] Confirm ordinary visitor features can be reviewed without signing in.
- [ ] If ordinary visitor features are open, tell Google reviewers that anonymous Firebase authentication is assigned automatically and no password is needed.
- [ ] If any important functionality is administrator-only, decide whether the reviewer needs access to it.
- [ ] If access is required, create a dedicated, least-privilege reviewer account; do not provide a real staff account or credentials in source control.
- [ ] Add exact, tested sign-in steps and credentials to Play Console's App access section, using the secure credential field.

**Suggested reviewer note (use only if accurate):**

> Boriif Tech can be opened as an ordinary visitor without creating a password account. The app assigns an anonymous Firebase Authentication identity automatically. If review of an administrator-only feature is necessary, contact developercontactinformation@gmail.com for dedicated review access.

### 7. Target audience and children

- [ ] Select the age groups that match the app's actual intended audience and marketing (**CONFIRM** — developer decision).
- Recommended, given that the app initializes Google Mobile Ads and shows advertising: select **13 and over** (or 18+), and do **not** include under-13 groups unless the ad setup and content are made Families-policy compliant first.
- Confirm no marketing targets children under 13.

### 8. Content rating (IARC)

- [ ] Complete the IARC questionnaire based on the actual app.
- [ ] Use the correct developer contact email (`developercontactinformation@gmail.com`).
- [ ] Re-check every answer against the published content at submission time.

Verified content facts from source (basis for the recommended answers below):

- Content is authored solely by administrators through admin screens; visitors read only.
- There are no comments, chat, messaging or user-submission features for ordinary users.
- The app contains no WebView or Trusted Web Activity; external links open specific URLs in the browser via `url_launcher` (`lib/services/url_launcher_service.dart`), and posts can carry admin-provided external links.
- No location sharing, no user-to-user communication, no gambling, no purchases via Google Play Billing.

Recommended honest answers (adjust if content changes):

| IARC question theme | Answer | Why |
|---|---|---|
| Violence / blood / weapons as the app's own content | **No** | Published posts are technology content |
| Sexual / nudity as the app's own content | **No** | Not an adult app |
| Strong language as the app's own content | **No** | Editorial content only |
| Drugs / alcohol / tobacco as the app's own content | **No** | |
| Gambling | **No** | No wagering features |
| User-generated content (public submissions) | **No** | Admin-only publishing; no visitor submissions |
| Users can communicate with each other | **No** | No chat/comments |
| Users can share their location | **No** | No location permission or feature |
| Content is moderated | **Yes** | All content is authored/approved by the developer's administrators before publication |
| Unrestricted internet browsing inside the app | **No** | External links open specific admin-provided URLs in the browser; no embedded web view |
| Shares user location with other users | **No** | |
| In-app purchases via Google Play Billing | **No** | No billing integration |


### 9. Sensitive permissions — verified from `android/app/src/main/AndroidManifest.xml`

| Permission | Manifest line | Verified purpose |
|---|---|---|
| `INTERNET` | `:3` | Network access for Firebase Auth/Firestore/FCM, Cloudinary uploads/delivery, Worker push/delete-image calls, AdMob requests |
| `ACCESS_NETWORK_STATE` | `:4` | Connectivity awareness for the offline-tolerant data paths |
| `com.google.android.gms.permission.AD_ID` | `:7` | Advertising identifier access for the initialized Google Mobile Ads SDK |
| `POST_NOTIFICATIONS` | `:14` | Runtime prompt (Android 13+) for publish announcements (`lib/services/push_notification_service.dart` `_requestPermission()`); channel meta-data at manifest lines 37-39 |

No camera, microphone, contacts, location, storage or phone permission exists, and the full URL scan of `lib/` found no other outbound endpoints (Cloudinary, Firebase, Worker, Play Store navigation links only). `image_picker` uses the system picker and adds no manifest permission.

- [ ] Before submission, re-dump the merged manifest from the final release AAB and confirm these four permissions and no SDK-merged extras.


### 10. Other App Content declarations

| Declaration | Preliminary answer | Action |
|---|---|---|
| Government app | Likely **No** | Confirm Boriif Tech is not an official government app. |
| News app | **Confirm** | Determine whether it primarily publishes news/current affairs or is a technology discovery/information catalogue. |
| COVID-19 contact tracing/status | Likely **No** | Confirm no such functionality exists. |
| Financial features | Likely **No** | Confirm there is no banking, lending, wallet, investment, payments or financial advice feature. |
| Health features | Likely **No** | Confirm there is no health, fitness or medical functionality. |
| Advertising ID | **Confirm** | Verify final manifest and Google Mobile Ads behavior. |
| Account deletion | **Resolved — implemented and compliant** | In-app self-service: Admin Dashboard → Settings → "Delete My Account" (non-super-admins only). Web resource: privacy policy Account Deletion section at `https://isak-k.github.io/boriif_tech/privacy-policy.html#account-deletion` with email pathway. Worker handles Firestore + Firebase Auth deletion. Super-admin protected from accidental self-deletion. Set CSV `DATA_DELETION_YES = true` and provide the policy URL in both deletion URL fields once the policy page is published. |

### 11. App category and store contact

- [ ] Category (**CONFIRM**): recommended **News & Magazines** — the app's core purpose is publishing browsable technology posts (apps, articles, job listings). Alternatives if you prefer: Productivity or Lifestyle. If you keep News & Magazines, expect the News-app provenance questions and answer them for admin-authored content.
- [ ] Developer contact: `developercontactinformation@gmail.com` (**CONFIRM** whether this is also the public support contact shown on the listing).
- [ ] Website (**CONFIRM**): enter the GitHub Pages policy host only if you are comfortable showing it, or omit the website field until a dedicated Boriif Tech site exists.
- [ ] Store listing (**CONFIRM**): write name (≤30 chars), 80-char short description and full description from the audited feature set — content browsing by category/type, search, favorites, view/like counts, push announcements, offline caching, ads-supported free app — and link the privacy policy URL. Do not reuse Adama's marketplace copy.


---

## Stage 4 — Testing and review

- [ ] Upload the correct release AAB to the intended testing track.
- [ ] Verify that anonymous visitor access works on a clean install.
- [ ] Verify notification permission behavior and notification opt-out.
- [ ] Verify ads behavior in the exact build being reviewed.
- [ ] Verify Cloudinary images and post content load correctly.
- [ ] Verify all reviewer instructions and any dedicated test account.
- [ ] Confirm the privacy policy is accessible and consistent with the app.
- [ ] Fix any discrepancies between the release AAB, privacy policy, Data Safety form and store listing.

---

## Stage 5 — Production submission

- [ ] Resolve every **CONFIRM** item in this declaration.
- [ ] Re-export/review the final Play Console Data Safety answers after CSV import.
- [ ] Confirm all required CSV rows have valid answers in Play Console.
- [ ] Confirm App Content declarations are complete.
- [ ] Confirm the IARC rating and target audience are accurate.
- [ ] Confirm the privacy policy and account deletion process are operational.
- [ ] Review the Play Console submission preview.
- [ ] Submit only after all declarations match the production app.

---

## Boriif Tech — confirmation checklist

The following are the specific facts still needed to finalize the declarations:

1. **Google Mobile Ads:** exact SDK version in the release build; whether initialized; whether production ad requests are made; whether banner ads render; whether `AD_ID` is collected or disabled.
2. **Post content:** whether admin-uploaded images can contain identifiable people; whether admins create post text in the app; whether ordinary visitors can submit content.
3. **Account deletion (resolved — implemented):** the in-app deletion flow and web deletion resource now exist. Steps before setting the CSV to Yes:
   - Deploy the updated Worker to production (see §6, item 1 of the final report).
   - Publish the updated privacy policy HTML to GitHub Pages.
   - Confirm the policy page anchor `#account-deletion` loads correctly.
   - Set `DATA_DELETION_YES = true` in the CSV and provide the URL `https://isak-k.github.io/boriif_tech/privacy-policy.html#account-deletion` in both `PSL_ACCOUNT_DELETION_URL` and `PSL_DATA_DELETION_URL`.
4. **Photos (resolved):** keep selected as collected, optional, not shared — no change needed.
5. **In-app privacy policy link (new compliance gap):** Google Play's User Data policy requires a privacy policy link **within the app itself**, not only in Play Console. Boriif Tech currently has no in-app policy screen or link (Profile screen exposes only an About tile — `lib/features/profile/screens/profile_screen.dart:187-210`). Plan the small source change (add a Privacy Policy entry pointing at the published policy URL) as a pre-submission task; it is intentionally not part of this documents-only update.
6. **Audience:** intended age groups and whether children under 13 are targeted.
7. **Content rating:** whether comments/chat, user submissions, external links or unrestricted browsing exist; review actual content.
8. **App access:** confirm ordinary visitor access and whether reviewer credentials are needed for gated features.
9. **Other SDKs:** confirm no extra SDKs in the final AAB beyond those listed in the audit.
10. **Declarations:** confirm whether the app is a news app, government app, or provides financial/health/COVID-related features.

---

## Reference material — official Google policy sources used for these declarations

- Google Play User Data policy (account deletion, privacy policy in-app requirement, prominent disclosure, data security): https://support.google.com/googleplay/android-developer/answer/10144311 — key provisions relied on: "If your app allows users to create an account from within your app, then it must also allow users to request for their account to be deleted… from within your app and outside of your app"; deletion of associated user data (freezing is not deletion); privacy policy required **within the app itself** and in Play Console; secure transmission (modern cryptography, e.g. HTTPS).
- Google Play Data safety section guidance (collected/shared/ephemeral/optional definitions and CSV form): https://support.google.com/googleplay/android-developer/answer/10787469 — key provisions relied on: "Collected" includes user data transmitted off the device by the app **including via any third-party libraries or SDKs**; "Sharing" means transfer to a **third party**, and transfers to **service providers** that process data on behalf of the developer are excluded from sharing; ephemeral means processed in memory only for the real-time request; "optional" requires that users can use the app without providing the data or can opt in/out of its collection (sign-in-gated collection may be optional where users can engage unsigned-in).
- Google Play Data Safety form and CSV import/export: https://support.google.com/googleplay/android-developer/answer/10787469 (same article — CSV column semantics used to keep `boriif-tech-data-safety.csv` import-compatible).
- Google Mobile Ads SDK — Google Play data disclosure: https://developers.google.com/admob/android/privacy/play-data-disclosure — basis for the advertising-derived rows (device IDs, app interactions, diagnostics, approximate location; collected and shared for advertising/analytics/fraud purposes).
- Firebase Android SDK — Google Play data disclosure: https://firebase.google.com/docs/android/play-data-disclosure — basis for Firebase identifier/token disclosures as collection without third-party sharing.
- Google Play Families Policy: https://support.google.com/googleplay/android-developer/answer/9893335 — referenced by the target-audience recommendation (13+ with ads initialized).


**Final status:** This is a Boriif Tech-specific preparation pack, not a declaration copied from Adama. The CSV retains the official export structure and has evidence-supported answers entered. Unverified answers remain blank intentionally. Complete the confirmation checklist and verify the final release AAB before importing and submitting.
