/**
 * Boriif Tech - trusted notification sender (Cloudflare Worker).
 *
 * Flutter `AdminService.publishPost()` calls this Worker after a post is
 * published. The Worker:
 *   1. verifies the caller's Firebase ID token,
 *   2. authorizes them as an administrator (mirrors Firestore's `isAdmin()`),
 *   3. independently re-reads the post to confirm it is really published,
 *   4. writes the idempotent `notifications/{postId}` record, and
 *   5. fans out an FCM HTTP v1 push to every registered device token.
 *
 * Only Web platform APIs are used (fetch / crypto.subtle / TextEncoder).
 * Service-account credentials live ONLY in Worker secrets.
 */

interface Env {
  FIREBASE_PROJECT_ID: string;
  SUPER_ADMIN_EMAIL: string;
  FIREBASE_CLIENT_EMAIL: string;
  FIREBASE_PRIVATE_KEY: string;
}

/** Verified Firebase ID token claims (only the fields we rely on). */
interface FirebaseTokenClaims {
  sub: string;
  aud: string;
  iss: string;
  exp: number;
  iat: number;
  email?: string;
  email_verified?: boolean;
  [key: string]: unknown;
}

/** Error carrying an HTTP status + machine-readable code (never a stack trace). */
class HttpError extends Error {
  readonly status: number;
  readonly code: string;
  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

/** A raw Firestore REST value wrapper, e.g. `{ stringValue: "x" }`. */
type FirestoreValue = Record<string, unknown>;

interface FirestoreDocument {
  name: string;
  fields?: Record<string, FirestoreValue>;
}

interface TokenEntry {
  token: string;
  /** Fully-qualified document name, used for best-effort cleanup. */
  name: string;
}

const FIRESTORE_BASE = "https://firestore.googleapis.com/v1";
const GOOGLE_CERTS_URL =
  "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com";
const OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token";
const OAUTH_SCOPE =
  "https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging";
const FCM_CHANNEL_ID = "boriif_announcements";

/** FCM error codes that mean the token is permanently unusable. */
const PERMANENT_FCM_ERRORS = new Set(["UNREGISTERED", "NOT_FOUND", "INVALID_ARGUMENT"]);

// ---------------------------------------------------------------------------
// In-memory caches (per Worker isolate). Safe: values are only ever public
// keys / short-lived tokens, never the service-account private key.
// ---------------------------------------------------------------------------
interface CertCache {
  certs: Map<string, string>;
  expiresAt: number;
}
let certCache: CertCache | null = null;

interface AccessTokenCache {
  token: string;
  expiresAt: number;
}
let accessTokenCache: AccessTokenCache | null = null;

// ---------------------------------------------------------------------------
// Small encoding helpers
// ---------------------------------------------------------------------------

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

/** Decode a base64url string into bytes. */
function base64UrlToBytes(input: string): Uint8Array<ArrayBuffer> {
  let base64 = input.replace(/-/g, "+").replace(/_/g, "/");
  const pad = base64.length % 4;
  if (pad === 2) base64 += "==";
  else if (pad === 3) base64 += "=";
  else if (pad === 1) throw new Error("invalid_base64url");
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

/** Encode bytes as an unpadded base64url string. */
function bytesToBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function stringToBase64Url(value: string): string {
  return bytesToBase64Url(new TextEncoder().encode(value));
}

/** Decode the JSON payload of a JWT segment. */
function decodeJwtPart<T>(part: string): T {
  return JSON.parse(new TextDecoder().decode(base64UrlToBytes(part))) as T;
}

/** Convert a PEM block (SPKI/PKCS#8) to the raw DER bytes WebCrypto expects. */
function pemToArrayBuffer(pem: string): ArrayBuffer {
  const base64 = pem
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

// ---------------------------------------------------------------------------
// Step 2 - Firebase ID token verification
// ---------------------------------------------------------------------------

/** Fetch (and cache) Google's secure-token public certificates. */
async function getSecureTokenCerts(forceRefresh = false): Promise<Map<string, string>> {
  const now = Date.now();
  if (!forceRefresh && certCache && certCache.expiresAt > now + 30_000) {
    return certCache.certs;
  }
  const res = await fetch(GOOGLE_CERTS_URL);
  if (!res.ok) throw new Error("failed_to_fetch_certs");
  const body = (await res.json()) as Record<string, string>;

  let maxAgeSeconds = 300;
  const cacheControl = res.headers.get("Cache-Control");
  if (cacheControl) {
    const match = /max-age=(\d+)/.exec(cacheControl);
    if (match) maxAgeSeconds = parseInt(match[1], 10);
  }

  certCache = {
    certs: new Map(Object.entries(body)),
    expiresAt: now + maxAgeSeconds * 1000,
  };
  return certCache.certs;
}

/**
 * Verify a Firebase ID token: RS256 signature against Google's rotating x509
 * certs, then the standard claim checks. Throws `HttpError(401)` on any
 * failure so the caller never has to distinguish error kinds.
 */
async function verifyFirebaseIdToken(
  idToken: string,
  projectId: string,
): Promise<FirebaseTokenClaims> {
  const parts = idToken.split(".");
  if (parts.length !== 3) throw new HttpError(401, "unauthorized");
  const [headerB64, payloadB64, signatureB64] = parts;

  const header = decodeJwtPart<{ alg?: string; kid?: string }>(headerB64);
  if (header.alg !== "RS256" || !header.kid) throw new HttpError(401, "unauthorized");

  let certs = await getSecureTokenCerts();
  let pem = certs.get(header.kid);
  if (!pem) {
    // The signing key may have rotated since we cached - refresh once.
    certs = await getSecureTokenCerts(true);
    pem = certs.get(header.kid);
  }
  if (!pem) throw new HttpError(401, "unauthorized");

  const key = await crypto.subtle.importKey(
    "spki",
    pemToArrayBuffer(pem),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"],
  );

  const signedData = new TextEncoder().encode(`${headerB64}.${payloadB64}`);
  const signature = base64UrlToBytes(signatureB64);
  const valid = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, signature, signedData);
  if (!valid) throw new HttpError(401, "unauthorized");

  const claims = decodeJwtPart<FirebaseTokenClaims>(payloadB64);
  const nowSeconds = Math.floor(Date.now() / 1000);
  if (claims.aud !== projectId) throw new HttpError(401, "unauthorized");
  if (claims.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new HttpError(401, "unauthorized");
  }
  if (typeof claims.sub !== "string" || claims.sub.length === 0) {
    throw new HttpError(401, "unauthorized");
  }
  if (typeof claims.exp !== "number" || claims.exp <= nowSeconds) {
    throw new HttpError(401, "unauthorized");
  }
  if (typeof claims.iat !== "number" || claims.iat > nowSeconds) {
    throw new HttpError(401, "unauthorized");
  }

  return claims;
}

// ---------------------------------------------------------------------------
// Step 3 - administrator authorization (mirrors Firestore `isAdmin()`)
// ---------------------------------------------------------------------------

/**
 * Authorize the caller exactly like the Firestore rules: a verified super
 * administrator, OR an `admins/{uid}` document whose `isAdmin` is true and
 * whose `uid` equals the caller's own uid.
 */
async function isAuthorizedAdmin(
  claims: FirebaseTokenClaims,
  accessToken: string,
  projectId: string,
  superAdminEmail: string,
): Promise<boolean> {
  if (claims.email_verified === true && claims.email === superAdminEmail) {
    return true;
  }

  const adminPath = `admins/${encodeURIComponent(claims.sub)}`;
  const doc = await fetchDocument(projectId, adminPath, accessToken);
  if (!doc) return false;

  const fields = decodeFirestoreFields(doc.fields ?? {});
  return fields.isAdmin === true && fields.uid === claims.sub;
}

// ---------------------------------------------------------------------------
// Step 4 - service-account OAuth2 access token
// ---------------------------------------------------------------------------

/**
 * Mint (and cache) a Google OAuth2 access token by signing a JWT with the
 * service-account private key. Used for both Firestore REST and FCM.
 */
async function getAccessToken(env: Env): Promise<string> {
  const now = Date.now();
  if (accessTokenCache && accessTokenCache.expiresAt > now + 60_000) {
    return accessTokenCache.token;
  }

  const iat = Math.floor(now / 1000);
  const exp = iat + 3600;
  const signingInput =
    `${stringToBase64Url(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.` +
    stringToBase64Url(
      JSON.stringify({
        iss: env.FIREBASE_CLIENT_EMAIL,
        scope: OAUTH_SCOPE,
        aud: OAUTH_TOKEN_URL,
        iat,
        exp,
      }),
    );

  // The secret may contain literal `\n` escapes (as stored in JSON keys).
  const privateKeyPem = env.FIREBASE_PRIVATE_KEY.replace(/\\n/g, "\n");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(privateKeyPem),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(signingInput),
  );
  const assertion = `${signingInput}.${bytesToBase64Url(new Uint8Array(signature))}`;

  const res = await fetch(OAUTH_TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }).toString(),
  });
  if (!res.ok) throw new Error("failed_to_get_access_token");

  const data = (await res.json()) as { access_token?: string; expires_in?: number };
  if (!data.access_token) throw new Error("failed_to_get_access_token");

  accessTokenCache = {
    token: data.access_token,
    expiresAt: now + (data.expires_in ?? 3600) * 1000,
  };
  return data.access_token;
}

