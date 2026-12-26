"use strict";
// Checks a Google Play purchase with Google before the server adds coins.
//
// The app sends the purchase token it got from Google Play. This asks the Google Play
// Developer API (purchases.products.get) whether that token is a real, completed
// purchase of that product in this app, made for this player's account. It signs in
// to Google with a service account key (JSON) that the Play Console owner creates;
// the key is a server secret and never goes to the app.
//
// Works on Node and on Cloudflare Workers (WebCrypto and fetch only).

const TOKEN_URL = "https://oauth2.googleapis.com/token";
const SCOPE = "https://www.googleapis.com/auth/androidpublisher";
const API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications";

const b64url = (bytes) => Buffer.from(bytes).toString("base64").replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");

async function importKey(pem) {
  const body = String(pem).replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "");
  return globalThis.crypto.subtle.importKey("pkcs8", Buffer.from(body, "base64"), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
}

/**
 * Returns { verify(productId, purchaseToken) } or null when no service account is set.
 * verify resolves to { ok: true, order_id, test, account_ref } or { ok: false, reason }.
 */
function createPlayVerifier({ serviceAccount, packageName, fetchImpl = globalThis.fetch, clock = Date.now } = {}) {
  if (!serviceAccount || !packageName) return null;
  let creds;
  try { creds = typeof serviceAccount === "string" ? JSON.parse(serviceAccount) : serviceAccount; } catch (_) { return null; }
  if (!creds || !creds.client_email || !creds.private_key) return null;
  let keyPromise = null;
  let cached = null; // { token, expires_at }

  async function accessToken() {
    const now = clock();
    if (cached && cached.expires_at - 60_000 > now) return cached.token;
    keyPromise = keyPromise || importKey(creds.private_key);
    const key = await keyPromise;
    const iat = Math.floor(now / 1000);
    const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
    const claims = b64url(JSON.stringify({ iss: creds.client_email, scope: SCOPE, aud: creds.token_uri || TOKEN_URL, iat, exp: iat + 3600 }));
    const signature = await globalThis.crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(header + "." + claims));
    const assertion = header + "." + claims + "." + b64url(new Uint8Array(signature));
    const res = await fetchImpl(creds.token_uri || TOKEN_URL, {
      method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" },
      body: "grant_type=" + encodeURIComponent("urn:ietf:params:oauth:grant-type:jwt-bearer") + "&assertion=" + encodeURIComponent(assertion),
    });
    if (!res.ok) throw Error("PLAY_AUTH_FAILED");
    const data = await res.json();
    cached = { token: data.access_token, expires_at: now + Number(data.expires_in || 3600) * 1000 };
    return cached.token;
  }

  async function verify(productId, purchaseToken) {
    let res;
    try {
      const token = await accessToken();
      const url = `${API}/${encodeURIComponent(packageName)}/purchases/products/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(purchaseToken)}`;
      res = await fetchImpl(url, { headers: { authorization: "Bearer " + token } });
    } catch (_) {
      return { ok: false, reason: "PLAY_UNREACHABLE" };
    }
    // 400/404/410: Google does not know this token for this product.
    if (res.status === 400 || res.status === 404 || res.status === 410) return { ok: false, reason: "PURCHASE_NOT_FOUND" };
    if (!res.ok) return { ok: false, reason: "PLAY_UNREACHABLE" };
    const p = await res.json();
    // purchaseState: 0 purchased, 1 cancelled, 2 pending (not paid yet).
    if (p.purchaseState === 2) return { ok: false, reason: "PURCHASE_PENDING" };
    if (p.purchaseState !== 0) return { ok: false, reason: "PURCHASE_NOT_COMPLETED" };
    // purchaseType: 0 = test purchase (license testers), 1 = promo code, 2 = rewarded; absent = normal.
    return { ok: true, order_id: p.orderId || null, test: p.purchaseType === 0, account_ref: p.obfuscatedExternalAccountId || null };
  }

  return { verify };
}

module.exports = { createPlayVerifier };
