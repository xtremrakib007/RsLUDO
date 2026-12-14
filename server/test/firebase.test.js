"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const { verifyFirebaseIdToken, createFirebaseAuth, b64url } = require("../src/firebase");

const PROJECT = "report-95401783";
const { privateKey, publicKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
const jwk = { ...publicKey.export({ format: "jwk" }), kid: "kid-1", alg: "RS256", use: "sig" };
const getKeys = async () => [jwk];
const nowS = () => Math.floor(Date.now() / 1000);

function signToken(claims, { kid = "kid-1", key = privateKey } = {}) {
  const head = b64url(JSON.stringify({ alg: "RS256", kid, typ: "JWT" }));
  const body = b64url(JSON.stringify(claims));
  return head + "." + body + "." + b64url(crypto.sign("RSA-SHA256", Buffer.from(head + "." + body), key));
}
const claimsFor = (extra = {}) => ({
  iss: "https://securetoken.google.com/" + PROJECT, aud: PROJECT, sub: "uid-gina", user_id: "uid-gina",
  email: "gina@gmail.com", email_verified: true, name: "Gina", iat: nowS(), exp: nowS() + 3600, auth_time: nowS(),
  firebase: { sign_in_provider: "google.com" }, ...extra,
});

test("Firebase ID tokens are verified: signature, project, issuer and expiry", async () => {
  const ok = await verifyFirebaseIdToken(signToken(claimsFor()), { projectId: PROJECT, getKeys });
  assert.equal(ok.sub, "uid-gina");
  const bad = async (token, pattern) => assert.rejects(verifyFirebaseIdToken(token, { projectId: PROJECT, getKeys }), pattern);
  await bad(signToken(claimsFor({ aud: "another-project" })), /SIGN_IN_TOKEN_INVALID/);
  await bad(signToken(claimsFor({ iss: "https://securetoken.google.com/another-project" })), /SIGN_IN_TOKEN_INVALID/);
  await bad(signToken(claimsFor({ exp: nowS() - 3600 })), /SIGN_IN_TOKEN_EXPIRED/);
  await bad(signToken(claimsFor({ iat: nowS() + 3600 })), /SIGN_IN_TOKEN_INVALID/);
  await bad(signToken(claimsFor(), { kid: "unknown" }), /SIGN_IN_TOKEN_INVALID/);
  const stranger = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey;
  await bad(signToken(claimsFor(), { key: stranger }), /SIGN_IN_TOKEN_INVALID/);
  const [h, , sig] = signToken(claimsFor()).split(".");
  await bad(h + "." + b64url(JSON.stringify(claimsFor({ sub: "someone-else" }))) + "." + sig, /SIGN_IN_TOKEN_INVALID/);
  await bad("garbage", /SIGN_IN_TOKEN_INVALID/);
});

test("Firebase sign-in is configured from the web config and caches Google's keys", async () => {
  const webConfig = require("../firebase-web-config.json");
  assert.equal(webConfig.projectId, PROJECT);
  assert.equal(createFirebaseAuth({ webConfig }), null, "needs the public URL");
  assert.equal(createFirebaseAuth({ webConfig, publicUrl: "https://x", providers: ["nonsense"] }), null);
  let keyFetches = 0;
  const fetchImpl = async () => { keyFetches++; return { ok: true, headers: new Map([["cache-control", "max-age=600"]]), json: async () => ({ keys: [jwk] }) }; };
  const social = createFirebaseAuth({ webConfig, publicUrl: "https://ludo.example.com/", providers: ["google", "phone", "bogus"], fetchImpl });
  assert.deepEqual(social.providers, ["google", "phone"]);
  assert.equal(social.startUrl("abc"), "https://ludo.example.com/auth/start?state=abc");
  assert.equal(social.webConfig.apiKey, webConfig.apiKey);
  await social.verify(signToken(claimsFor()));
  await social.verify(signToken(claimsFor()));
  assert.equal(keyFetches, 1);
});

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

/** The fake verifier accepts tokens named after claim sets. */
function setup(identities, extra = {}) {
  let now = 5_000_000;
  const social = {
    providers: ["google", "facebook", "phone"],
    webConfig: { apiKey: "k", authDomain: "d", projectId: PROJECT },
    startUrl: (state) => "https://ludo.example.com/auth/start?state=" + state,
    verify: async (token) => { if (!identities[token]) throw Error("SIGN_IN_TOKEN_INVALID"); return identities[token]; },
  };
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, social, ...extra });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  return { game, client, advance: (ms) => { now += ms; game.tick(); } };
}
async function start(c, link = false) {
  await c.send({ type: "SOCIAL_SIGN_IN_START", link });
  const reply = c.ws.last("SOCIAL_SIGN_IN_URL");
  assert.ok(reply, "server returns the sign-in page URL");
  assert.ok(!reply.url.includes(reply.poll_secret), "poll secret never goes into the browser URL");
  c.pollSecret = reply.poll_secret;
  return reply.state;
}

