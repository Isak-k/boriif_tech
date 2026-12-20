/**
 * Boriif Tech - trusted backend (Cloudflare Worker).
 *
 * Two actions, selected by the `action` field of the JSON body (default
 * `"publish"` so existing callers are unaffected):
 *
 * `publish` (default) - called by Flutter `AdminService.publishPost()` after a
 * post is published. The Worker:
 *   1. verifies the caller's Firebase ID token,
 *   2. authorizes them as an administrator (mirrors Firestore's `isAdmin()`),
 *   3. independently re-reads the post to confirm it is really published,
 *   4. writes the idempotent `notifications/{postId}` record, and
 *   5. fans out an FCM HTTP v1 push to every registered device token.
 *
 * `deleteImage` - called by Flutter `AdminService.deletePostImage()`. After the
 * same token + admin checks, the Worker destroys the post's Cloudinary asset
 * through the SIGNED Admin API (using secrets held only here) and clears the
 * post's `imageUrl`/`imagePath` fields ONLY once that succeeds. The post and all
 * of its other content are preserved.
 *
 * Only Web platform APIs are used (fetch / crypto.subtle / TextEncoder).
 * Service-account and Cloudinary credentials live ONLY in Worker secrets.
 */

interface Env {
  FIREBASE_PROJECT_ID: string;
  SUPER_ADMIN_EMAIL: string;
  FIREBASE_CLIENT_EMAIL: string;
  FIREBASE_PRIVATE_KEY: string;
  /**
   * Cloudinary credentials, read ONLY from Worker secrets. They are used for the
   * signed Admin API `destroy` call and must never be shipped to the app.
   * Optional so a Worker that only sends notifications still boots.
   */
  CLOUDINARY_API_KEY?: string;
  CLOUDINARY_API_SECRET?: string;
  /**
   * Optional comma-separated list of additional allowed browser origins for
   * Boriif Web Admin (e.g. `"https://admin.example.com,http://localhost:8080"`).
   */
  ALLOWED_ORIGINS?: string;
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
// Firebase's JWKS endpoint returns keys in JWK format, which Cloudflare
// Workers' crypto.subtle.importKey("jwk", ...) handles correctly.
// The old x509 endpoint returns full certificates whose DER encoding is NOT
// accepted by importKey("spki") on the Workers runtime, causing DataError.
const GOOGLE_JWKS_URL =
  "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
const OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token";
// Scopes minted into the service-account access token:
//  - `datastore`       → Firestore REST reads/writes (auth checks, records).
//  - `firebase.messaging` → FCM HTTP v1 sends.
//  - `identitytoolkit` → Identity Toolkit admin REST, used ONLY by the
//    `deleteAccount` action to delete the caller's own Firebase Auth user
//    (POST /v1/projects/{id}/accounts:delete). The Identity Toolkit
//    reference requires either `identitytoolkit` or `cloud-platform`;
//    the narrower `identitytoolkit` scope is used deliberately.
const OAUTH_SCOPE =
  "https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging https://www.googleapis.com/auth/identitytoolkit";
const FCM_CHANNEL_ID = "boriif_announcements";
const CORS_MAX_AGE_SECONDS = "86400";
const DEFAULT_ALLOWED_ORIGINS = new Set([
  "https://borif-tech.web.app",
  "https://borif-tech.firebaseapp.com",
]);
const LOCAL_DEV_ORIGIN_RE = /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/;

/** FCM error codes that mean the token is permanently unusable. */
const PERMANENT_FCM_ERRORS = new Set(["UNREGISTERED", "NOT_FOUND", "INVALID_ARGUMENT"]);

// ---------------------------------------------------------------------------
// In-memory caches (per Worker isolate). Safe: values are only ever public
// keys / short-lived tokens, never the service-account private key.
// ---------------------------------------------------------------------------
interface JwksCache {
  keys: Map<string, JsonWebKey>;
  expiresAt: number;
}
let jwksCache: JwksCache | null = null;

interface AccessTokenCache {
  token: string;
  expiresAt: number;
}
let accessTokenCache: AccessTokenCache | null = null;

// ---------------------------------------------------------------------------
// Small encoding helpers
// ---------------------------------------------------------------------------

function json(
  body: unknown,
  status = 200,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...extraHeaders },
  });
}

