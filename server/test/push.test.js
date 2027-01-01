"use strict";
// Invites on the phones of friends whose app is closed, and how they are sent to Firebase.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { readAll } = require("../src/records");
const { createGameServer } = require("../src/game_server");
const { createFcmSender, readServiceAccount } = require("../src/push");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  count(type) { return this.inbox.filter((m) => m.type === type).length; }
}
const phone = (name) => name + ":" + "x".repeat(40);

function setup({ on = true } = {}) {
  let now = Date.UTC(2027, 0, 1, 12);
  const sent = [];
  const answers = {};
  const store = new MemoryStore();
  const game = createGameServer({
    store, clock: () => now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, botFillMs: false,
    pushSend: on ? async (token, data) => { sent.push({ token, ...data }); return answers[token] || "sent"; } : null,
  });
  const signedIn = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name });
    c.player_id = ws.last("WELCOME").player_id;
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.account_id = ws.last("AUTH_OK").account.account_id;
    c.session_token = ws.last("AUTH_OK").session_token;
    c.error = async (msg) => { const n = ws.count("ERROR"); await c.send(msg); return ws.count("ERROR") > n ? ws.last("ERROR").reason : null; };
    c.friend = async () => { await c.send({ type: "FRIENDS" }); return ws.last("FRIENDS").friends[0]; };
    return c;
  };
  const friends = async () => {
    const [ann, bob] = [await signedIn("Ann"), await signedIn("Bob")];
    await ann.send({ type: "FRIEND_REQUEST", player_id: bob.player_id });
    await bob.send({ type: "FRIEND_ACCEPT", account_id: ann.account_id });
    return [ann, bob];
  };
  return { game, store, sent, answers, signedIn, friends, advance: (ms) => { now += ms; game.tick(); } };
}
const room = async (c) => { await c.send({ type: "CREATE_ROOM", player_count: 2 }); return c.ws.last("ROOM_CREATED").room.code; };

test("an invite reaches a friend whose app is closed", async () => {
  const { sent, friends, store } = setup();
  const [ann, bob] = await friends();
  const code = await room(ann);
  await bob.send({ type: "PUSH_ON", token: phone("bob") });
  assert.equal((await ann.friend()).on_phone, false, "online: the usual invite");
  bob.conn.close();
  assert.equal((await ann.friend()).on_phone, true);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), null);
  assert.deepEqual(sent, [{ token: phone("bob"), kind: "invite", from: "Ann", code, party: "0" }]);
  const answer = ann.ws.last("INVITE_SENT");
  assert.deepEqual([answer.display_name, answer.on_phone], ["Bob", true]);
  assert.ok(!JSON.stringify(ann.ws.inbox).includes(phone("bob")), "nobody else sees the phone's token");
  assert.ok(!JSON.stringify(bob.ws.last("AUTH_OK")).includes("phones"));
  assert.equal(readAll(store, "accounts").find((a) => a.id === bob.account_id).phones.length, 1, "kept over a restart");
});

test("not twice in a row, and not without end", async () => {
  const { sent, friends, advance } = setup();
  const [ann, bob] = await friends();
  await bob.send({ type: "PUSH_ON", token: phone("bob") });
  bob.conn.close();
  await room(ann);
  const ask = { type: "INVITE_PLAYER", account_id: bob.account_id };
  assert.equal(await ann.error(ask), null);
  assert.equal(await ann.error(ask), "INVITED_JUST_NOW");
  for (let i = 0; i < 9; i++) { advance(61_000); await ann.send(ask); }
  assert.equal(sent.length, 6, "six in an hour at most");
});

test("only friends, only while they want it", async () => {
  const { sent, friends, signedIn } = setup();
  const [ann, bob] = await friends();
  const eve = await signedIn("Eve");
  await bob.send({ type: "PUSH_ON", token: phone("bob") });
  bob.conn.close();
  await room(eve);
  assert.equal(await eve.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "PLAYER_OFFLINE", "a stranger");
  await room(ann);
  await eve.send({ type: "PUSH_OFF", token: phone("bob") });
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "PLAYER_OFFLINE", "turned off on that phone");
  assert.equal(sent.length, 0);
});

test("blocking and removing end it", async () => {
  const { sent, friends } = setup();
  const [ann, bob] = await friends();
  await bob.send({ type: "PUSH_ON", token: phone("bob") });
  await bob.send({ type: "BLOCK_PLAYER", account_id: ann.account_id });
  bob.conn.close();
  await room(ann);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "PLAYER_OFFLINE");
  assert.equal(sent.length, 0);
});