test("signing in through Firebase creates an account and signs the waiting app in", async () => {
  const { game, client } = setup({ gina: claimsFor() });
  const app = await client("Guest");
  assert.deepEqual(app.ws.last("WELCOME").social_sign_in, ["google", "facebook", "phone"]);
  const state = await start(app);
  assert.equal(game.socialAuth.pageAllowed(state), true);
  assert.equal((await game.socialAuth.complete(state, "bad-token")).ok, false, "a bad token can be retried");
  assert.equal(app.ws.last("AUTH_OK"), null);
  const page = await game.socialAuth.complete(state, "gina");
  assert.equal(page.ok, true);
  const auth = app.ws.last("AUTH_OK");
  assert.equal(auth.account.email, "gina@gmail.com");
  assert.equal(auth.account.display_name, "Gina");
  assert.deepEqual(auth.account.providers, { password: false, linked: true, social: ["google"] });
  assert.equal(game.socialAuth.pageAllowed(state), false, "the page link is single-use");
  assert.equal((await game.socialAuth.complete(state, "gina")).ok, false);
  const other = await client("Phone");
  await game.socialAuth.complete(await start(other), "gina");
  assert.equal(other.ws.last("AUTH_OK").account.account_id, auth.account.account_id, "same Firebase user, same account");
});

test("phone-only and unverified-email users get accounts without an email", async () => {
  const { game, client } = setup({
    phone: claimsFor({ sub: "uid-phone", email: undefined, email_verified: undefined, name: undefined, phone_number: "+60123456789", firebase: { sign_in_provider: "phone" } }),
    fb: claimsFor({ sub: "uid-fb", email: "taken@example.com", email_verified: false, name: "Fay", firebase: { sign_in_provider: "facebook.com" } }),
  });
  const owner = await client("Owner");
  await owner.send({ type: "REGISTER", email: "taken@example.com", password: "password123" });
  const p = await client("P");
  await game.socialAuth.complete(await start(p), "phone");
  const phoneAccount = p.ws.last("AUTH_OK").account;
  assert.equal(phoneAccount.email, null);
  assert.equal(phoneAccount.display_name, "Player");
  assert.ok(!JSON.stringify(phoneAccount).includes("+60123456789"), "phone number is not stored or shown");
  const f = await client("F");
  await game.socialAuth.complete(await start(f), "fb");
  const fb = f.ws.last("AUTH_OK").account;
  assert.equal(fb.email, null, "an unverified email is never attached, so it cannot take over the owner's account");
  assert.notEqual(fb.account_id, owner.ws.last("AUTH_OK").account.account_id);
});

test("a verified email that already has a password account is refused until linked", async () => {
  const { game, client } = setup({ sam: claimsFor({ sub: "uid-sam", email: "sam@example.com", name: "Sam" }) });
  const owner = await client("Sam");
  await owner.send({ type: "REGISTER", email: "sam@example.com", password: "password123", display_name: "Sam" });
  const accountId = owner.ws.last("AUTH_OK").account.account_id;
  const stranger = await client("S");
  const page = await game.socialAuth.complete(await start(stranger), "sam");
  assert.equal(page.ok, false);
  assert.equal(stranger.ws.last("ERROR").reason, "SOCIAL_EMAIL_EXISTS");
  await game.socialAuth.complete(await start(owner, true), "sam");
  assert.deepEqual(owner.ws.last("SOCIAL_LINKED").account.providers.social, ["google"]);
  const later = await client("L");
  await game.socialAuth.complete(await start(later), "sam");
  assert.equal(later.ws.last("AUTH_OK").account.account_id, accountId);
  // The same Firebase user cannot also be linked to a second account.
  const other = await client("O");
  await other.send({ type: "REGISTER", email: "o@example.com", password: "password123" });
  await game.socialAuth.complete(await start(other, true), "sam");
  assert.equal(other.ws.last("ERROR").reason, "SOCIAL_ALREADY_LINKED");
});

test("social-only accounts can add a password; unlinking needs one", async () => {
  const { game, client } = setup({ gina: claimsFor() });
  const app = await client("G");
  await game.socialAuth.complete(await start(app), "gina");
  await app.send({ type: "UNLINK_SOCIAL" });
  assert.equal(app.ws.last("ERROR").reason, "SET_PASSWORD_FIRST");
  await app.send({ type: "CHANGE_PASSWORD", new_password: "newpassword1" });
  assert.equal(app.ws.last("AUTH_OK").account.providers.password, true);
  await app.send({ type: "UNLINK_SOCIAL" });
  assert.equal(app.ws.last("ACCOUNT").account.providers.linked, false);
  const probe = await client("P");
  await probe.send({ type: "LOGIN", email: "gina@gmail.com", password: "newpassword1" });
  assert.ok(probe.ws.last("AUTH_OK"));
});