function isAllowedOrigin(origin: string, env: Env): boolean {
  if (DEFAULT_ALLOWED_ORIGINS.has(origin) || LOCAL_DEV_ORIGIN_RE.test(origin)) {
    return true;
  }
  const configured = (env.ALLOWED_ORIGINS ?? "")
    .split(",")
    .map((entry) => entry.trim())
    .filter((entry) => entry.length > 0 && entry !== "*");
  return configured.includes(origin);
}

function buildCorsHeaders(origin: string | null, env: Env): Record<string, string> {
  if (!origin || !isAllowedOrigin(origin, env)) {
    return { Vary: "Origin" };
  }
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type",
    "Access-Control-Max-Age": CORS_MAX_AGE_SECONDS,
    Vary: "Origin",
  };
}

function withCors(response: Response, corsHeaders: Record<string, string>): Response {
  const headers = new Headers(response.headers);
  for (const [key, value] of Object.entries(corsHeaders)) {
    headers.set(key, value);
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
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

function classifyInvalidBase64Chars(value: string): Record<string, number> {
  let backslashCount = 0;
  let quoteCount = 0;
  let commaCount = 0;
  let colonCount = 0;
  let hyphenOrUnderscoreCount = 0;
  let otherInvalidCharCount = 0;

  for (const ch of value) {
    if (/[A-Za-z0-9+/=]/.test(ch)) continue;
    if (ch === "\\") backslashCount += 1;
    else if (ch === '"' || ch === "'") quoteCount += 1;
    else if (ch === ",") commaCount += 1;
    else if (ch === ":") colonCount += 1;
    else if (ch === "-" || ch === "_") hyphenOrUnderscoreCount += 1;
    else otherInvalidCharCount += 1;
  }

  return {
    backslashCount,
    quoteCount,
    commaCount,
    colonCount,
    hyphenOrUnderscoreCount,
    otherInvalidCharCount,
    totalInvalidCharCount:
      backslashCount +
      quoteCount +
      commaCount +
      colonCount +
      hyphenOrUnderscoreCount +
      otherInvalidCharCount,
  };
}

function failPrivateKey(
  reason:
    | "empty_input"
    | "missing_pem_content"
    | "invalid_base64_chars"
    | "invalid_base64_length_or_padding"
    | "invalid_pkcs8_der",
  meta: Record<string, number | boolean> = {},
): never {
  const code = `invalid_private_key:${reason}`;
  console.error("private_key_parse_failed", { reason: code, ...meta });
  throw new Error(code);
}

/** Convert a PEM block (SPKI/PKCS#8) to the raw DER bytes WebCrypto expects. */
export function pemToArrayBuffer(pem: string): ArrayBuffer {
  if (typeof pem !== "string" || pem.trim().length === 0) {
    failPrivateKey("empty_input", { inputLength: typeof pem === "string" ? pem.length : 0 });
  }

  let normalized = pem.trim();
  // Strip optional surrounding quotes if pasted as a JSON string literal.
  if (
    (normalized.startsWith('"') && normalized.endsWith('"')) ||
    (normalized.startsWith("'") && normalized.endsWith("'"))
  ) {
    normalized = normalized.slice(1, -1).trim();
  }
  if (!normalized) {
    failPrivateKey("empty_input", { inputLength: pem.length });
  }

  // Normalize single or repeated literal escaped newlines/CRs and real line endings.
  normalized = normalized
    .replace(/\\+r\\+n/g, "\n")
    .replace(/\\+n/g, "\n")
    .replace(/\\+r/g, "\n")
    .replace(/\r\n?/g, "\n");

  const hasBeginHeader = /-----BEGIN [^-]+-----/.test(normalized);
  const hasEndHeader = /-----END [^-]+-----/.test(normalized);

  let base64 = normalized
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s+/g, "");

  if (!base64) {
    failPrivateKey("missing_pem_content", { hasBeginHeader, hasEndHeader });
  }

  if (!/^[A-Za-z0-9+/=]+$/.test(base64)) {
    failPrivateKey("invalid_base64_chars", {
      hasBeginHeader,
      hasEndHeader,
      base64Length: base64.length,
      ...classifyInvalidBase64Chars(base64),
    });
  }

  const mod4 = base64.length % 4;
  if (mod4 === 1 || !/^[A-Za-z0-9+/]+={0,2}$/.test(base64) || (mod4 !== 0 && base64.includes("="))) {
    failPrivateKey("invalid_base64_length_or_padding", {
      hasBeginHeader,
      hasEndHeader,
      base64Length: base64.length,
      mod4,
    });
  }

  if (mod4 === 2 || mod4 === 3) {
    base64 = base64.padEnd(base64.length + (4 - mod4), "=");
  }

  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

/** Import a normalized PEM string as a PKCS#8 RSA-SHA256 signing key. */
export async function importPkcs8PrivateKey(pem: string): Promise<CryptoKey> {
  const keyBuffer = pemToArrayBuffer(pem);
  try {
    return await crypto.subtle.importKey(
      "pkcs8",
      keyBuffer,
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["sign"],
    );
  } catch {
    failPrivateKey("invalid_pkcs8_der", { derByteLength: keyBuffer.byteLength });
  }
}

// ---------------------------------------------------------------------------
// Step 2 - Firebase ID token verification
// ---------------------------------------------------------------------------

/** Fetch (and cache) Google's Firebase Auth JWKS (JWK-format public keys). */
async function getFirebaseJwks(forceRefresh = false): Promise<Map<string, JsonWebKey>> {
  const now = Date.now();
  if (!forceRefresh && jwksCache && jwksCache.expiresAt > now + 30_000) {
    return jwksCache.keys;
  }
  const res = await fetch(GOOGLE_JWKS_URL);
  if (!res.ok) throw new Error("failed_to_fetch_jwks");
  const body = (await res.json()) as { keys?: (JsonWebKey & { kid?: string })[] };
  const keyList = Array.isArray(body.keys) ? body.keys : [];

  let maxAgeSeconds = 300;
  const cacheControl = res.headers.get("Cache-Control");
  if (cacheControl) {
    const match = /max-age=(\d+)/.exec(cacheControl);
    if (match) maxAgeSeconds = parseInt(match[1], 10);
  }

  const keyMap = new Map<string, JsonWebKey>();
  for (const jwk of keyList) {
    if (typeof jwk.kid === "string") keyMap.set(jwk.kid, jwk);
  }

  jwksCache = { keys: keyMap, expiresAt: now + maxAgeSeconds * 1000 };
  return keyMap;
}

/**
 * Verify a Firebase ID token: RS256 signature against Google's rotating JWKs,
 * then the standard claim checks. Throws `HttpError(401)` on any failure so
 * the caller never has to distinguish error kinds.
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

  let jwks = await getFirebaseJwks();
  let jwk = jwks.get(header.kid);
  if (!jwk) {
    // The signing key may have rotated since we cached — refresh once.
    jwks = await getFirebaseJwks(true);
    jwk = jwks.get(header.kid);
  }
  if (!jwk) throw new HttpError(401, "unauthorized");

  // importKey("jwk") works on Cloudflare Workers; importKey("spki") with the
  // x509 cert endpoint's PEM does NOT (the Worker runtime rejects the full
  // certificate DER as an invalid SPKI buffer).
  const key = await crypto.subtle.importKey(
    "jwk",
    jwk,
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

  const key = await importPkcs8PrivateKey(env.FIREBASE_PRIVATE_KEY);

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

/**
 * Atomically create a document only if it does not already exist.
 * Returns `true` when created, `false` when it already exists (409 Conflict).
 */
async function createDocumentIfAbsent(
  projectId: string,
  path: string,
  fields: Record<string, FirestoreValue>,
  accessToken: string,
): Promise<boolean> {
  const res = await fetch(
    `${documentUrl(projectId, path)}?currentDocument.exists=false`,
    {
      method: "PATCH",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ fields }),
    },
  );
  if (res.status === 409) return false;
  if (!res.ok) throw new Error("firestore_write_failed");
  return true;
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
  if (!res.ok) {
    console.error("fcm_tokens_query_failed", { status: res.status });
    return [];
  }

  const results = (await res.json()) as { document?: FirestoreDocument }[];
  const seen = new Set<string>();
  const tokens: TokenEntry[] = [];
  for (const entry of results) {
    const doc = entry.document;
    if (!doc) continue;

    const fields = decodeFirestoreFields(doc.fields ?? {});
    // Strict opt-in: only tokens explicitly marked `enabled: true` receive pushes.
    if (fields.enabled !== true) continue;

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
  postId: string,
  imageUrl: string,
): Promise<SendResult> {
  // Only Web-safe Android notification fields. `tag` guarantees one card per
  // post (a repeat delivery replaces the previous one rather than stacking),
  // and `image` enables the expanded picture layout on supporting devices.
  const androidNotification: Record<string, string> = {
    channel_id: FCM_CHANNEL_ID,
    tag: postId,
  };
  if (imageUrl) androidNotification.image = imageUrl;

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
          collapse_key: postId,
          notification: androidNotification,
        },
      },
    }),
  });
  if (res.ok) return { ok: true, permanent: false };

  let permanent = false;
  let fcmStatus = "";
  try {
    const err = (await res.json()) as {
      error?: { status?: string; details?: { errorCode?: string }[] };
    };
    fcmStatus = err.error?.status ?? "";
    const codes = (err.error?.details ?? []).map((d) => d.errorCode ?? "");
    if (PERMANENT_FCM_ERRORS.has(fcmStatus) || codes.some((c) => PERMANENT_FCM_ERRORS.has(c))) {
      permanent = true;
    }
  } catch {
    // Non-JSON error body - treat as a transient failure.
  }
  console.error("fcm_send_failed", { status: res.status, fcmStatus, permanent });
  return { ok: false, permanent };
}

