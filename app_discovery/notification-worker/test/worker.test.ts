import assert from "node:assert/strict";
import test from "node:test";
import worker, { importPkcs8PrivateKey, pemToArrayBuffer } from "../src/index.ts";

function b64u(input: Uint8Array | string): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  return Buffer.from(bytes)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

function arrayBufferToPem(buf: ArrayBuffer, label: string): string {
  const b64 = Buffer.from(buf).toString("base64");
  const lines = b64.match(/.{1,64}/g) ?? [];
  return `-----BEGIN ${label}-----\n${lines.join("\n")}\n-----END ${label}-----`;
}

async function createTestKeys(kid = "test-kid") {
  const idKeyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const publicJwk = await crypto.subtle.exportKey("jwk", idKeyPair.publicKey);

  const saKeyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", saKeyPair.privateKey);
  const saPrivatePem = arrayBufferToPem(pkcs8, "PRIVATE KEY");

  const now = Math.floor(Date.now() / 1000);
  const header = b64u(JSON.stringify({ alg: "RS256", kid }));
  const payload = b64u(
    JSON.stringify({
      sub: "admin-uid",
      aud: "borif-tech",
      iss: "https://securetoken.google.com/borif-tech",
      exp: now + 3600,
      iat: now - 10,
      email: "hisakkedi@gmail.com",
      email_verified: true,
    }),
  );
  const sig = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    idKeyPair.privateKey,
    new TextEncoder().encode(`${header}.${payload}`),
  );
  const idToken = `${header}.${payload}.${b64u(new Uint8Array(sig))}`;

  return { publicJwk, saPrivatePem, idToken };
}

