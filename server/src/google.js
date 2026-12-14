"use strict";
// Google sign-in through the OAuth 2.0 authorization-code flow with PKCE.
// The app opens the authorization URL in the system browser; Google redirects
// to this server, which exchanges the code (the client secret stays here) and
// verifies the returned ID token before trusting any of its claims.
const crypto = require("node:crypto");

const AUTH_ENDPOINT = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token";
const JWKS_ENDPOINT = "https://www.googleapis.com/oauth2/v3/certs";
const ISSUERS = ["accounts.google.com", "https://accounts.google.com"];
const CLOCK_SKEW_S = 60;

const b64url = (buf) => Buffer.from(buf).toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromB64url = (text) => Buffer.from(String(text).replace(/-/g, "+").replace(/_/g, "/"), "base64");

function pkcePair() {
  const verifier = b64url(crypto.randomBytes(32));
  const challenge = b64url(crypto.createHash("sha256").update(verifier).digest());
  return { verifier, challenge };
}

/**
 * Verifies a Google ID token (RS256 JWT) against Google's published keys and
 * checks issuer, audience, expiry and nonce-free claims. Returns the claims.
 */
async function verifyIdToken(idToken, { clientId, getKeys, now = Date.now() }) {
  const parts = String(idToken || "").split(".");
  if (parts.length !== 3) throw Error("GOOGLE_TOKEN_INVALID");
  let header, claims;
  try {
    header = JSON.parse(fromB64url(parts[0]).toString("utf8"));
    claims = JSON.parse(fromB64url(parts[1]).toString("utf8"));
  } catch (_) {
    throw Error("GOOGLE_TOKEN_INVALID");
  }
  if (header.alg !== "RS256" || typeof header.kid !== "string") throw Error("GOOGLE_TOKEN_INVALID");
  const keys = await getKeys();
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw Error("GOOGLE_TOKEN_INVALID");
  const key = crypto.createPublicKey({ key: jwk, format: "jwk" });
  const ok = crypto.verify("RSA-SHA256", Buffer.from(parts[0] + "." + parts[1]), key, fromB64url(parts[2]));
  if (!ok) throw Error("GOOGLE_TOKEN_INVALID");
  const nowS = Math.floor(now / 1000);
  if (!ISSUERS.includes(claims.iss)) throw Error("GOOGLE_TOKEN_INVALID");
  const audiences = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  if (!audiences.includes(clientId)) throw Error("GOOGLE_TOKEN_INVALID");
  if (typeof claims.exp !== "number" || claims.exp + CLOCK_SKEW_S < nowS) throw Error("GOOGLE_TOKEN_EXPIRED");
  if (typeof claims.iat === "number" && claims.iat - CLOCK_SKEW_S > nowS) throw Error("GOOGLE_TOKEN_INVALID");
  if (typeof claims.sub !== "string" || !claims.sub) throw Error("GOOGLE_TOKEN_INVALID");
  return claims;
}

/** Real Google client. Returns null when the server has no Google credentials configured. */
function createGoogleProvider({ clientId, clientSecret, publicUrl, fetchImpl = fetch, clock = Date.now }) {
  if (!clientId || !clientSecret || !publicUrl) return null;
  const redirectUri = publicUrl.replace(/\/+$/, "") + "/auth/google/callback";
  let cachedKeys = null;
  let keysExpireAt = 0;

  async function getKeys() {
    if (cachedKeys && clock() < keysExpireAt) return cachedKeys;
    const res = await fetchImpl(JWKS_ENDPOINT);
    if (!res.ok) throw Error("GOOGLE_UNAVAILABLE");
    const body = await res.json();
    const maxAge = /max-age=(\d+)/.exec(res.headers.get("cache-control") || "");
    cachedKeys = body.keys || [];
    keysExpireAt = clock() + (maxAge ? Number(maxAge[1]) * 1000 : 3600_000);
    return cachedKeys;
  }

  return {
    redirectUri,
    authUrl(state, challenge) {
      const params = new URLSearchParams({
        client_id: clientId, redirect_uri: redirectUri, response_type: "code", scope: "openid email profile",
        state, code_challenge: challenge, code_challenge_method: "S256", prompt: "select_account",
      });
      return AUTH_ENDPOINT + "?" + params.toString();
    },
    /** Exchanges an authorization code and returns verified ID-token claims. */
    async exchange(code, verifier) {
      const res = await fetchImpl(TOKEN_ENDPOINT, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code, client_id: clientId, client_secret: clientSecret, redirect_uri: redirectUri, grant_type: "authorization_code", code_verifier: verifier }).toString(),
      });
      if (!res.ok) throw Error("GOOGLE_EXCHANGE_FAILED");
      const body = await res.json();
      return verifyIdToken(body.id_token, { clientId, getKeys, now: clock() });
    },
  };
}

module.exports = { createGoogleProvider, verifyIdToken, pkcePair, b64url };