// ---------------------------------------------------------------------------
// Image deletion - signed Cloudinary Admin API `destroy`
// ---------------------------------------------------------------------------

/** Hex-encoded SHA-1 digest, the signature format Cloudinary expects. */
async function sha1Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-1", new TextEncoder().encode(value));
  const bytes = new Uint8Array(digest);
  let hex = "";
  for (let i = 0; i < bytes.length; i++) hex += bytes[i].toString(16).padStart(2, "0");
  return hex;
}

/** True for a Cloudinary delivery transformation segment (e.g. `w_300`, `c_fill`). */
function isTransformationSegment(segment: string): boolean {
  return /^[a-z]{1,3}_[^/]+$/i.test(segment);
}

/**
 * Extract `{ cloudName, publicId }` from a Cloudinary delivery URL.
 *
 * Handles the optional transformation + `/v<version>/` segments Cloudinary
 * inserts, and strips the file extension. Returns null for anything that is not
 * a recognizable Cloudinary image URL (for example a Base64 data URI fallback),
 * so the caller can refuse rather than guess.
 */
function parseCloudinaryUrl(url: string): { cloudName: string; publicId: string } | null {
  const match = /^https?:\/\/res\.cloudinary\.com\/([^/]+)\/(?:image|video)\/upload\/(.+)$/.exec(url);
  if (!match) return null;

  const cloudName = match[1];
  const rest = match[2].split("?")[0].split("#")[0];
  const parts = rest.split("/").filter((segment) => segment.length > 0);

  // Drop leading transformation and version segments.
  while (
    parts.length > 1 &&
    (isTransformationSegment(parts[0]) || /^v\d+$/.test(parts[0]))
  ) {
    parts.shift();
  }

  // Strip the trailing file extension from the public id.
  const last = parts[parts.length - 1] ?? "";
  parts[parts.length - 1] = last.replace(/\.[A-Za-z0-9]+$/, "");
  const publicId = parts.join("/");

  if (!publicId) return null;
  return { cloudName, publicId };
}