test("Worker excludes disabled users, uses custom notification fields, and enforces idempotency", async () => {
  const { publicJwk, saPrivatePem, idToken } = await createTestKeys();
  const fcmSentTokens: string[] = [];
  const fcmPayloads: Array<Record<string, unknown>> = [];
  const writtenNotifications = new Map<string, Record<string, unknown>>();

  const originalFetch = globalThis.fetch;
  globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input.toString();

    if (url.includes("securetoken@system.gserviceaccount.com")) {
      return new Response(
        JSON.stringify({ keys: [{ ...publicJwk, kid: "test-kid" }] }),
        {
          status: 200,
          headers: { "Content-Type": "application/json", "Cache-Control": "max-age=300" },
        },
      );
    }

    if (url === "https://oauth2.googleapis.com/token") {
      return new Response(JSON.stringify({ access_token: "sa-token", expires_in: 3600 }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    if (url.endsWith("/documents/posts/post_123")) {
      return new Response(
        JSON.stringify({
          name: "projects/borif-tech/databases/(default)/documents/posts/post_123",
          fields: {
            isPublished: { booleanValue: true },
            title: { stringValue: "Post Title" },
            shortDescription: { stringValue: "Post Short Description" },
            imageUrl: { stringValue: "https://res.cloudinary.com/demo/image/upload/v1/sample.jpg" },
            postType: { stringValue: "app" },
            categoryId: { stringValue: "cat_1" },
          },
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    if (url.includes("/documents/notifications/post_123")) {
      if (init?.method === "PATCH") {
        const hasExistsFalse = url.includes("currentDocument.exists=false");
        if (hasExistsFalse && writtenNotifications.has("post_123")) {
          return new Response(
            JSON.stringify({ error: { status: "ALREADY_EXISTS" } }),
            { status: 409 },
          );
        }
        const body = JSON.parse(String(init.body)) as { fields: Record<string, unknown> };
        writtenNotifications.set("post_123", body.fields);
        return new Response(JSON.stringify({ name: "notifications/post_123" }), { status: 200 });
      }
      if (writtenNotifications.has("post_123")) {
        return new Response(
          JSON.stringify({ name: "notifications/post_123", fields: writtenNotifications.get("post_123") }),
          { status: 200 },
        );
      }
      return new Response("Not found", { status: 404 });
    }

    if (url.endsWith("/documents:runQuery")) {
      return new Response(
        JSON.stringify([
          {
            document: {
              name: "projects/borif-tech/databases/(default)/documents/users/u1/fcmTokens/tok_enabled",
              fields: { token: { stringValue: "tok_enabled" }, enabled: { booleanValue: true } },
            },
          },
          {
            document: {
              name: "projects/borif-tech/databases/(default)/documents/users/u2/fcmTokens/tok_disabled",
              fields: { token: { stringValue: "tok_disabled" }, enabled: { booleanValue: false } },
            },
          },
          {
            document: {
              name: "projects/borif-tech/databases/(default)/documents/users/u3/fcmTokens/tok_legacy",
              fields: { token: { stringValue: "tok_legacy" } },
            },
          },
        ]),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    if (url.endsWith("/messages:send")) {
      const payload = JSON.parse(String(init?.body)) as { message: { token: string } };
      fcmSentTokens.push(payload.message.token);
      fcmPayloads.push(payload);
      return new Response(JSON.stringify({ name: "msg_1" }), { status: 200 });
    }

    return new Response("Unhandled", { status: 500 });
  }) as typeof fetch;

  try {
    const env = {
      FIREBASE_PROJECT_ID: "borif-tech",
      SUPER_ADMIN_EMAIL: "hisakkedi@gmail.com",
      FIREBASE_CLIENT_EMAIL: "sa@borif-tech.iam.gserviceaccount.com",
      FIREBASE_PRIVATE_KEY: saPrivatePem,
    };

    // 1. Only one custom field -> 400 bad_request
    const badRes = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${idToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          postId: "post_123",
          notificationTitle: "Only Title",
          notificationMessage: "",
        }),
      }),
      env,
    );
    assert.equal(badRes.status, 400);

    // 2. Concurrent requests for the same postId -> only one creates notifications/{postId}
    // and only explicitly enabled tokens receive FCM (legacy & disabled excluded).
    const makePublishReq = () =>
      worker.fetch(
        new Request("https://worker.example.com", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${idToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            postId: "post_123",
            notificationTitle: "Custom Push Title",
            notificationMessage: "Custom Push Message",
          }),
        }),
        env,
      );

    const [resA, resB] = await Promise.all([makePublishReq(), makePublishReq()]);
    assert.equal(resA.status, 200);
    assert.equal(resB.status, 200);

    const bodyA = (await resA.json()) as { ok: boolean; sent?: number; duplicate: boolean };
    const bodyB = (await resB.json()) as { ok: boolean; sent?: number; duplicate: boolean };
    const nonDup = bodyA.duplicate ? bodyB : bodyA;
    const dup = bodyA.duplicate ? bodyA : bodyB;

    assert.equal(nonDup.ok, true);
    assert.equal(nonDup.duplicate, false);
    assert.equal(nonDup.sent, 1);
    assert.equal(dup.ok, true);
    assert.equal(dup.duplicate, true);

    assert.deepEqual(fcmSentTokens, ["tok_enabled"]);
    assert.equal(fcmSentTokens.includes("tok_disabled"), false);
    assert.equal(fcmSentTokens.includes("tok_legacy"), false);

    const firstMsg = (fcmPayloads[0] as {
      message: {
        notification: { title: string; body: string };
        data: { postId: string; imageUrl?: string };
        android: { notification: { image?: string } };
      };
    }).message;
    assert.equal(firstMsg.notification.title, "Custom Push Title");
    assert.equal(firstMsg.notification.body, "Custom Push Message");
    assert.equal(firstMsg.data.postId, "post_123");
    assert.equal(
      firstMsg.android.notification.image,
      "https://res.cloudinary.com/demo/image/upload/v1/sample.jpg",
    );

    // 3. Subsequent request for existing notification record -> duplicate: true, 0 new FCM sends
    const dupRes = await makePublishReq();
    assert.equal(dupRes.status, 200);
    const dupBody = (await dupRes.json()) as { ok: boolean; duplicate: boolean };
    assert.equal(dupBody.ok, true);
    assert.equal(dupBody.duplicate, true);
    assert.equal(fcmSentTokens.length, 1);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Worker CORS handles allowed/disallowed OPTIONS, authenticated POST, and error responses", async () => {
  const { publicJwk, saPrivatePem, idToken } = await createTestKeys("test-kid-cors");
  const originalFetch = globalThis.fetch;

  globalThis.fetch = (async (input: RequestInfo | URL) => {
    const url = typeof input === "string" ? input : input.toString();
    if (url.includes("securetoken@system.gserviceaccount.com")) {
      return new Response(
        JSON.stringify({ keys: [{ ...publicJwk, kid: "test-kid-cors" }] }),
        {
          status: 200,
          headers: { "Content-Type": "application/json", "Cache-Control": "max-age=300" },
        },
      );
    }
    if (url === "https://oauth2.googleapis.com/token") {
      return new Response(JSON.stringify({ access_token: "sa-token", expires_in: 3600 }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }
    if (url.endsWith("/documents/posts/post_cors")) {
      return new Response(
        JSON.stringify({
          name: "projects/borif-tech/databases/(default)/documents/posts/post_cors",
          fields: {
            isPublished: { booleanValue: true },
            title: { stringValue: "CORS Post" },
            shortDescription: { stringValue: "CORS Short" },
          },
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }
    if (url.includes("/documents/notifications/post_cors")) {
      return new Response(JSON.stringify({ name: "notifications/post_cors" }), { status: 200 });
    }
    if (url.endsWith("/documents:runQuery")) {
      return new Response(JSON.stringify([]), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }
    return new Response("Unhandled", { status: 500 });
  }) as typeof fetch;

  try {
    const env = {
      FIREBASE_PROJECT_ID: "borif-tech",
      SUPER_ADMIN_EMAIL: "hisakkedi@gmail.com",
      FIREBASE_CLIENT_EMAIL: "sa@borif-tech.iam.gserviceaccount.com",
      FIREBASE_PRIVATE_KEY: saPrivatePem,
      ALLOWED_ORIGINS: "https://admin.boriif.example",
    };

    // 1. Allowed-origin OPTIONS preflight (no auth required)
    const preflightAllowed = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "OPTIONS",
        headers: {
          Origin: "https://borif-tech.web.app",
          "Access-Control-Request-Method": "POST",
          "Access-Control-Request-Headers": "Authorization, Content-Type",
        },
      }),
      env,
    );
    assert.equal(preflightAllowed.status, 204);
    assert.equal(
      preflightAllowed.headers.get("Access-Control-Allow-Origin"),
      "https://borif-tech.web.app",
    );
    assert.equal(
      preflightAllowed.headers.get("Access-Control-Allow-Methods"),
      "POST, OPTIONS",
    );
    assert.equal(
      preflightAllowed.headers.get("Access-Control-Allow-Headers"),
      "Authorization, Content-Type",
    );
    assert.equal(preflightAllowed.headers.get("Access-Control-Max-Age"), "86400");

    // Localhost dev origin and ALLOWED_ORIGINS env entry are also allowed
    const preflightCustom = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "OPTIONS",
        headers: { Origin: "https://admin.boriif.example" },
      }),
      env,
    );
    assert.equal(preflightCustom.status, 204);
    assert.equal(
      preflightCustom.headers.get("Access-Control-Allow-Origin"),
      "https://admin.boriif.example",
    );

    const preflightLocal = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "OPTIONS",
        headers: { Origin: "http://localhost:5173" },
      }),
      env,
    );
    assert.equal(preflightLocal.status, 204);
    assert.equal(
      preflightLocal.headers.get("Access-Control-Allow-Origin"),
      "http://localhost:5173",
    );

    // 2. Disallowed-origin OPTIONS preflight -> 403, no Allow-Origin header
    const preflightDenied = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "OPTIONS",
        headers: { Origin: "https://evil.example.com" },
      }),
      env,
    );
    assert.equal(preflightDenied.status, 403);
    assert.equal(preflightDenied.headers.get("Access-Control-Allow-Origin"), null);

    // 3. Allowed-origin authenticated POST -> 200 with CORS headers
    const postAllowed = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "POST",
        headers: {
          Origin: "https://borif-tech.web.app",
          Authorization: `Bearer ${idToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          postId: "post_cors",
          notificationTitle: "Title",
          notificationMessage: "Body",
        }),
      }),
      env,
    );
    assert.equal(postAllowed.status, 200);
    assert.equal(
      postAllowed.headers.get("Access-Control-Allow-Origin"),
      "https://borif-tech.web.app",
    );

    // 4. CORS headers on error responses (401 unauthorized & 400 bad_request)
    const unauthErr = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "POST",
        headers: {
          Origin: "https://borif-tech.web.app",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ postId: "post_cors" }),
      }),
      env,
    );
    assert.equal(unauthErr.status, 401);
    assert.equal(
      unauthErr.headers.get("Access-Control-Allow-Origin"),
      "https://borif-tech.web.app",
    );

    const badReqErr = await worker.fetch(
      new Request("https://worker.example.com", {
        method: "POST",
        headers: {
          Origin: "https://borif-tech.web.app",
          Authorization: `Bearer ${idToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ postId: "" }),
      }),
      env,
    );
    assert.equal(badReqErr.status, 400);
    assert.equal(
      badReqErr.headers.get("Access-Control-Allow-Origin"),
      "https://borif-tech.web.app",
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("pemToArrayBuffer normalizes valid Firebase-style PKCS#8 PEMs and classifies every failure category safely", async () => {
  const { publicJwk, saPrivatePem, idToken } = await createTestKeys("test-kid-pem");
  const expectedDer = new Uint8Array(pemToArrayBuffer(saPrivatePem));

  // Windows CRLF line endings
  const crlfPem = saPrivatePem.replace(/\n/g, "\r\n");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(crlfPem)), expectedDer);

  // Literal escaped \n (as stored in Firebase JSON / Cloudflare secrets)
  const escapedNewlinePem = saPrivatePem.replace(/\n/g, "\\n");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(escapedNewlinePem)), expectedDer);

  // Double-escaped \\n and triple-escaped \\\n (common when copying/escaping secrets)
  const doubleEscapedPem = saPrivatePem.replace(/\n/g, "\\\\n");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(doubleEscapedPem)), expectedDer);
  const tripleEscapedPem = saPrivatePem.replace(/\n/g, "\\\\\\n");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(tripleEscapedPem)), expectedDer);

  // Firebase service-account JSON `private_key` value (with trailing \n)
  const firebaseJsonPrivateKey = `${saPrivatePem}\n`.replace(/\n/g, "\\n");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(firebaseJsonPrivateKey)), expectedDer);
  const parsedFromJson = JSON.parse(
    JSON.stringify({ private_key: `${saPrivatePem}\n` }),
  ) as { private_key: string };
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(parsedFromJson.private_key)), expectedDer);

  // Literal escaped \r\n with surrounding JSON quotes
  const quotedEscapedCrlfPem = `"${saPrivatePem.replace(/\n/g, "\\r\\n")}\\n"`;
  const parsedBuf = pemToArrayBuffer(quotedEscapedCrlfPem);
  assert.deepEqual(new Uint8Array(parsedBuf), expectedDer);

  // Unpadded Base64 body (e.g. if trailing '=' was stripped)
  const unpaddedPem = saPrivatePem.replace(/=+(\n-----END)/, "$1");
  assert.deepEqual(new Uint8Array(pemToArrayBuffer(unpaddedPem)), expectedDer);

  // Verify the normalized bytes import cleanly as PKCS#8
  const importedKey = await crypto.subtle.importKey(
    "pkcs8",
    parsedBuf,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  assert.equal(importedKey.type, "private");

  // 1. Empty input
  assert.throws(() => pemToArrayBuffer(""), /invalid_private_key:empty_input/);
  assert.throws(() => pemToArrayBuffer('""'), /invalid_private_key:empty_input/);

  // 2. Missing PEM content
  assert.throws(
    () => pemToArrayBuffer("-----BEGIN PRIVATE KEY-----\n-----END PRIVATE KEY-----"),
    /invalid_private_key:missing_pem_content/,
  );

  // 3. Invalid Base64 characters + safe character-class counts (never logs key values)
  {
    const originalConsoleError = console.error;
    const logs: Array<Record<string, unknown>> = [];
    console.error = (...args: unknown[]) => {
      if (args[1] && typeof args[1] === "object") {
        logs.push(args[1] as Record<string, unknown>);
      }
    };
    try {
      assert.throws(
        () =>
          pemToArrayBuffer(
            '-----BEGIN PRIVATE KEY-----\nnot\\valid"base64,:_-!\n-----END PRIVATE KEY-----',
          ),
        /invalid_private_key:invalid_base64_chars/,
      );
      assert.equal(logs.length, 1);
      assert.equal(logs[0].backslashCount, 1);
      assert.equal(logs[0].quoteCount, 1);
      assert.equal(logs[0].commaCount, 1);
      assert.equal(logs[0].colonCount, 1);
      assert.equal(logs[0].hyphenOrUnderscoreCount, 2);
      assert.equal(logs[0].otherInvalidCharCount, 1);
      assert.equal(logs[0].totalInvalidCharCount, 7);
      assert.equal(JSON.stringify(logs[0]).includes("not"), false);
    } finally {
      console.error = originalConsoleError;
    }
  }

  // 4. Invalid Base64 length or padding (mod4 === 1 or misplaced '=')
  assert.throws(
    () => pemToArrayBuffer("-----BEGIN PRIVATE KEY-----\nABCDE\n-----END PRIVATE KEY-----"),
    /invalid_private_key:invalid_base64_length_or_padding/,
  );
  assert.throws(
    () => pemToArrayBuffer("-----BEGIN PRIVATE KEY-----\nAB=\n-----END PRIVATE KEY-----"),
    /invalid_private_key:invalid_base64_length_or_padding/,
  );

  // 5. Valid Base64 that is NOT a valid DER/PKCS#8 key -> invalid_pkcs8_der
  const originalConsoleError = console.error;
  const loggedPayloads: unknown[] = [];
  console.error = (...args: unknown[]) => {
    loggedPayloads.push(args);
  };

  try {
    const nonDerSecret = "-----BEGIN PRIVATE KEY-----\nYWJjZGVmZ2g=\n-----END PRIVATE KEY-----";
    await assert.rejects(
      () => importPkcs8PrivateKey(nonDerSecret),
      /invalid_private_key:invalid_pkcs8_der/,
    );
    const serializedLogs = JSON.stringify(loggedPayloads);
    assert.match(serializedLogs, /invalid_private_key:invalid_pkcs8_der/);
    assert.equal(serializedLogs.includes("YWJjZGVmZ2g="), false);
  } finally {
    console.error = originalConsoleError;
  }
});
