"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const { verifyIdToken, createGoogleProvider, b64url } = require("../src/google");

const CLIENT_ID = "test-client.apps.googleusercontent.com";
const { publicKey, privateKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
const jwk = { ...publicKey.export({ format: "jwk" }), kid: "key-1", alg: "RS256", use: "sig" };

function signToken(claims, { kid = "key-1", key = privateKey } = {}) {
  const head = b64url(JSON.stringify({ alg: "RS256", kid, typ: "JWT" }));
  const body = b64url(JSON.stringify(claims));
  const sig = crypto.sign("RSA-SHA256", Buffer.from(head + "." + body), key);
  return head + "." + body + "." + b64url(sig);
}
const nowS = () => Math.floor(Date.now() / 1000);
const baseClaims = (extra = {}) => ({ iss: "https://accounts.google.com", aud: CLIENT_ID, sub: "g-123", email: "gina@gmail.com", email_verified: true, given_name: "Gina", iat: nowS(), exp: nowS() + 3600, ...extra });
const getKeys = async () => [jwk];

test("ID token verification accepts a valid token and rejects tampering", async () => {
  const claims = await verifyIdToken(signToken(baseClaims()), { clientId: CLIENT_ID, getKeys });
  assert.equal(claims.sub, "g-123");
  await assert.rejects(verifyIdToken(signToken(baseClaims({ aud: "someone-else" })), { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/);
  await assert.rejects(verifyIdToken(signToken(baseClaims({ iss: "https://evil.example" })), { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/);
  await assert.rejects(verifyIdToken(signToken(baseClaims({ exp: nowS() - 3600 })), { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_EXPIRED/);
  await assert.rejects(verifyIdToken(signToken(baseClaims(), { kid: "unknown" }), { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/);
  const other = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey;
  await assert.rejects(verifyIdToken(signToken(baseClaims(), { key: other }), { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/, "signature from another key");
  const [h, , sig] = signToken(baseClaims()).split(".");
  const forged = h + "." + b64url(JSON.stringify(baseClaims({ sub: "admin" }))) + "." + sig;
  await assert.rejects(verifyIdToken(forged, { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/, "edited claims");
  await assert.rejects(verifyIdToken("not.a.jwt", { clientId: CLIENT_ID, getKeys }), /GOOGLE_TOKEN_INVALID/);
});

test("Google provider builds a PKCE auth URL and exchanges codes server-side", async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url, init });
    if (url.includes("/certs")) return { ok: true, headers: new Map([["cache-control", "max-age=600"]]), json: async () => ({ keys: [jwk] }) };
    return { ok: true, json: async () => ({ id_token: signToken(baseClaims()) }) };
  };
  assert.equal(createGoogleProvider({ clientId: CLIENT_ID }), null, "disabled without full configuration");
  const google = createGoogleProvider({ clientId: CLIENT_ID, clientSecret: "secret", publicUrl: "https://ludo.example.com/", fetchImpl });
  const url = new URL(google.authUrl("state123", "challenge456"));
  assert.equal(url.origin + url.pathname, "https://accounts.google.com/o/oauth2/v2/auth");
  assert.equal(url.searchParams.get("redirect_uri"), "https://ludo.example.com/auth/google/callback");
  assert.equal(url.searchParams.get("code_challenge_method"), "S256");
  assert.equal(url.searchParams.get("state"), "state123");
  assert.equal(url.searchParams.get("client_secret"), null, "secret never goes to the browser");
  const claims = await google.exchange("auth-code", "verifier");
  assert.equal(claims.email, "gina@gmail.com");
  const tokenCall = calls.find((c) => c.url.includes("/token"));
  const form = new URLSearchParams(tokenCall.init.body);
  assert.equal(form.get("code_verifier"), "verifier");
  assert.equal(form.get("client_secret"), "secret");
  await google.exchange("auth-code", "verifier");
  assert.equal(calls.filter((c) => c.url.includes("/certs")).length, 1, "Google keys are cached");
});

/** Fake provider: the "code" names which claims Google would return. */
function fakeGoogle(identities) {
  return {
    authUrl: (state, challenge) => "https://accounts.google.com/auth?state=" + state + "&code_challenge=" + challenge,
    exchange: async (code) => {
      if (!identities[code]) throw Error("GOOGLE_EXCHANGE_FAILED");
      return identities[code];
    },
  };
}

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup(identities, extra = {}) {
  let now = 5_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, google: fakeGoogle(identities), ...extra });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  return { game, client, advance: (ms) => { now += ms; game.tick(); } };
}

async function startGoogle(c, link = false) {
  await c.send({ type: "GOOGLE_SIGN_IN_START", link });
  const reply = c.ws.last("GOOGLE_SIGN_IN_URL");
  assert.ok(reply, "server returns the Google URL");
  assert.ok(!reply.url.includes(reply.poll_secret), "poll secret never goes into the browser URL");
  c.pollSecret = reply.poll_secret;
  return reply.state;
}

test("Google sign-in creates an account and signs the waiting app in", async () => {
  const { game, client } = setup({ gina: baseClaims() });
  const app = await client("Guest 1");
  assert.equal(app.ws.last("WELCOME").google_sign_in, true);
  const state = await startGoogle(app);
  const page = await game.googleCallback({ state, code: "gina" });
  assert.equal(page.ok, true);
  const auth = app.ws.last("AUTH_OK");
  assert.equal(auth.account.email, "gina@gmail.com");
  assert.equal(auth.account.display_name, "Gina");
  assert.deepEqual(auth.account.providers, { password: false, google: true });
  assert.equal((await game.googleCallback({ state, code: "gina" })).ok, false, "a state can be used only once");
  // The same Google identity later signs in to the same account.
  const other = await client("Guest 2");
  await game.googleCallback({ state: await startGoogle(other), code: "gina" });
  assert.equal(other.ws.last("AUTH_OK").account.account_id, auth.account.account_id);
});

test("Google-only accounts cannot use password sign-in until they set a password", async () => {
  const { game, client } = setup({ gina: baseClaims() });
  const app = await client("G");
  await game.googleCallback({ state: await startGoogle(app), code: "gina" });
  const probe = await client("P");
  await probe.send({ type: "LOGIN", email: "gina@gmail.com", password: "anything123" });
  assert.equal(probe.ws.last("ERROR").reason, "INVALID_CREDENTIALS");
  await app.send({ type: "UNLINK_GOOGLE" });
  assert.equal(app.ws.last("ERROR").reason, "SET_PASSWORD_FIRST");
  await app.send({ type: "CHANGE_PASSWORD", new_password: "newpassword1" });
  assert.equal(app.ws.last("AUTH_OK").account.providers.password, true, "password set without an old one");
  await probe.send({ type: "LOGIN", email: "gina@gmail.com", password: "newpassword1" });
  assert.ok(probe.ws.last("AUTH_OK"));
  assert.ok(app.ws.last("SESSION_REPLACED"), "signing in elsewhere moves the session to the new device");
  await probe.send({ type: "UNLINK_GOOGLE" });
  assert.equal(probe.ws.last("ACCOUNT").account.providers.google, false);
});

test("an existing email account is never taken over; it links Google explicitly", async () => {
  const { game, client } = setup({ sam: baseClaims({ sub: "g-sam", email: "sam@example.com", given_name: "Sam" }) });
  const owner = await client("Sam");
  await owner.send({ type: "REGISTER", email: "sam@example.com", password: "password123", display_name: "Sam" });
  const accountId = owner.ws.last("AUTH_OK").account.account_id;
  const stranger = await client("Stranger");
  await game.googleCallback({ state: await startGoogle(stranger), code: "sam" });
  assert.equal(stranger.ws.last("ERROR").reason, "GOOGLE_EMAIL_EXISTS");
  assert.equal(stranger.ws.last("AUTH_OK"), null);
  await game.googleCallback({ state: await startGoogle(owner, true), code: "sam" });
  assert.equal(owner.ws.last("GOOGLE_LINKED").account.providers.google, true);
  const phone = await client("Phone");
  await game.googleCallback({ state: await startGoogle(phone), code: "sam" });
  assert.equal(phone.ws.last("AUTH_OK").account.account_id, accountId, "Google now signs in to the linked account");
});

test("a Google identity cannot be linked to two accounts; unverified emails are refused", async () => {
  const { game, client } = setup({ gina: baseClaims(), shady: baseClaims({ sub: "g-x", email: "x@example.com", email_verified: false }) });
  const g = await client("G");
  await game.googleCallback({ state: await startGoogle(g), code: "gina" });
  const other = await client("O");
  await other.send({ type: "REGISTER", email: "o@example.com", password: "password123" });
  await game.googleCallback({ state: await startGoogle(other, true), code: "gina" });
  assert.equal(other.ws.last("ERROR").reason, "GOOGLE_ALREADY_LINKED");
  const u = await client("U");
  await game.googleCallback({ state: await startGoogle(u), code: "shady" });
  assert.equal(u.ws.last("ERROR").reason, "GOOGLE_EMAIL_UNVERIFIED");
  await u.send({ type: "GOOGLE_SIGN_IN_START", link: true });
  assert.equal(u.ws.last("ERROR").reason, "NOT_SIGNED_IN", "linking needs a signed-in account");
});

test("if the app was in the background, it collects the sign-in when it reconnects", async () => {
  const { game, client } = setup({ gina: baseClaims() });
  const app = await client("G");
  const token = app.ws.last("WELCOME").reconnect_token;
  const state = await startGoogle(app);
  app.conn.close(); // phone switched to the browser and dropped the socket
  assert.equal((await game.googleCallback({ state, code: "gina" })).ok, true);
  const back = await client("G", { reconnect_token: token });
  await back.send({ type: "GOOGLE_SIGN_IN_POLL", state, poll_secret: app.pollSecret });
  assert.equal(back.ws.last("AUTH_OK").account.email, "gina@gmail.com");
  await back.send({ type: "GOOGLE_SIGN_IN_POLL", state, poll_secret: app.pollSecret });
  assert.equal(back.ws.last("ERROR").reason, "GOOGLE_SIGN_IN_EXPIRED", "result is collected once");
  // Knowing the state (it is in the browser URL) is not enough to steal a pending result.
  const thief = await client("T");
  const victim = await client("V");
  const s2 = await startGoogle(victim);
  victim.conn.close();
  await game.googleCallback({ state: s2, code: "gina" });
  await thief.send({ type: "GOOGLE_SIGN_IN_POLL", state: s2 });
  assert.equal(thief.ws.last("ERROR").reason, "GOOGLE_SIGN_IN_EXPIRED");
  await thief.send({ type: "GOOGLE_SIGN_IN_POLL", state: s2, poll_secret: "0".repeat(48) });
  assert.equal(thief.ws.last("ERROR").reason, "GOOGLE_SIGN_IN_EXPIRED");
  await thief.send({ type: "GOOGLE_SIGN_IN_POLL", state: s2, poll_secret: victim.pollSecret });
  assert.ok(thief.ws.last("AUTH_OK"), "the real secret (held only by the app) still works after the failed guesses");
});

test("cancelled, expired and unconfigured Google sign-ins fail cleanly", async () => {
  const { game, client, advance } = setup({ gina: baseClaims() });
  const app = await client("G");
  const s1 = await startGoogle(app);
  assert.equal((await game.googleCallback({ state: s1, error: "access_denied" })).ok, false);
  assert.equal(app.ws.last("ERROR").reason, "GOOGLE_SIGN_IN_CANCELLED");
  const s2 = await startGoogle(app);
  advance(11 * 60_000);
  assert.equal((await game.googleCallback({ state: s2, code: "gina" })).ok, false);
  assert.equal((await game.googleCallback({ state: "made-up", code: "gina" })).ok, false);
  const off = createGameServer({ store: new MemoryStore(), rateLimits: false, autoTournaments: false });
  const ws = new FakeSocket();
  const conn = off.connect(ws, "x");
  await conn.message(JSON.stringify({ type: "HELLO" }));
  assert.equal(ws.last("WELCOME").google_sign_in, false);
  await conn.message(JSON.stringify({ type: "GOOGLE_SIGN_IN_START" }));
  assert.equal(ws.last("ERROR").reason, "GOOGLE_NOT_CONFIGURED");
});

test("the browser callback page is served safely", async () => {
  const http = require("node:http");
  const { createHttpHandler } = require("../src/index");
  const { game, client } = setup({ gina: baseClaims() });
  const app = await client("G");
  const state = await startGoogle(app);
  const server = http.createServer(createHttpHandler(game, ""));
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const base = "http://127.0.0.1:" + server.address().port;
  try {
    let res = await fetch(base + "/auth/google/callback?state=" + state + "&code=gina");
    assert.equal(res.status, 200);
    assert.match(res.headers.get("content-security-policy"), /default-src 'none'/);
    assert.match(await res.text(), /Signed in/);
    assert.ok(app.ws.last("AUTH_OK"));
    res = await fetch(base + "/auth/google/callback?state=%3Cscript%3E&code=x");
    assert.equal(res.status, 400);
    assert.ok(!(await res.text()).includes("<script>"));
  } finally {
    server.close();
  }
});

test("a sign-in pushed into a dead-but-open socket can still be collected", async () => {
  const { game, client } = setup({ gina: baseClaims() });
  const app = await client("G");
  const token = app.ws.last("WELCOME").reconnect_token;
  const state = await startGoogle(app);
  app.ws.send = () => {}; // the phone's socket silently died; the server has not noticed
  assert.equal((await game.googleCallback({ state, code: "gina" })).ok, true);
  const back = await client("G", { reconnect_token: token });
  await back.send({ type: "GOOGLE_SIGN_IN_POLL", state, poll_secret: app.pollSecret });
  assert.equal(back.ws.last("AUTH_OK").account.email, "gina@gmail.com", "the result was kept for the poll");
});