/**
 * Delete a Cloudinary asset through the signed Admin API.
 *
 * A "not found" result is treated as success: the desired end state (no asset)
 * already holds. Any other non-OK response throws so the caller never clears the
 * Firestore reference for an asset that may still exist.
 */
async function cloudinaryDestroy(
  cloudName: string,
  publicId: string,
  apiKey: string,
  apiSecret: string,
): Promise<void> {
  const timestamp = Math.floor(Date.now() / 1000).toString();
  // Cloudinary signs the parameters sorted alphabetically, excluding api_key.
  const toSign = `public_id=${publicId}&timestamp=${timestamp}`;
  const signature = await sha1Hex(toSign + apiSecret);

  const res = await fetch(
    `https://api.cloudinary.com/v1_1/${encodeURIComponent(cloudName)}/image/destroy`,
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ public_id: publicId, timestamp, api_key: apiKey, signature }).toString(),
    },
  );

  const data = (await res.json().catch(() => null)) as { result?: string } | null;
  if (!res.ok) throw new HttpError(502, "cloudinary_delete_failed");
  const result = data?.result;
  if (result === "ok" || result === "not found") return;
  throw new HttpError(502, "cloudinary_delete_failed");
}

/**
 * Clear a post's image fields via REST PATCH with an explicit update mask, so
 * every other field of the document is preserved.
 */
async function clearPostImageFields(
  projectId: string,
  postId: string,
  accessToken: string,
): Promise<void> {
  const base = documentUrl(projectId, `posts/${encodeURIComponent(postId)}`);
  const url = `${base}?updateMask.fieldPaths=imageUrl&updateMask.fieldPaths=imagePath`;
  const res = await fetch(url, {
    method: "PATCH",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      fields: { imageUrl: { nullValue: null }, imagePath: { nullValue: null } },
    }),
  });
  if (!res.ok) throw new Error("firestore_write_failed");
}