// ---------------------------------------------------------------------------
// Firestore REST helpers
// ---------------------------------------------------------------------------

function documentUrl(projectId: string, path: string): string {
  return `${FIRESTORE_BASE}/projects/${projectId}/databases/(default)/documents/${path}`;
}

function decodeFirestoreValue(value: FirestoreValue | undefined): unknown {
  if (!value) return undefined;
  if ("stringValue" in value) return value.stringValue;
  if ("booleanValue" in value) return value.booleanValue;
  if ("integerValue" in value) return Number(value.integerValue);
  if ("doubleValue" in value) return value.doubleValue;
  if ("timestampValue" in value) return value.timestampValue;
  if ("nullValue" in value) return null;
  if ("arrayValue" in value) {
    const arr = value.arrayValue as { values?: FirestoreValue[] };
    return (arr.values ?? []).map((entry) => decodeFirestoreValue(entry));
  }
  if ("mapValue" in value) {
    const map = value.mapValue as { fields?: Record<string, FirestoreValue> };
    return decodeFirestoreFields(map.fields ?? {});
  }
  return undefined;
}

function decodeFirestoreFields(
  fields: Record<string, FirestoreValue>,
): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(fields)) {
    out[key] = decodeFirestoreValue(value);
  }
  return out;
}

/** Read a single document; returns null when it does not exist (404). */
async function fetchDocument(
  projectId: string,
  path: string,
  accessToken: string,
): Promise<FirestoreDocument | null> {
  const res = await fetch(documentUrl(projectId, path), {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error("firestore_request_failed");
  return (await res.json()) as FirestoreDocument;
}

/** Create/overwrite a document via REST PATCH. */
async function createDocument(
  projectId: string,
  path: string,
  fields: Record<string, FirestoreValue>,
  accessToken: string,
): Promise<void> {
  const res = await fetch(documentUrl(projectId, path), {
    method: "PATCH",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ fields }),
  });
  if (!res.ok) throw new Error("firestore_write_failed");
}

