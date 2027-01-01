"use strict";
// Deleting an account: every collection the server keeps must lose it, while the
// matches and cups it shared with others carry on.
const test = require("node:test");
const assert = require("node:assert/strict");
const { readAll } = require("../src/records");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}
const MIN = 60_000;
const google = (sub, email, name) => ({ sub, email, email_verified: true, name, firebase: { sign_in_provider: "google.com" } });

function setup(identities = null) {
  let now = Date.UTC(2027, 0, 1, 12, 0, 0);
  const store = new MemoryStore();
  const social = identities && {
    providers: ["google"], webConfig: { apiKey: "k", authDomain: "d", projectId: "p" },
    startUrl: (state) => "https://x/auth/start?state=" + state,
    verify: async (token) => { if (!identities[token]) throw Error("SIGN_IN_TOKEN_INVALID"); return identities[token]; },
  };
  const game = createGameServer({
    store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0,
    autoTournaments: false, rollDie: () => 6, checkinMs: 5 * MIN, social,
  });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  const signedIn = async (name) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.account_id = c.ws.last("AUTH_OK").account.account_id;
    c.session_token = c.ws.last("AUTH_OK").session_token;
    return c;
  };
  return { game, store, client, signedIn, advance: (ms) => { now += ms; game.tick(); }, now: () => now };
}
async function startMatch(a, b) {
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
  for (const c of [a, b]) await c.send({ type: "SET_READY", ready: true });
  await a.send({ type: "START_MATCH" });
  assert.ok(b.ws.last("MATCH_STARTED"), "the match started");
}
/** All the server saved: whole documents and single records. */
const everything = (store) => ({ ...store.data, ...Object.fromEntries(Object.entries(store.kinds || {}).map(([kind, items]) => ["records: " + kind, [...items]])) });
/** Nothing the server saved mentions any of these. */
function assertGone(store, words) {
  for (const [name, value] of Object.entries(everything(store))) {
    const text = JSON.stringify(value).toLowerCase();
    for (const w of words) assert.ok(!text.includes(w.toLowerCase()), `${w} is still in "${name}"`);
  }
}

test("deleting needs the right password and no match in progress", async () => {
  const { client, signedIn } = setup();
  const guest = await client("Guesty");
  await guest.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.equal(guest.ws.last("ERROR").reason, "NOT_SIGNED_IN");
  const zelda = await signedIn("Zelda");
  for (const password of [undefined, "", "wrong-password"]) {
    zelda.ws.inbox = [];
    await zelda.send({ type: "DELETE_ACCOUNT", password });
    assert.equal(zelda.ws.last("ERROR").reason, "WRONG_PASSWORD");
  }
  await startMatch(zelda, await signedIn("Bob"));
  await zelda.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.equal(zelda.ws.last("ERROR").reason, "DELETE_IN_MATCH");
  assert.equal(zelda.ws.last("ACCOUNT_DELETED"), null);
});

test("deleting removes the account from everything the server keeps; others keep their match", async () => {
  const { store, client, signedIn } = setup();
  const zelda = await signedIn("Zelda");
  const bob = await signedIn("Bob");
  await zelda.send({ type: "CLOUD_SAVE", save: { profile: { saved_at: 1, games_played: 3 } } });
  await startMatch(zelda, bob);
  await zelda.send({ type: "LEAVE_ROOM" });
  assert.ok(bob.ws.last("MATCH_COMPLETED"));
  assert.ok(JSON.stringify(everything(store)).includes(zelda.account_id));
  await zelda.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(zelda.ws.last("ACCOUNT_DELETED"));
  assertGone(store, [zelda.account_id, "zelda"]);
  await bob.send({ type: "MY_HISTORY" });
  const row = bob.ws.last("MY_HISTORY").matches[0];
  assert.deepEqual(row.players.map((p) => p.display_name).sort(), ["Bob", "Deleted player"]);
  // Same connection: a guest now, with none of the old matches, who can still play.
  await zelda.send({ type: "MY_HISTORY" });
  assert.deepEqual(zelda.ws.last("MY_HISTORY").matches, []);
  await zelda.send({ type: "CREATE_ROOM", player_count: 2 });
  assert.equal(zelda.ws.last("ROOM_CREATED").room.players[0].signed_in, false);
  // Old sign-ins no longer work, and the email is free for a new, empty account.
  const back = await client("Back", { session_token: zelda.session_token });
  assert.equal(back.ws.last("WELCOME").auth_error, "SESSION_EXPIRED");
  await back.send({ type: "LOGIN", email: "zelda@example.com", password: "password123" });
  assert.equal(back.ws.last("ERROR").reason, "INVALID_CREDENTIALS");
  await back.send({ type: "REGISTER", email: "zelda@example.com", password: "password123", display_name: "Zelda" });
  assert.notEqual(back.ws.last("AUTH_OK").account.account_id, zelda.account_id);
  assert.equal(back.ws.last("AUTH_OK").account.stats.games_played, 0);
});