/**
 * Handle an `action: "deleteImage"` request.
 *
 * Ordering is deliberate: the Cloudinary asset is destroyed first and the
 * Firestore image fields are cleared ONLY after that succeeds, so a failure
 * can never leave the post pointing at an asset that has been removed. The
 * post document and all of its other content are left untouched.
 */
async function handleDeleteImage(
  env: Env,
  projectId: string,
  accessToken: string,
  postId: string,
): Promise<Response> {
  const postDoc = await fetchDocument(projectId, `posts/${encodeURIComponent(postId)}`, accessToken);
  if (!postDoc) return json({ ok: false, error: "not_found" }, 404);

  const fields = decodeFirestoreFields(postDoc.fields ?? {});
  const imageUrl = typeof fields.imageUrl === "string" ? fields.imageUrl.trim() : "";
  if (!imageUrl) return json({ ok: false, error: "no_image" }, 409);

  const parsed = parseCloudinaryUrl(imageUrl);
  if (!parsed) return json({ ok: false, error: "unsupported_image" }, 409);

  const apiKey = env.CLOUDINARY_API_KEY;
  const apiSecret = env.CLOUDINARY_API_SECRET;
  if (!apiKey || !apiSecret) {
    return json({ ok: false, error: "not_configured" }, 500);
  }

  await cloudinaryDestroy(parsed.cloudName, parsed.publicId, apiKey, apiSecret);
  await clearPostImageFields(projectId, postId, accessToken);

  return json({ ok: true, deleted: true });
}

// ---------------------------------------------------------------------------
// Account deletion — called by Flutter AccountDeletionService.deleteOwnAccount()
// ---------------------------------------------------------------------------

/**
 * Delete an administrator's account and all associated personal data.
 *
 * Security model:
 *   - The caller's Firebase ID token is already verified and their `claims.sub`
 *     (uid) is used as the account to delete — the client CANNOT specify a
 *     different uid, preventing privilege-escalation or cross-account deletion.
 *   - The super-admin account is explicitly protected: it cannot be deleted via
 *     this endpoint, even by itself. The comparison is case-insensitive to
 *     match the client's normalization and to survive case differences between
 *     the Auth record and the Worker secret.
 *   - The caller must be an authorized administrator (checked before this
 *     function is called in the fetch handler).
 *
 * Consistency contract (Google Play deletion completeness):
 *   Phase 1 — Firestore cleanup of every account-scoped record:
 *     - users/{uid}/fcmTokens/*          (all FCM registration tokens)
 *     - users/{uid}/notificationReads/*   (all notification read markers)
 *     - users/{uid}                       (profile document)
 *     - admins/{uid}                      (privilege record)
 *   Phase 2 — Firebase Authentication user deletion via Identity Toolkit REST
 *     (POST /v1/projects/{id}/accounts:delete with localId; requires the
 *     `identitytoolkit` OAuth scope present on the service-account token and
 *     the `firebaseauth.users.delete` IAM permission on the project).
 *
 *   Ordering is deliberate: the Auth record is deleted ONLY after every
 *   Firestore step has succeeded. If any Firestore step fails, this function
 *   returns `firestore_cleanup_failed` and leaves the Auth user untouched, so
 *   the still-signed-in administrator can retry. Deleting the Auth user first
 *   would strand unreachable Firestore data behind an account that can no
 *   longer authenticate to retry.
 *
 *   The function never reports success when any step failed. Every step is
 *   individually idempotent (404 = already gone, USER_NOT_FOUND = already
 *   deleted), so retries safely finish partially completed deletions.
 *
 * NOT deleted (shared app data — never touched by this path):
 *   - posts/*          (published posts remain available to readers)
 *   - notifications/*  (post notification records)
 *   - categories/*     (shared application data)
 *   - Any other administrator's records.
 */