test("the app collects the result after reconnecting, even from a dead socket; others cannot", async () => {
  const { game, client } = setup({ gina: claimsFor() });
  const app = await client("G");
  const token = app.ws.last("WELCOME").reconnect_token;
  const state = await start(app);
  app.ws.send = () => {}; // phone switched to the browser; its socket died silently
  assert.equal((await game.socialAuth.complete(state, "gina")).ok, true);
  const thief = await client("T");
  await thief.send({ type: "SOCIAL_SIGN_IN_POLL", state });
  assert.equal(thief.ws.last("ERROR").reason, "SOCIAL_SIGN_IN_EXPIRED", "the state from the URL alone is not enough");
  await thief.send({ type: "SOCIAL_SIGN_IN_POLL", state, poll_secret: "0".repeat(48) });
  assert.equal(thief.ws.last("ERROR").reason, "SOCIAL_SIGN_IN_EXPIRED");
  const back = await client("G", { reconnect_token: token });
  await back.send({ type: "SOCIAL_SIGN_IN_POLL", state, poll_secret: app.pollSecret });
  assert.equal(back.ws.last("AUTH_OK").account.email, "gina@gmail.com");
  await back.send({ type: "SOCIAL_SIGN_IN_POLL", state, poll_secret: app.pollSecret });
  assert.equal(back.ws.last("ERROR").reason, "SOCIAL_SIGN_IN_EXPIRED", "collected only once");
});

test("cancel, expiry and an unconfigured server fail cleanly", async () => {
  const { game, client, advance } = setup({ gina: claimsFor() });
  const app = await client("G");
  const s1 = await start(app);
  assert.equal(game.socialAuth.cancel(s1).ok, true);
  assert.equal(app.ws.last("ERROR").reason, "SOCIAL_SIGN_IN_CANCELLED");
  const s2 = await start(app);
  advance(11 * 60_000);
  assert.equal(game.socialAuth.pageAllowed(s2), false);
  assert.equal((await game.socialAuth.complete(s2, "gina")).ok, false);
  await app.send({ type: "SOCIAL_SIGN_IN_START", link: true });
  assert.equal(app.ws.last("ERROR").reason, "NOT_SIGNED_IN");
  const off = createGameServer({ store: new MemoryStore(), rateLimits: false, autoTournaments: false });
  const ws = new FakeSocket();
  const conn = off.connect(ws, "x");
  await conn.message(JSON.stringify({ type: "HELLO" }));
  assert.deepEqual(ws.last("WELCOME").social_sign_in, []);
  await conn.message(JSON.stringify({ type: "SOCIAL_SIGN_IN_START" }));
  assert.equal(ws.last("ERROR").reason, "SOCIAL_NOT_CONFIGURED");
});

test("HTTP: sign-in page embeds the config safely; complete and cancel endpoints work", async () => {
  const http = require("node:http");
  const { createHttpHandler } = require("../src/index");
  const { game, client } = setup({ gina: claimsFor() });
  const app = await client("G");
  const state = await start(app);
  const server = http.createServer(createHttpHandler(game, ""));
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const base = "http://127.0.0.1:" + server.address().port;
  try {
    let res = await fetch(base + "/auth/start?state=" + state);
    assert.equal(res.status, 200);
    assert.match(res.headers.get("content-security-policy"), /frame-ancestors 'none'/);
    const page = await res.text();
    assert.match(page, /firebasejs\/13\.5\.0\/firebase-auth\.js/);
    const cfg = JSON.parse(/<script type="application\/json" id="cfg">([^<]*)<\/script>/.exec(page)[1]);
    assert.equal(cfg.state, state);
    assert.equal(cfg.firebase.projectId, PROJECT);
    assert.deepEqual(cfg.providers, ["google", "facebook", "phone"]);
    res = await fetch(base + "/auth/start?state=%3Cscript%3Ealert(1)%3C%2Fscript%3E");
    assert.equal(res.status, 400);
    assert.ok(!(await res.text()).includes("<script>alert"));
    res = await fetch(base + "/auth/complete", { method: "POST", body: JSON.stringify({ state, id_token: "gina" }) });
    assert.equal(res.status, 200);
    assert.equal((await res.json()).ok, true);
    assert.ok(app.ws.last("AUTH_OK"));
    res = await fetch(base + "/auth/start?state=" + state);
    assert.equal(res.status, 400, "used link no longer opens");
    const s2 = await start(app);
    res = await fetch(base + "/auth/cancel", { method: "POST", body: JSON.stringify({ state: s2 }) });
    assert.equal((await res.json()).ok, true);
  } finally {
    server.close();
  }
});
