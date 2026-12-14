"use strict";
// Sign-in through Firebase Authentication. The game opens a page served by this
// server; that page uses the Firebase web SDK (Google, Facebook, Microsoft or
// phone, as enabled in the Firebase console) and posts the resulting Firebase
// ID token back here. The server verifies the token before trusting any claim.
const webcrypto = globalThis.crypto;

const JWKS_ENDPOINT = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
const CLOCK_SKEW_S = 60;
const KNOWN_PROVIDERS = ["google", "facebook", "microsoft", "phone"];

const b64url = (buf) => Buffer.from(buf).toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromB64url = (text) => Buffer.from(String(text).replace(/-/g, "+").replace(/_/g, "/"), "base64");

/**
 * Verifies a Firebase ID token: RS256 signature with Firebase's published keys,
 * issuer and audience for this project, expiry, issued-at and auth time.
 */
async function verifyFirebaseIdToken(idToken, { projectId, getKeys, now = Date.now() }) {
  const parts = String(idToken || "").split(".");
  if (parts.length !== 3) throw Error("SIGN_IN_TOKEN_INVALID");
  let header, claims;
  try {
    header = JSON.parse(fromB64url(parts[0]).toString("utf8"));
    claims = JSON.parse(fromB64url(parts[1]).toString("utf8"));
  } catch (_) {
    throw Error("SIGN_IN_TOKEN_INVALID");
  }
  if (header.alg !== "RS256" || typeof header.kid !== "string") throw Error("SIGN_IN_TOKEN_INVALID");
  const jwk = (await getKeys()).find((k) => k.kid === header.kid);
  if (!jwk) throw Error("SIGN_IN_TOKEN_INVALID");
  // WebCrypto works the same in Node and on Cloudflare Workers.
  let valid = false;
  try {
    const key = await webcrypto.subtle.importKey("jwk", { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RS256", ext: true }, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
    valid = await webcrypto.subtle.verify("RSASSA-PKCS1-v1_5", key, fromB64url(parts[2]), new TextEncoder().encode(parts[0] + "." + parts[1]));
  } catch (_) {
    valid = false;
  }
  if (!valid) throw Error("SIGN_IN_TOKEN_INVALID");
  const nowS = Math.floor(now / 1000);
  if (claims.iss !== "https://securetoken.google.com/" + projectId) throw Error("SIGN_IN_TOKEN_INVALID");
  if (claims.aud !== projectId) throw Error("SIGN_IN_TOKEN_INVALID");
  if (typeof claims.exp !== "number" || claims.exp + CLOCK_SKEW_S < nowS) throw Error("SIGN_IN_TOKEN_EXPIRED");
  if (typeof claims.iat !== "number" || claims.iat - CLOCK_SKEW_S > nowS) throw Error("SIGN_IN_TOKEN_INVALID");
  if (typeof claims.auth_time === "number" && claims.auth_time - CLOCK_SKEW_S > nowS) throw Error("SIGN_IN_TOKEN_INVALID");
  if (typeof claims.sub !== "string" || !claims.sub || claims.sub.length > 128) throw Error("SIGN_IN_TOKEN_INVALID");
  return claims;
}

/** Maps Firebase's sign_in_provider to the short names used in the game. */
function providerName(claims) {
  const raw = String((claims.firebase && claims.firebase.sign_in_provider) || "");
  return { "google.com": "google", "facebook.com": "facebook", "microsoft.com": "microsoft", phone: "phone", password: "email" }[raw] || raw || "unknown";
}

/**
 * Firebase sign-in for this server, or null when not configured.
 * `webConfig` is the Firebase web app config (public values: apiKey, authDomain, projectId, appId).
 */
function createFirebaseAuth({ webConfig, providers = ["google"], publicUrl, fetchImpl = fetch, clock = Date.now }) {
  if (!webConfig || !webConfig.apiKey || !webConfig.projectId || !webConfig.authDomain || !publicUrl) return null;
  const enabled = providers.filter((p) => KNOWN_PROVIDERS.includes(p));
  if (enabled.length === 0) return null;
  let cachedKeys = null;
  let keysExpireAt = 0;

  async function getKeys() {
    if (cachedKeys && clock() < keysExpireAt) return cachedKeys;
    const res = await fetchImpl(JWKS_ENDPOINT);
    if (!res.ok) throw Error("SIGN_IN_UNAVAILABLE");
    const body = await res.json();
    const maxAge = /max-age=(\d+)/.exec((res.headers && res.headers.get && res.headers.get("cache-control")) || "");
    cachedKeys = body.keys || [];
    keysExpireAt = clock() + (maxAge ? Number(maxAge[1]) * 1000 : 3600_000);
    return cachedKeys;
  }

  return {
    providers: enabled,
    webConfig: {
      apiKey: webConfig.apiKey, authDomain: webConfig.authDomain, projectId: webConfig.projectId,
      appId: webConfig.appId, messagingSenderId: webConfig.messagingSenderId,
    },
    startUrl(state) { return publicUrl.replace(/\/+$/, "") + "/auth/start?state=" + encodeURIComponent(state); },
    verify(idToken) { return verifyFirebaseIdToken(idToken, { projectId: webConfig.projectId, getKeys, now: clock() }); },
  };
}

module.exports = { createFirebaseAuth, verifyFirebaseIdToken, providerName, b64url, KNOWN_PROVIDERS };