async function handleDeleteAccount(
  projectId: string,
  accessToken: string,
  uid: string,
  superAdminEmail: string,
  callerEmail?: string,
): Promise<Response> {
  // Super-admin account must never be deleted through this path. Normalize to
  // lowercase so a case difference between the Auth email claim and the Worker
  // secret cannot bypass the guard.
  const normalizedCallerEmail = (callerEmail ?? "").trim().toLowerCase();
  const normalizedSuperAdmin = superAdminEmail.trim().toLowerCase();
  if (normalizedCallerEmail !== "" && normalizedCallerEmail === normalizedSuperAdmin) {
    return json({ ok: false, error: "super_admin_protected" }, 403);
  }

  // ---- Phase 1: Firestore cleanup. Any failure is fatal for the request.
  const firestoreSteps: Array<{ label: string; run: () => Promise<void> }> = [
    {
      label: "fcmTokens",
      run: () => deleteSubcollection(projectId, `users/${uid}/fcmTokens`, accessToken),
    },
    {
      label: "notificationReads",
      run: () => deleteSubcollection(projectId, `users/${uid}/notificationReads`, accessToken),
    },
    {
      label: "users_doc",
      run: () => deleteFirestoreDocument(projectId, `users/${uid}`, accessToken),
    },
    {
      label: "admins_doc",
      run: () => deleteFirestoreDocument(projectId, `admins/${uid}`, accessToken),
    },
  ];

  const failedSteps: string[] = [];
  for (const step of firestoreSteps) {
    try {
      await step.run();
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      // Full detail goes to server-side logs only; never to the client body.
      console.error("account_deletion_step_failed", {
        uid,
        step: step.label,
        message,
      });
      failedSteps.push(step.label);
    }
  }

  if (failedSteps.length > 0) {
    // Auth user deliberately NOT deleted: the administrator keeps the ability
    // to sign in and retry. Every step above is idempotent, so a retry resumes
    // cleanly from whatever partial state remains.
    console.error("account_deletion_aborted_after_firestore_failures", {
      uid,
      failedSteps,
    });
    return json(
      { ok: false, error: "firestore_cleanup_failed", failedSteps: failedSteps.length },
      500,
    );
  }

  // ---- Phase 2: delete the Firebase Authentication user record.
  try {
    await deleteFirebaseAuthUser(projectId, uid, accessToken);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.error("account_deletion_auth_user_failed", { uid, message });
    return json({ ok: false, error: "auth_delete_failed" }, 500);
  }

  console.log("account_deleted", { uid });
  return json({ ok: true, deletedUid: uid });
}

/**
 * Delete all documents in a Firestore sub-collection by enumerating them
 * through the REST API and issuing one DELETE per document.
 *
 * Firestore REST does not expose a batch sub-collection delete, so this is
 * inherently O(n). Administrator token and notification-read sub-collections
 * are small (< 50 documents each in practice) so this is acceptable.
 *
 * Consistency contract: a 404 on the list call means the sub-collection does
 * not exist — already deleted, treated as success. Any non-ok list response,
 * and any individual document DELETE that does not return 2xx/404, throws so
 * the caller can record a hard failure. Silently skipping failed documents
 * would let the Worker report a successful deletion while account data
 * survived, which violates Google Play's deletion completeness requirement.
 */
