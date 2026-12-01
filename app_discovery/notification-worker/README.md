# boriif-notification-sender

A self-contained Cloudflare Worker that turns a published **Boriif Tech** post
into a Firebase Cloud Messaging (FCM) push notification.

Flow: Flutter `AdminService.publishPost()` &rarr; this Worker &rarr; FCM HTTP v1.

The Worker is the only component allowed to write `notifications/{postId}`
(Firestore rules reject client writes), and it holds the Firebase
service-account credentials that must never ship inside the Flutter app.

> **Status: NOT deployed.** This project is committed as source code only.
> Nothing has been built, deployed, or wired into the app yet. Background push
> **cannot work** until the Worker is deployed and its URL is wired into the
> Flutter app (see *Manual deployment steps* below).

---

## What it does

For each `POST` request (body `{ "postId": "<id>" }`) with a valid
`Authorization: Bearer <Firebase ID token>` header, the Worker:

1. **Verifies the Firebase ID token** (RS256 signature against Google's rotating
   public certs + standard claim checks: `aud`, `iss`, `sub`, `exp`, `iat`).
2. **Authorizes the caller** exactly like the Firestore `isAdmin()` rules:
   a verified super administrator (`email_verified === true` and
   `email === "hisakkedi@gmail.com"`), **or** an `admins/{uid}` document with
   `isAdmin == true` and `uid == <caller uid>`.
3. **Independently re-reads** `posts/{postId}` and confirms `isPublished == true`
   (the client is never trusted).
4. **Guarantees idempotency**: the notification document id *is* the post id, so
   an existing `notifications/{postId}` returns `{ "ok": true, "duplicate": true }`
   without sending again.
5. **Writes** `notifications/{postId}` with `postId`, `title`,
   `shortDescription`, `imageUrl` (only when present), `postType`, `categoryId`
   and a `publishedAt` timestamp.
6. **Collects every device token** from the `fcmTokens` collection group.
7. **Sends** an FCM HTTP v1 message per token; dead tokens
   (`UNREGISTERED` / `NOT_FOUND` / `INVALID_ARGUMENT`) are deleted best-effort.
8. **Responds** `{ "ok": true, "sent": <n>, "failed": <n>, "duplicate": false }`.

Everything runs on Cloudflare's free tier and Firebase's Spark plan (FCM is
free; Firestore usage is minimal). No paid services are used.

### Response codes

| Status | Body                                   | Meaning                              |
| ------ | -------------------------------------- | ------------------------------------ |
| 200    | `{ ok: true, sent, failed, duplicate }` | Handled (or already handled)         |
| 400    | `{ ok: false, error: "bad_request" }`   | Missing/invalid `postId`             |
| 401    | `{ ok: false, error: "unauthorized" }`  | Missing/invalid ID token             |
| 403    | `{ ok: false, error: "forbidden" }`     | Caller is not an administrator       |
| 404    | `{ ok: false, error: "not_found" }`     | Post document does not exist         |
| 405    | `{ ok: false, error: "method_not_allowed" }` | Non-POST request               |
| 409    | `{ ok: false, error: "not_published" }` | Post exists but is not published     |
| 500    | `{ ok: false, error: "internal" }`      | Unexpected failure (no details leak) |

---

## Configuration

### Non-secret variables (already set in `wrangler.toml`)

| Variable             | Value                  |
| -------------------- | ---------------------- |
| `FIREBASE_PROJECT_ID`| `borif-tech`           |
| `SUPER_ADMIN_EMAIL`  | `hisakkedi@gmail.com`  |

### Secrets (MUST be set with `wrangler secret put`, never committed)

| Secret                  | Description                                              |
| ----------------------- | -------------------------------------------------------- |
| `FIREBASE_CLIENT_EMAIL` | Service-account email from the JSON key                  |
| `FIREBASE_PRIVATE_KEY`  | Service-account private key (PEM, with `\n` escapes)     |

---

## Local development

1. Install dependencies (not run automatically):
   ```bash
   npm install
   ```
2. Copy the example env file and fill in the real values:
   ```bash
   cp .dev.vars.example .dev.vars
   ```
   `.dev.vars` is git-ignored. Never commit it.
3. Type-check:
   ```bash
   npm run typecheck
   ```
4. Run locally:
   ```bash
   npm run dev
   ```

---

## Manual deployment steps (for a human, later)

These are **not** performed by this change. Background push will not work until
they are completed.

1. **Create a Firebase service account.**
   - Firebase console &rarr; *Project settings* &rarr; *Service accounts* &rarr;
     *Generate new private key* for project `borif-tech`.
   - This downloads a JSON key containing `client_email` and `private_key`.
   - Keep the JSON file out of the repository.
   - Ensure the **Cloud Messaging API (HTTP v1)** is enabled for the project.
2. **Install Worker dependencies** (if not done already):
   ```bash
   cd app_discovery/notification-worker
   npm install
   ```
3. **Set the Worker secrets** (values from the JSON key; run one at a time):
   ```bash
   npx wrangler secret put FIREBASE_CLIENT_EMAIL   # paste client_email
   npx wrangler secret put FIREBASE_PRIVATE_KEY    # paste private_key (keep \n escapes)
   ```
   `FIREBASE_PROJECT_ID` and `SUPER_ADMIN_EMAIL` are already provided in
   `wrangler.toml` and do not need to be set as secrets.
4. **Deploy** (after `wrangler login` / auth):
   ```bash
   npm run deploy
   ```
   Wrangler prints the deployed URL, e.g.
   `https://boriif-notification-sender.<your-subdomain>.workers.dev`.
5. **Wire the URL into the Flutter app.**
   - Add the deployed URL wherever `AdminService.publishPost()` should notify the
     Worker (a config constant / env value in the app).
   - `publishPost()` should `POST` `{ "postId": "<id>" }` to that URL with the
     current user's Firebase ID token (`Authorization: Bearer <idToken>`).
   - Send that request best-effort only — a failure must never block publishing.