test("a phone belongs to the account signed in on it, until signing out", async () => {
  const { sent, friends, signedIn, store } = setup();
  const [ann, bob] = await friends();
  const phones = (c) => (readAll(store, "accounts").find((a) => a.id === c.account_id).phones || []).map((x) => x.token);
  await bob.send({ type: "PUSH_ON", token: phone("shared") });
  const cat = await signedIn("Cat");
  await cat.send({ type: "PUSH_ON", token: phone("shared") });
  assert.deepEqual([phones(bob), phones(cat)], [[], [phone("shared")]], "moved, not copied");
  await cat.send({ type: "LOGOUT", session_token: cat.session_token });
  assert.deepEqual(phones(cat), []);
  bob.conn.close();
  await room(ann);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "PLAYER_OFFLINE");
  assert.equal(sent.length, 0);
  assert.equal(await cat.error({ type: "PUSH_ON", token: phone("cat") }), "NOT_SIGNED_IN");
  assert.equal(await ann.error({ type: "PUSH_ON", token: "short" }), "INVALID_PHONE");
});

test("a connected phone gets both: the app decides what to show", async () => {
  const { sent, friends } = setup();
  const [ann, bob] = await friends();
  await room(ann);
  await ann.send({ type: "INVITE_PLAYER", player_id: bob.player_id });
  assert.equal(sent.length, 0, "Bob plays on a computer");
  await bob.send({ type: "PUSH_ON", token: phone("bob") });
  await ann.send({ type: "INVITE_PLAYER", player_id: bob.player_id });
  assert.deepEqual([bob.ws.count("INVITE"), sent.length], [2, 1]);
  await ann.send({ type: "INVITE_PLAYER", player_id: bob.player_id });
  assert.deepEqual([bob.ws.count("INVITE"), sent.length], [3, 1], "no second notification so soon");
});

test("phones that lost the app are forgotten, and failures are told", async () => {
  const { answers, friends, store, advance } = setup();
  const [ann, bob] = await friends();
  await bob.send({ type: "PUSH_ON", token: phone("old") });
  bob.conn.close();
  await room(ann);
  answers[phone("old")] = "failed";
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "INVITE_NOT_DELIVERED");
  answers[phone("old")] = "gone";
  advance(61_000);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "INVITE_NOT_DELIVERED");
  assert.deepEqual(readAll(store, "accounts").find((a) => a.id === bob.account_id).phones, []);
  assert.equal((await ann.friend()).on_phone, false);
});

test("without a service account everything works as before", async () => {
  const { game, friends } = setup({ on: false });
  const [ann, bob] = await friends();
  assert.equal(game.health().phone_invites, false);
  assert.equal(await bob.error({ type: "PUSH_ON", token: phone("bob") }), null);
  bob.conn.close();
  await room(ann);
  assert.equal((await ann.friend()).on_phone, false);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", account_id: bob.account_id }), "PLAYER_OFFLINE");
});

test("messages are signed for and sent to Firebase", async () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
  const key = { project_id: "p1", client_email: "a@p1.iam.gserviceaccount.com", private_key: privateKey.export({ type: "pkcs8", format: "pem" }) };
  assert.equal(readServiceAccount("nope"), null);
  assert.equal(readServiceAccount('{"projectId":"web config"}'), null);
  const serviceAccount = readServiceAccount(JSON.stringify(key));
  const calls = [];
  let reply = () => ({ ok: true, status: 200, json: async () => ({}) });
  let now = Date.now();
  const send = createFcmSender({
    serviceAccount, clock: () => now,
    fetchImpl: async (url, init) => {
      calls.push({ url, init });
      return url.includes("oauth2") ? { ok: true, status: 200, json: async () => ({ access_token: "tok", expires_in: 3600 }) } : reply();
    },
  });
  assert.equal(await send("phone1", { kind: "invite" }), "sent");
  assert.equal(await send("phone1", { kind: "invite" }), "sent");
  assert.deepEqual(calls.map((c) => new URL(c.url).host), ["oauth2.googleapis.com", "fcm.googleapis.com", "fcm.googleapis.com"], "signs in once");
  const [head, body, signature] = new URLSearchParams(calls[0].init.body).get("assertion").split(".");
  assert.ok(crypto.verify("sha256", Buffer.from(head + "." + body), publicKey, Buffer.from(signature, "base64url")), "signed with the key");
  assert.equal(JSON.parse(Buffer.from(body, "base64url")).iss, key.client_email);
  assert.equal(calls[1].url, "https://fcm.googleapis.com/v1/projects/p1/messages:send");
  assert.equal(calls[1].init.headers.Authorization, "Bearer tok");
  const message = JSON.parse(calls[1].init.body).message;
  assert.deepEqual([message.token, message.data.kind, message.android.priority, message.android.ttl], ["phone1", "invite", "HIGH", "600s"]);
  const log = console.error;
  console.error = () => {};
  try {
    const fail = (status, errorCode) => () => ({ ok: false, status, json: async () => ({ error: { details: [{ errorCode }] } }) });
    reply = fail(404, "UNREGISTERED");
    assert.equal(await send("phone1", {}), "gone");
    reply = fail(503, "UNAVAILABLE");
    assert.equal(await send("phone1", {}), "failed");
    reply = () => { throw Error("no network"); };
    assert.equal(await send("phone1", {}), "failed");
  } finally { console.error = log; }
  assert.equal(createFcmSender({ serviceAccount: null }), null);
});