async function deleteSubcollection(
  projectId: string,
  collectionPath: string,
  accessToken: string,
): Promise<void> {
  const listUrl =
    `${FIRESTORE_BASE}/projects/${projectId}/databases/(default)/documents/${collectionPath}?pageSize=300`;

  const res = await fetch(listUrl, {
    headers: { Authorization: `Bearer ${accessToken}` },
  });

  // 404 means the sub-collection does not exist — treat as already deleted.
  if (res.status === 404) return;
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    throw new Error(`list_subcollection_failed(${res.status}): ${text}`);
  }

  const data = (await res.json()) as { documents?: FirestoreDocument[] };
  const docs = data.documents ?? [];
  const failedDocNames: string[] = [];
  for (const doc of docs) {
    try {
      const del = await fetch(`${FIRESTORE_BASE}/${doc.name}`, {
        method: "DELETE",
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      // 2xx = deleted now; 404 = already gone. Both are acceptable end states.
      if (!del.ok && del.status !== 404) {
        failedDocNames.push(doc.name);
      }
    } catch {
      failedDocNames.push(doc.name);
    }
  }
  if (failedDocNames.length > 0) {
    // Names are logged server-side only; the client receives just the count.
    console.error("subcollection_delete_partial_failure", {
      collectionPath,
      failedCount: failedDocNames.length,
      failedDocNames,
    });
    throw new Error(
      `subcollection_docs_failed(${failedDocNames.length}/${docs.length}) ${collectionPath}`,
    );
  }
}

/**
 * Delete a single Firestore document by its project-relative path.
 * Treats 404 as already deleted (idempotent).
 */
async function deleteFirestoreDocument(
  projectId: string,
  path: string,
  accessToken: string,
): Promise<void> {
  const url = documentUrl(projectId, path);
  const res = await fetch(url, {
    method: "DELETE",
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (res.status === 404) return; // Already gone — idempotent.
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    throw new Error(`delete_doc_failed(${res.status}) ${path}: ${text}`);
  }
}

/**
 * Delete a Firebase Authentication user via the Identity Toolkit REST API.
 *
 * Endpoint (verified against the official reference):
 *   POST https://identitytoolkit.googleapis.com/v1/projects/{projectId}/accounts:delete
 *   Body: { "localId": uid }
 *
 * Authorization requirements (both are mandatory — neither is assumed):
 *   1. The service-account OAuth2 access token must carry the
 *      `https://www.googleapis.com/auth/identitytoolkit` scope (or
 *      `cloud-platform`). See OAUTH_SCOPE — the Worker's token now includes
 *      `identitytoolkit` for exactly this call.
 *   2. The service account must hold the `firebaseauth.users.delete` IAM
 *      permission on the target project (granted by a role such as
 *      "Firebase Authentication Admin"). This is a console-side grant that
 *      MUST be verified/applied manually before relying on this action.
 *
 * Treats USER_NOT_FOUND as already deleted (idempotent), which keeps retries
 * safe when a previous attempt deleted the Auth user but the response was
 * lost before reaching the client.
 */
async function deleteFirebaseAuthUser(
  projectId: string,
  uid: string,
  accessToken: string,
): Promise<void> {
  const url = `https://identitytoolkit.googleapis.com/v1/projects/${projectId}/accounts:delete`;
  const res = await fetch(url, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ localId: uid }),
  });
  if (res.ok) return;
  const data = (await res.json().catch(() => null)) as { error?: { message?: string } } | null;
  const message = data?.error?.message ?? "";
  if (message.includes("USER_NOT_FOUND")) return; // Already deleted — idempotent.
  // 403 here most commonly means the token lacks the identitytoolkit scope or
  // the service account lacks firebaseauth.users.delete; both are surfaced to
  // the logs with the API's own message for diagnosis.
  throw new Error(`identity_toolkit_delete_failed(${res.status}): ${message}`);
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const origin = request.headers.get("Origin")?.trim() ?? null;
    const corsHeaders = buildCorsHeaders(origin, env);

    // Handle CORS preflight before authentication and request-body parsing.
    if (request.method === "OPTIONS") {
      if (origin && isAllowedOrigin(origin, env)) {
        return new Response(null, { status: 204, headers: corsHeaders });
      }
      return json({ ok: false, error: "origin_not_allowed" }, 403, corsHeaders);
    }

    const respond = (response: Response) => withCors(response, corsHeaders);

    try {
      if (request.method !== "POST") {
        return respond(json({ ok: false, error: "method_not_allowed" }, 405));
      }

      const projectId = env.FIREBASE_PROJECT_ID;

      // ---- Step 1: read the Firebase ID token from the Authorization header.
      const authz = request.headers.get("Authorization") ?? "";
      const bearer = /^Bearer\s+(.+)$/i.exec(authz);
      if (!bearer) return respond(json({ ok: false, error: "unauthorized" }, 401));
      const idToken = bearer[1].trim();

      // ---- Step 2: verify the ID token (signature + claims). Throws 401.
      const claims = await verifyFirebaseIdToken(idToken, projectId);

      // ---- Validate the request payload.
      const body = (await request.json().catch(() => null)) as
        | {
            postId?: unknown;
            action?: unknown;
            notificationTitle?: unknown;
            notificationMessage?: unknown;
          }
        | null;

      // Default to the publish/announce flow so existing callers keep working.
      const action = typeof body?.action === "string" && body.action.trim().length > 0
        ? body.action.trim()
        : "publish";
      if (action !== "publish" && action !== "deleteImage" && action !== "deleteAccount") {
        return respond(json({ ok: false, error: "bad_request" }, 400));
      }

      // deleteAccount does not need a postId — dispatch early so the postId
      // guard below does not reject it.
      if (action === "deleteAccount") {
        const accessTokenForDelete = await getAccessToken(env);
        const authorizedForDelete = await isAuthorizedAdmin(
          claims,
          accessTokenForDelete,
          projectId,
          env.SUPER_ADMIN_EMAIL,
        );
        if (!authorizedForDelete) return respond(json({ ok: false, error: "forbidden" }, 403));
        return respond(await handleDeleteAccount(projectId, accessTokenForDelete, claims.sub, env.SUPER_ADMIN_EMAIL, claims.email));
      }

      const postId = typeof body?.postId === "string" ? body.postId.trim() : "";
      if (!postId) return respond(json({ ok: false, error: "bad_request" }, 400));

      const customTitle =
        typeof body?.notificationTitle === "string" ? body.notificationTitle.trim() : "";
      const customMessage =
        typeof body?.notificationMessage === "string" ? body.notificationMessage.trim() : "";
      if ((customTitle.length > 0) !== (customMessage.length > 0)) {
        return respond(json({ ok: false, error: "bad_request" }, 400));
      }

      // ---- Step 4: service-account access token (needed by auth + REST + FCM).
      const accessToken = await getAccessToken(env);

      // ---- Step 3: authorize the caller as an administrator.
      const authorized = await isAuthorizedAdmin(
        claims,
        accessToken,
        projectId,
        env.SUPER_ADMIN_EMAIL,
      );
      if (!authorized) return respond(json({ ok: false, error: "forbidden" }, 403));

      // ---- Image deletion reuses the same verification, then removes the
      // Cloudinary asset before clearing the post's image reference.
      if (action === "deleteImage") {
        return respond(await handleDeleteImage(env, projectId, accessToken, postId));
      }

      // ---- Step 5: verify the post independently. Never trust the client.
      const postPath = `posts/${encodeURIComponent(postId)}`;
      const postDoc = await fetchDocument(projectId, postPath, accessToken);
      if (!postDoc) return respond(json({ ok: false, error: "not_found" }, 404));

      const postFields = decodeFirestoreFields(postDoc.fields ?? {});
      if (postFields.isPublished !== true) {
        return respond(json({ ok: false, error: "not_published" }, 409));
      }

      // ---- Derive the announcement from the optional admin notification fields
      // when provided, falling back to the trusted post document.
      const rawTitle = typeof postFields.title === "string" ? postFields.title : "";
      const rawShort =
        typeof postFields.shortDescription === "string" ? postFields.shortDescription : "";
      const title = customTitle || rawTitle.trim() || "New post published";
      const shortDescription =
        customMessage || rawShort.trim() || "Open Boriif Tech to read the full publication.";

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

      // ---- Step 6 & 7: atomic idempotency. Create `notifications/{postId}`
      // only if absent so concurrent requests cannot both send FCM.
      const notificationPath = `notifications/${encodeURIComponent(postId)}`;
      const recordFields: Record<string, FirestoreValue> = {
        postId: { stringValue: postId },
        title: { stringValue: title },
        shortDescription: { stringValue: shortDescription },
        postType: { stringValue: postType },
        categoryId: { stringValue: categoryId },
        publishedAt: { timestampValue: publishedAt },
      };
      if (imageUrl) recordFields.imageUrl = { stringValue: imageUrl };
      const created = await createDocumentIfAbsent(
        projectId,
        notificationPath,
        recordFields,
        accessToken,
      );
      if (!created) return respond(json({ ok: true, duplicate: true }));

      // ---- Step 8: collect every registered device token.
      const tokens = await collectFcmTokens(projectId, accessToken);
      if (tokens.length === 0) {
        console.log("no_eligible_fcm_tokens", { postId });
      }

      // ---- Step 9: fan out via FCM HTTP v1.
      // The image URL is carried in both the Android notification (rendered by
      // FCM in the background) and the data map so the app can also show it in
      // a foreground card it renders itself.
      const dataPayload: Record<string, string> = { postId, type: "new_post" };
      if (imageUrl) dataPayload.imageUrl = imageUrl;

      let sent = 0;
      let failed = 0;
      for (const entry of tokens) {
        const result = await sendFcmMessage(
          projectId,
          accessToken,
          entry.token,
          { title, body: shortDescription },
          dataPayload,
          postId,
          imageUrl,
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
      console.log("push_dispatch_complete", {
        postId,
        eligibleTokens: tokens.length,
        sent,
        failed,
      });
      return respond(json({ ok: true, sent, failed, duplicate: false }));
    } catch (err) {
      if (err instanceof HttpError) {
        return respond(json({ ok: false, error: err.code }, err.status));
      }
      // Log the real cause for Cloudflare dashboard inspection.
      // The message is never sent to the client so no secret leaks.
      console.error(
        "worker_internal_error",
        err instanceof Error ? err.message : String(err),
        err instanceof Error ? err.stack : undefined,
      );
      return respond(json({ ok: false, error: "internal" }, 500));
    }
  },
};