/** Best-effort delete using a fully-qualified document name. */
async function deleteDocumentByName(name: string, accessToken: string): Promise<void> {
  await fetch(`${FIRESTORE_BASE}/${name}`, {
    method: "DELETE",
    headers: { Authorization: `Bearer ${accessToken}` },
  });
}

// ---------------------------------------------------------------------------
// Step 8 - collect device tokens via a `fcmTokens` collection-group query
// ---------------------------------------------------------------------------

async function collectFcmTokens(
  projectId: string,
  accessToken: string,
): Promise<TokenEntry[]> {
  const url = `${FIRESTORE_BASE}/projects/${projectId}/databases/(default)/documents:runQuery`;
  const res = await fetch(url, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      structuredQuery: {
        from: [{ collectionId: "fcmTokens", allDescendants: true }],
      },
    }),
  });
  if (!res.ok) return [];

  const results = (await res.json()) as { document?: FirestoreDocument }[];
  const seen = new Set<string>();
  const tokens: TokenEntry[] = [];
  for (const entry of results) {
    const doc = entry.document;
    if (!doc) continue;

    const fields = decodeFirestoreFields(doc.fields ?? {});
    let token = typeof fields.token === "string" ? fields.token.trim() : "";
    if (!token) {
      // Fall back to the document id when it looks like a token.
      const segments = doc.name.split("/");
      token = segments[segments.length - 1] ?? "";
    }
    if (!token || seen.has(token)) continue;

    seen.add(token);
    tokens.push({ token, name: doc.name });
  }
  return tokens;
}

// ---------------------------------------------------------------------------
// Step 9 - FCM HTTP v1 send
// ---------------------------------------------------------------------------

interface SendResult {
  ok: boolean;
  /** True when the token itself is dead and should be removed. */
  permanent: boolean;
}