test("a match they left that others still play does not record them when it ends", async () => {
  const { game, store, signedIn } = setup();
  const [zelda, bob, cat] = [await signedIn("Zelda"), await signedIn("Bob"), await signedIn("Cat")];
  await zelda.send({ type: "CREATE_ROOM", player_count: 3 });
  const code = zelda.ws.last("ROOM_CREATED").room.code;
  for (const c of [bob, cat]) await c.send({ type: "JOIN_ROOM", code });
  for (const c of [zelda, bob, cat]) await c.send({ type: "SET_READY", ready: true });
  await zelda.send({ type: "START_MATCH" });
  await zelda.send({ type: "LEAVE_ROOM" });
  assert.equal([...game._internals.rooms.values()][0].status, "PLAYING");
  await zelda.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(zelda.ws.last("ACCOUNT_DELETED"));
  await cat.send({ type: "LEAVE_ROOM" });
  assert.ok(bob.ws.last("MATCH_COMPLETED"));
  assertGone(store, [zelda.account_id, "zelda"]);
});

test("cups: leaves before the start, and loses by walkover once it has started", async () => {
  const { game, store, signedIn, advance } = setup();
  const [zelda, bob] = [await signedIn("Zelda"), await signedIn("Bob")];
  const open = game.admin.createTournament({ approval: true, name: "Later Cup", capacity: 4 });
  await zelda.send({ type: "TOURNAMENT_REGISTER", tournament_id: open.tournament_id });
  await zelda.send({ type: "CUP_MESSAGE_SEND", tournament_id: open.tournament_id, text: "let me in please" });
  const cup = game.admin.createTournament({ approval: false, name: "Cup", capacity: 4 });
  for (const c of [zelda, bob]) await c.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  game.admin.startTournament(cup.tournament_id);
  await zelda.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assertHas(store, zelda.account_id);
  await zelda.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(zelda.ws.last("ACCOUNT_DELETED"));
  assertGone(store, [zelda.account_id, "zelda", "let me in"]);
  assert.equal(game._internals.tournaments.get(open.tournament_id).requests.length, 0);
  await bob.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assert.equal(bob.ws.last("MATCH_STARTED"), null, "no match against someone who is gone");
  advance(6 * MIN);
  const t = game._internals.tournaments.get(cup.tournament_id);
  assert.equal(t.status, "COMPLETED");
  assert.equal(t.champion, bob.account_id);
});
function assertHas(store, word) { assert.ok(JSON.stringify(store.data.tournaments).includes(word)); }

test("Google accounts confirm by signing in again with the same Google account", async () => {
  const { game, store, client } = setup({ gina: google("uid-gina", "gina@gmail.com", "Gina"), other: google("uid-other", "other@gmail.com", "Other") });
  const app = await client("G");
  const begin = async (extra) => { await app.send({ type: "SOCIAL_SIGN_IN_START", ...extra }); return app.ws.last("SOCIAL_SIGN_IN_URL").state; };
  await app.send({ type: "SOCIAL_SIGN_IN_START", delete: true });
  assert.equal(app.ws.last("ERROR").reason, "NOT_SIGNED_IN");
  const first = await begin({});
  assert.equal(game.socialAuth.config(first).purpose, "sign_in");
  await game.socialAuth.complete(first, "gina");
  const accountId = app.ws.last("AUTH_OK").account.account_id;
  await app.send({ type: "DELETE_ACCOUNT", password: "" });
  assert.equal(app.ws.last("ERROR").reason, "DELETE_WITH_SOCIAL");
  const state = await begin({ delete: true });
  assert.equal(game.socialAuth.config(state).purpose, "delete");
  const wrong = await game.socialAuth.complete(state, "other");
  assert.deepEqual([wrong.ok, wrong.retry], [false, true]);
  assert.ok(game._internals.accounts.get(accountId), "another Google account deletes nothing");
  assert.equal(readAll(store, "accounts").length, 1, "and makes no new account");
  const done = await game.socialAuth.complete(state, "gina");
  assert.deepEqual([done.ok, done.deleted], [true, true]);
  assert.ok(app.ws.last("ACCOUNT_DELETED"));
  assertGone(store, [accountId, "gina", "uid-gina"]);
  assert.equal((await game.socialAuth.complete(state, "gina")).ok, false, "the link works once");
});

test("the app learns of the deletion after coming back from the browser on a new connection", async () => {
  const { game, client } = setup({ gina: google("uid-gina", "gina@gmail.com", "Gina") });
  const app = await client("G");
  await app.send({ type: "SOCIAL_SIGN_IN_START" });
  await game.socialAuth.complete(app.ws.last("SOCIAL_SIGN_IN_URL").state, "gina");
  await app.send({ type: "SOCIAL_SIGN_IN_START", delete: true });
  const { state, poll_secret } = app.ws.last("SOCIAL_SIGN_IN_URL");
  app.conn.close();
  assert.equal((await game.socialAuth.complete(state, "gina")).deleted, true);
  const back = await client("G", { session_token: app.ws.last("AUTH_OK").session_token });
  await back.send({ type: "SOCIAL_SIGN_IN_POLL", state, poll_secret });
  assert.ok(back.ws.last("ACCOUNT_DELETED"));
});
