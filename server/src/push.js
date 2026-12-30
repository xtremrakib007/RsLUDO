"use strict";
// Notifications on a friend's phone through Firebase Cloud Messaging (FCM), so an invite
// also reaches someone whose app is closed. The phone app writes the words itself, in the
// player's language; only who invites and the room code are sent.
//
// Needs the key of a Google service account that may send messages (docs/PUSH_SETUP.md).
// Without it nothing here is on and friends can only be invited while they are online.
const { b64url } = require("./firebase");

const webcrypto = globalThis.crypto;
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const TOKEN_URL = "https://oauth2.googleapis.com/token";
const TIMEOUT_MS = 8000;
/** Phones per account; the oldest makes room. */
const MAX_PHONES = 5;
/** A phone that has not opened the game this long no longer gets invites. */
const KEEP_MS = 60 * 24 * 60 * 60_000;
/** An invite the phone cannot get in this time is not worth showing. */
const INVITE_TTL_S = 10 * 60;
const TOKEN = /^[\w:.-]{20,1024}$/;

/** The service account key as an object, or null when it is missing or not one. */
function readServiceAccount(text) {
  if (!text) return null;
  try {
    const key = JSON.parse(text);
    return key && key.project_id && key.client_email && String(key.private_key || "").includes("PRIVATE KEY") ? key : null;
  } catch (_) {
    return null;
  }
}

/**
 * Sends one message to one phone: resolves to "sent", "gone" (that phone no longer has the
 * app, forget it) or "failed". Null when there is no service account.
 */
function createFcmSender({ serviceAccount, fetchImpl = fetch, clock = Date.now }) {
  if (!serviceAccount) return null;
  let access = null;
  let accessUntil = 0;

  async function signedRequest() {
    const now = Math.floor(clock() / 1000);
    const part = (value) => b64url(Buffer.from(JSON.stringify(value)));
    const body = part({ alg: "RS256", typ: "JWT" }) + "." + part({ iss: serviceAccount.client_email, scope: SCOPE, aud: TOKEN_URL, iat: now, exp: now + 3600 });
    const der = Buffer.from(serviceAccount.private_key.replace(/-----[A-Z ]+-----/g, "").replace(/\s/g, ""), "base64");
    const key = await webcrypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
    return body + "." + b64url(await webcrypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(body)));
  }
  async function accessToken() {
    if (access && clock() < accessUntil) return access;
    const res = await fetchImpl(TOKEN_URL, {
      method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, signal: AbortSignal.timeout(TIMEOUT_MS),
      body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: await signedRequest() }).toString(),
    });
    if (!res.ok) throw Error("Google did not accept the service account key (" + res.status + ")");
    const body = await res.json();
    access = body.access_token;
    accessUntil = clock() + (Number(body.expires_in || 3600) - 120) * 1000;
    return access;
  }

  return async function send(token, data) {
    try {
      const res = await fetchImpl(`https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`, {
        method: "POST", signal: AbortSignal.timeout(TIMEOUT_MS),
        headers: { "Content-Type": "application/json", Authorization: "Bearer " + await accessToken() },
        body: JSON.stringify({ message: { token, data, android: { priority: "HIGH", ttl: INVITE_TTL_S + "s" } } }),
      });
      if (res.ok) return "sent";
      if (res.status === 401) access = null;
      const error = ((await res.json().catch(() => ({}))) || {}).error || {};
      const code = ((error.details || []).find((d) => d && d.errorCode) || {}).errorCode;
      if (code === "UNREGISTERED" || code === "SENDER_ID_MISMATCH") return "gone";
      // Never the phone's token: only what kind of failure it was.
      console.error("push not sent", res.status, code || error.status || "");
    } catch (e) {
      console.error("push not sent", String((e && e.message) || e));
    }
    return "failed";
  };
}

/** The phones of each account, kept on the account as [{ token, at }]. `hooks`: { send, accounts, clock, allow(key, limit, windowMs) }. */
function createPush({ send, accounts, clock, allow }) {
  const phones = (account) => (account && Array.isArray(account.phones) ? account.phones : []).filter((x) => clock() - x.at < KEEP_MS);

  function forget(token, except = null) {
    let changed = false;
    for (const a of accounts.accounts) {
      if (a === except || !Array.isArray(a.phones) || !a.phones.some((x) => x.token === token)) continue;
      a.phones = a.phones.filter((x) => x.token !== token);
      changed = true;
    }
    return changed;
  }

  return {
    enabled: !!send,
    reaches: (account) => !!send && phones(account).length > 0,
    /** This phone now belongs to `account`, and to nobody else. */
    add(account, token) {
      if (!TOKEN.test(String(token || ""))) throw Error("INVALID_PHONE");
      let changed = forget(token, account);
      const known = phones(account).find((x) => x.token === token);
      // The app says so at every start; once a day is enough to write down.
      if (!known || clock() - known.at > 24 * 60 * 60_000) {
        account.phones = [...phones(account).filter((x) => x.token !== token), { token, at: clock() }].slice(-MAX_PHONES);
        changed = true;
      }
      if (changed) accounts.saveAccounts();
    },
    remove(token) { if (forget(token)) accounts.saveAccounts(); },
    /** False when these two had an invite moments ago, or this friend gets too many. */
    mayInvite: (from, to) => allow(`push:${from.id}:${to.id}`, 1, 60_000) && allow(`push-hour:${from.id}:${to.id}`, 6, 60 * 60_000) && allow(`push-all:${to.id}`, 20, 60 * 60_000),
    /** Shows the invite on the friend's phones (or just `only`). True when at least one took it. */
    async invite(account, { from_name, room_code, party }, only = null) {
      if (!send) return false;
      const data = { kind: "invite", from: String(from_name), code: String(room_code), party: party ? "1" : "0" };
      const tokens = phones(account).map((x) => x.token).filter((token) => !only || token === only);
      const results = await Promise.all(tokens.map((token) => send(token, data)));
      const gone = tokens.filter((_, i) => results[i] === "gone");
      if (gone.map((token) => forget(token)).some(Boolean)) accounts.saveAccounts();
      return results.includes("sent");
    },
  };
}

module.exports = { createPush, createFcmSender, readServiceAccount };