async function sendFcmMessage(
  projectId: string,
  accessToken: string,
  token: string,
  notification: { title: string; body: string },
  data: Record<string, string>,
): Promise<SendResult> {
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      message: {
        token,
        notification,
        data,
        android: {
          priority: "high",
          notification: { channel_id: FCM_CHANNEL_ID },
        },
      },
    }),
  });
  if (res.ok) return { ok: true, permanent: false };

  let permanent = false;
  try {
    const err = (await res.json()) as {
      error?: { status?: string; details?: { errorCode?: string }[] };
    };
    const status = err.error?.status ?? "";
    const codes = (err.error?.details ?? []).map((d) => d.errorCode ?? "");
    if (PERMANENT_FCM_ERRORS.has(status) || codes.some((c) => PERMANENT_FCM_ERRORS.has(c))) {
      permanent = true;
    }
  } catch {
    // Non-JSON error body - treat as a transient failure.
  }
  return { ok: false, permanent };
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      if (request.method !== "POST") {
        return json({ ok: false, error: "method_not_allowed" }, 405);
      }

      const projectId = env.FIREBASE_PROJECT_ID;

      // ---- Step 1: read the Firebase ID token from the Authorization header.
      const authz = request.headers.get("Authorization") ?? "";
      const bearer = /^Bearer\s+(.+)$/i.exec(authz);
      if (!bearer) return json({ ok: false, error: "unauthorized" }, 401);
      const idToken = bearer[1].trim();

      // ---- Step 2: verify the ID token (signature + claims). Throws 401.
      const claims = await verifyFirebaseIdToken(idToken, projectId);

      // ---- Validate the request payload.
      const body = (await request.json().catch(() => null)) as { postId?: unknown } | null;
      const postId = typeof body?.postId === "string" ? body.postId.trim() : "";
      if (!postId) return json({ ok: false, error: "bad_request" }, 400);

      // ---- Step 4: service-account access token (needed by auth + REST + FCM).
      const accessToken = await getAccessToken(env);

      // ---- Step 3: authorize the caller as an administrator.
      const authorized = await isAuthorizedAdmin(
        claims,
        accessToken,
        projectId,
        env.SUPER_ADMIN_EMAIL,
      );
      if (!authorized) return json({ ok: false, error: "forbidden" }, 403);

      // ---- Step 5: verify the post independently. Never trust the client.
      const postPath = `posts/${encodeURIComponent(postId)}`;
      const postDoc = await fetchDocument(projectId, postPath, accessToken);
      if (!postDoc) return json({ ok: false, error: "not_found" }, 404);

      const postFields = decodeFirestoreFields(postDoc.fields ?? {});
      if (postFields.isPublished !== true) {
        return json({ ok: false, error: "not_published" }, 409);
      }

      // ---- Step 6: idempotency. The record id IS the post id, so an existing
      // record proves this publication was already announced.
      const notificationPath = `notifications/${encodeURIComponent(postId)}`;
      const existing = await fetchDocument(projectId, notificationPath, accessToken);
      if (existing) return json({ ok: true, duplicate: true });

      // ---- Derive the announcement from the trusted post document, with safe
      // fallbacks so neither the record nor the push can ever be empty.
      const rawTitle = typeof postFields.title === "string" ? postFields.title : "";
      const rawShort =
        typeof postFields.shortDescription === "string" ? postFields.shortDescription : "";
      const title = rawTitle.trim() || "New post published";
      const shortDescription =
        rawShort.trim() || "Open Boriif Tech to read the full publication.";

      const imageUrl = typeof postFields.imageUrl === "string" ? postFields.imageUrl.trim() : "";
      const postTypeRaw = postFields.postType;
      const postType =
        typeof postTypeRaw === "string" && postTypeRaw.length > 0 ? postTypeRaw : "article";
      const categoryId = typeof postFields.categoryId === "string" ? postFields.categoryId : "";

      const publishedAtRaw = postFields.publishedAt;
      const publishedAt =
        typeof publishedAtRaw === "string" && publishedAtRaw.length > 0
          ? publishedAtRaw
          : new Date().toISOString();

      // ---- Step 7: persist the notification record (server-side only per rules).
      const recordFields: Record<string, FirestoreValue> = {
        postId: { stringValue: postId },
        title: { stringValue: title },
        shortDescription: { stringValue: shortDescription },
        postType: { stringValue: postType },
        categoryId: { stringValue: categoryId },
        publishedAt: { timestampValue: publishedAt },
      };
      if (imageUrl) recordFields.imageUrl = { stringValue: imageUrl };
      await createDocument(projectId, notificationPath, recordFields, accessToken);

      // ---- Step 8: collect every registered device token.
      const tokens = await collectFcmTokens(projectId, accessToken);

      // ---- Step 9: fan out via FCM HTTP v1.
      let sent = 0;
      let failed = 0;
      for (const entry of tokens) {
        const result = await sendFcmMessage(
          projectId,
          accessToken,
          entry.token,
          { title, body: shortDescription },
          { postId, type: "new_post" },
        );
        if (result.ok) {
          sent += 1;
        } else {
          failed += 1;
          if (result.permanent) {
            try {
              await deleteDocumentByName(entry.name, accessToken);
            } catch {
              // Cleanup is best-effort; never fail the request over it.
            }
          }
        }
      }

      // ---- Step 10: report the outcome.
      return json({ ok: true, sent, failed, duplicate: false });
    } catch (err) {
      if (err instanceof HttpError) {
        return json({ ok: false, error: err.code }, err.status);
      }
      // Never leak secrets or stack traces.
      return json({ ok: false, error: "internal" }, 500);
    }
  },
};
