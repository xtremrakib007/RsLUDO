"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const T = require("../src/tournaments");
const rules = require("../src/rules");

/** Fake socket that records every message the server sends. */
class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  all(type) { return this.inbox.filter((m) => m.type === type); }
}

function setup(extra = {}) {
  let now = 1_000_000;
  const store = extra.store || new MemoryStore();
  const game = createGameServer({ store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, reconnectMs: 90_000, presenceDelayMs: 0, ...extra });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = {
      ws, conn,
      send: (msg) => conn.message(JSON.stringify(msg)),
      get id() { return ws.last("AUTH_OK")?.player_id || ws.last("WELCOME").player_id; },
    };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  return { game, store, client, advance: (ms) => { now += ms; game.tick(); }, now: () => now };
}

const actionId = () => require("node:crypto").randomBytes(8).toString("hex");

test("guest can register, sign out and sign back in; wrong password is rejected", async () => {
  const { client } = setup();
  const a = await client("Alice");
  await a.send({ type: "REGISTER", email: "Alice@Example.com", password: "correct horse", display_name: "Alice" });
  const auth = a.ws.last("AUTH_OK");
  assert.ok(auth, "registration signs in");
  assert.equal(auth.account.email, "alice@example.com");
  assert.equal(auth.account.display_name, "Alice");
  assert.match(auth.session_token, /^[a-f0-9]{64}$/);

  await a.send({ type: "REGISTER", email: "alice@example.com", password: "another pass" });
  assert.equal(a.ws.last("ERROR").reason, "EMAIL_IN_USE");

  await a.send({ type: "LOGOUT", session_token: auth.session_token });
  assert.ok(a.ws.last("LOGGED_OUT"));

  const b = await client("Someone");
  await b.send({ type: "LOGIN", email: "alice@example.com", password: "wrong password" });
  assert.equal(b.ws.last("ERROR").reason, "INVALID_CREDENTIALS");
  await b.send({ type: "LOGIN", email: "ALICE@example.com", password: "correct horse" });
  assert.equal(b.ws.last("AUTH_OK").account.display_name, "Alice");

  // The old token was revoked; the new one restores the account on a fresh connection.
  const stale = await client("X", { session_token: auth.session_token });
  assert.equal(stale.ws.last("WELCOME").auth_error, "SESSION_EXPIRED");
  assert.equal(stale.ws.last("WELCOME").account, null);
  const fresh = await client("X", { session_token: b.ws.last("AUTH_OK").session_token });
  assert.equal(fresh.ws.last("WELCOME").account.email, "alice@example.com");
  assert.equal(b.ws.last("SESSION_REPLACED").type, "SESSION_REPLACED", "older device is told it was replaced");
});

test("who signs out in a room no longer shows as signed in", async () => {
  const { client } = setup();
  const a = await client("Alice"), b = await client("Bob");
  await a.send({ type: "REGISTER", email: "alice@example.com", password: "correct horse", display_name: "Alice" });
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  const { room } = a.ws.last("ROOM_SNAPSHOT");
  await b.send({ type: "JOIN_ROOM", code: room.code });
  const shown = () => b.ws.last("ROOM_SNAPSHOT").room.players.find((p) => p.display_name === "Alice").signed_in;
  assert.equal(shown(), true);
  await a.send({ type: "LOGOUT", session_token: a.ws.last("AUTH_OK").session_token });
  await a.send({ type: "SET_READY", ready: true });
  await b.send({ type: "RESYNC_REQUEST" });
  await b.send({ type: "SET_READY", ready: false });
  assert.equal(shown(), false);
});

test("registration validates email and password", async () => {
  const { client } = setup();
  const a = await client("A");
  await a.send({ type: "REGISTER", email: "not-an-email", password: "longenough" });
  assert.equal(a.ws.last("ERROR").reason, "INVALID_EMAIL");
  await a.send({ type: "REGISTER", email: "a@b.co", password: "short" });
  assert.equal(a.ws.last("ERROR").reason, "WEAK_PASSWORD");
});

test("accounts and sessions survive a server restart", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const a = await first.client("Ann");
  await a.send({ type: "REGISTER", email: "ann@example.com", password: "password123" });
  const token = a.ws.last("AUTH_OK").session_token;
  const second = setup({ store });
  const again = await second.client("?", { session_token: token });
  assert.equal(again.ws.last("WELCOME").account.display_name, "Ann");
  const stored = JSON.stringify(store.data.accounts);
  assert.ok(!stored.includes("password123"), "password is never stored in plain text");
  assert.ok(!JSON.stringify(store.data.sessions).includes(token), "session tokens are stored hashed");
});

test("presence lists players you played with, with their status", async () => {
  const { game, client } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  game._internals.history().push({ match_id: "m0", completed_at: "2027-01-01T00:00:00Z", status: "COMPLETED", players: [a, b].map((c, i) => ({ player_id: c.id, account_id: null, display_name: "", place: i + 1 })) });
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "ONLINE_PLAYERS" });
  const presence = b.ws.last("PRESENCE");
  assert.equal(presence.online_count, 2);
  const alice = presence.players.find((p) => p.display_name === "Alice");
  assert.equal(alice.status, "in_room");
  a.conn.close();
  game.broadcastPresence();
  assert.equal(b.ws.last("PRESENCE").online_count, 1);
});

test("players can invite someone they played with into their room", async () => {
  const { game, client } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  game._internals.history().push({ match_id: "m0", completed_at: "2027-01-01T00:00:00Z", status: "COMPLETED", players: [a, b].map((c, i) => ({ player_id: c.id, account_id: null, display_name: "", place: i + 1 })) });
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await a.send({ type: "INVITE_PLAYER", player_id: b.id });
  const invite = b.ws.last("INVITE");
  assert.equal(invite.from_name, "Alice");
  await b.send({ type: "JOIN_ROOM", code: invite.room_code });
  const room = a.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(room.players.filter(Boolean).length, 2);
  await a.send({ type: "INVITE_PLAYER", player_id: b.id });
  assert.equal(a.ws.last("ERROR").reason, "ROOM_FULL");
});

test("private room: ready, start, play, rematch and leave", async () => {
  const { client } = setup({ rollDie: () => 6 });
  const a = await client("Alice");
  const b = await client("Bob");
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  const code = a.ws.last("ROOM_CREATED").room.code;
  await b.send({ type: "JOIN_ROOM", code });
  await a.send({ type: "START_MATCH" });
  assert.equal(a.ws.last("ERROR").reason, "PLAYERS_NOT_READY");
  await b.send({ type: "SET_READY", ready: true });
  await a.send({ type: "START_MATCH" });
  const started = b.ws.last("MATCH_STARTED");
  assert.equal(started.room.status, "PLAYING");
  assert.equal(started.room.turn_ms_left, 30_000);
  await b.send({ type: "ROLL_REQUEST", action_id: actionId() });
  assert.equal(b.ws.last("ERROR").reason, "NOT_YOUR_TURN");
  await b.send({ type: "RESYNC_REQUEST" });
  assert.equal(b.ws.last("RESYNC").room.status, "PLAYING", "resync works when it is not your turn");
  const id = actionId();
  await a.send({ type: "ROLL_REQUEST", action_id: id });
  assert.equal(a.ws.last("MATCH_EVENT").events[0].type, "ROLLED");
  await a.send({ type: "ROLL_REQUEST", action_id: id });
  assert.equal(a.ws.last("MATCH_EVENT").duplicate, true, "retried action is idempotent");
  // Bob leaves mid-match: he forfeits and Alice wins.
  await b.send({ type: "LEAVE_ROOM" });
  const done = a.ws.last("MATCH_COMPLETED");
  assert.ok(done, "match completes on forfeit");
  assert.equal(done.result.status, "forfeit");
  assert.equal(done.result.players.find((p) => p.display_name === "Alice").place, 1);
  assert.equal(done.result.final_state, undefined, "public result omits raw state");
  // Bob can immediately play again elsewhere; Alice can reopen her room.
  await b.send({ type: "CREATE_ROOM", player_count: 2 });
  assert.ok(b.ws.last("ROOM_CREATED"));
  await a.send({ type: "REMATCH" });
  const lobby = a.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(lobby.status, "LOBBY");
  assert.equal(lobby.players.filter(Boolean).length, 1);
});

test("quick match pairs two players and starts automatically", async () => {
  const { client } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCHMAKING_STATUS").status, "SEARCHING");
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.ok(a.ws.last("MATCH_STARTED"), "first player is told the match started");
  assert.ok(b.ws.last("MATCH_STARTED"), "second player is told the match started");
});

test("idle turns are played automatically, then the idle player forfeits", async () => {
  const { client, advance } = setup({ rollDie: () => 3, maxIdleTurns: 2 });
  const a = await client("Alice");
  const b = await client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(30_000);
  const auto = b.ws.last("MATCH_EVENT");
  assert.equal(auto.auto, true);
  assert.equal(auto.events[0].type, "ROLLED");
  // Rolls of 3 never leave base, so turns alternate; Alice idles on each of hers.
  for (let i = 0; i < 6 && !b.ws.last("MATCH_COMPLETED"); i++) advance(30_000);
  const done = b.ws.last("MATCH_COMPLETED");
  assert.ok(done, "idle players eventually forfeit so the match ends");
});

test("a disconnected player can reconnect within the grace period, else forfeits", async () => {
  const { client, advance } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const token = b.ws.last("WELCOME").reconnect_token;
  b.conn.close();
  advance(20_000);
  const back = await client("Bob", { reconnect_token: token });
  assert.equal(back.ws.last("RESYNC").room.status, "PLAYING", "reconnect restores the match");
  back.conn.close();
  advance(91_000);
  assert.ok(a.ws.last("MATCH_COMPLETED"), "absent player forfeits after the grace period");
});

test("forfeit rules: ranking and turn order", () => {
  const s = rules.freshState([0, 1, 2, 3]);
  const events = rules.forfeit(s, 0);
  assert.equal(events[0].type, "PLAYER_FORFEITED");
  assert.equal(rules.currentSeat(s), 1, "turn passes on when the current player forfeits");
  rules.forfeit(s, 2);
  const end = rules.forfeit(s, 3);
  assert.equal(end.at(-1).type, "GAME_OVER");
  assert.deepEqual(rules.ranking(s), [1, 3, 2, 0]);
});

test("tournament bracket handles byes and advances winners", () => {
  const t = T.createTournament({ name: "Cup", capacity: 8 }, 0);
  for (const name of ["a", "b", "c", "d", "e"]) T.register(t, { account_id: name, display_name: name.toUpperCase() }, 0);
  assert.throws(() => T.register(t, { account_id: "a", display_name: "A" }, 0), /ALREADY_REGISTERED/);
  let ready = T.start(t, 1, () => 0);
  assert.equal(t.rounds.length, 3);
  // 8 slots, 5 entrants: 3 byes. One real first-round match, and two bye winners already meet in round two.
  assert.deepEqual(ready.map((m) => m.round).sort(), [0, 1]);
  assert.ok(t.rounds[0].every((m) => m.players[0] || m.players[1]), "no bye-versus-bye match");
  const playAll = () => {
    while ((ready = T.pendingMatches(t)).length) for (const m of ready) T.recordResult(t, m.round, m.index, m.players[0], "completed", 2);
  };
  playAll();
  assert.equal(t.status, "COMPLETED");
  assert.ok(t.champion);
  assert.ok(t.runner_up && t.runner_up !== t.champion);
  assert.throws(() => T.recordResult(t, 2, 0, t.champion, "completed", 3), /TOURNAMENT_NOT_ACTIVE/, "results cannot be rewritten");
});

async function signedIn(client, name) {
  const c = await client(name);
  await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
  assert.ok(c.ws.last("AUTH_OK"), name + " signed in");
  return c;
}

test("tournament: sign-in required, starts when full, plays to a champion", async () => {
  const { client, game } = setup({ rollDie: () => 6 });
  const guest = await client("Guest");
  await guest.send({ type: "TOURNAMENT_LIST" });
  const cup = guest.ws.last("TOURNAMENT_LIST").tournaments.find((t) => t.auto && t.status === "REGISTRATION");
  assert.ok(cup, "an open Quick Cup is always listed");
  await guest.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(guest.ws.last("ERROR").reason, "ACCOUNT_REQUIRED");

  const names = ["Ann", "Ben", "Cat", "Dan"];
  const cs = [];
  for (const n of names) cs.push(await signedIn(client, n));
  for (const c of cs.slice(0, 3)) await c.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  await cs[0].send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(cs[0].ws.last("ERROR").reason, "ALREADY_REGISTERED");
  await cs[3].send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  for (const c of cs) assert.ok(c.ws.last("TOURNAMENT_CALL"), "every entrant is called to a first-round match");
  assert.equal(cs[0].ws.last("TOURNAMENT_UPDATE").tournament.status, "IN_PROGRESS");
  await cs[0].send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  await cs[0].send({ type: "CREATE_ROOM", player_count: 2 });
  assert.equal(cs[0].ws.last("ERROR").reason, "IN_TOURNAMENT", "a ready player cannot wander into casual rooms");
  for (const c of cs) await c.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  for (const c of cs) assert.ok(c.ws.last("MATCH_STARTED"), "every entrant is seated in a first-round match once both are ready");

  // In each match the player to move forfeits until one champion is left.
  const t = game._internals.tournaments.get(cup.tournament_id);
  for (let guard = 0; guard < 10 && t.status === "IN_PROGRESS"; guard++) {
    for (const c of cs) await c.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
    for (const match of t.rounds.flat().filter((m) => m.status === "PLAYING")) {
      const loser = cs.find((c) => c.ws.last("AUTH_OK").account.account_id === match.players[1]);
      await loser.send({ type: "FORFEIT" });
    }
  }
  assert.equal(t.status, "COMPLETED");
  const update = cs[0].ws.last("TOURNAMENT_UPDATE").tournament;
  assert.equal(update.status, "COMPLETED");
  assert.ok(update.champion_name);
  await cs[0].send({ type: "LEADERBOARD" });
  const board = cs[0].ws.last("LEADERBOARD").entries;
  assert.equal(board[0].display_name, update.champion_name);
  assert.equal(board[0].tournament_wins, 1);
  assert.ok(!JSON.stringify(board).includes("@"), "leaderboard never exposes emails");
  // A new Quick Cup opened for the next group.
  await cs[0].send({ type: "TOURNAMENT_LIST" });
  assert.ok(cs[0].ws.last("TOURNAMENT_LIST").tournaments.some((x) => x.auto && x.status === "REGISTRATION" && x.tournament_id !== cup.tournament_id));
});

test("scheduled admin tournament starts at its time or is cancelled", async () => {
  const { client, game, advance, now } = setup({ autoTournaments: false });
  const t1 = game.admin.createTournament({ name: "Evening Cup", capacity: 8, starts_at: now() + 60_000, approval: false });
  const t2 = game.admin.createTournament({ name: "Empty Cup", capacity: 4, starts_at: now() + 60_000 });
  const a = await signedIn(client, "Ann");
  const b = await signedIn(client, "Ben");
  const c = await signedIn(client, "Cat");
  for (const x of [a, b, c]) await x.send({ type: "TOURNAMENT_REGISTER", tournament_id: t1.tournament_id });
  await c.send({ type: "TOURNAMENT_WITHDRAW", tournament_id: t1.tournament_id });
  advance(61_000);
  const internal = game._internals.tournaments;
  assert.equal(internal.get(t1.tournament_id).status, "IN_PROGRESS");
  assert.equal(internal.get(t2.tournament_id).status, "CANCELLED");
  for (const x of [a, b]) await x.send({ type: "TOURNAMENT_READY", tournament_id: t1.tournament_id });
  assert.ok(a.ws.last("MATCH_STARTED") && b.ws.last("MATCH_STARTED"));
  assert.equal(c.ws.last("MATCH_STARTED"), null);
});

test("history is stored and visible to the player; guest history moves to a new account", async () => {
  const { client } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "FORFEIT" });
  await a.send({ type: "MY_HISTORY" });
  const rows = a.ws.last("MY_HISTORY").matches;
  assert.equal(rows.length, 1);
  assert.equal(rows[0].won, true);
  await a.send({ type: "REGISTER", email: "alice@example.com", password: "password123" });
  assert.equal(a.ws.last("AUTH_OK").account.stats.wins, 1, "guest win counts toward the new account");
});

test("admin HTTP API requires the admin key", async () => {
  const http = require("node:http");
  const { createHttpHandler } = require("../src/index");
  const { game } = setup({ autoTournaments: false });
  const key = "k".repeat(32);
  const server = http.createServer(createHttpHandler(game, key));
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const base = "http://127.0.0.1:" + server.address().port;
  try {
    let res = await fetch(base + "/admin/tournaments", { method: "POST", body: "{}" });
    assert.equal(res.status, 401);
    res = await fetch(base + "/admin/tournaments", { method: "POST", headers: { authorization: "Bearer " + key }, body: JSON.stringify({ name: "Weekend Cup", capacity: 8 }) });
    assert.equal(res.status, 201);
    const created = (await res.json()).tournament;
    assert.equal(created.name, "Weekend Cup");
    res = await fetch(base + "/admin/tournaments/" + created.tournament_id + "/cancel", { method: "POST", headers: { authorization: "Bearer " + key }, body: "{}" });
    assert.equal((await res.json()).tournament.status, "CANCELLED");
    res = await fetch(base + "/health");
    assert.equal((await res.json()).ok, true);
  } finally {
    server.close();
  }
});

test("tournament matches continue after a server restart", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const a = await signedIn(first.client, "Ann");
  const b = await signedIn(first.client, "Ben");
  await a.send({ type: "TOURNAMENT_LIST" });
  const cup = a.ws.last("TOURNAMENT_LIST").tournaments[0];
  const t = first.game._internals.tournaments.get(cup.tournament_id);
  await a.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  await b.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  first.game.admin.startTournament(cup.tournament_id);
  await a.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  await b.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assert.equal(t.rounds[0][0].status, "PLAYING");
  const tokenA = a.ws.last("AUTH_OK").session_token;
  const second = setup({ store });
  const again = await second.client("?", { session_token: tokenA });
  assert.equal(again.ws.last("RESYNC").room.status, "PLAYING", "player is placed back into the restarted match");
  assert.equal(again.ws.last("RESYNC").room.tournament_name, cup.name);
  assert.equal(again.ws.last("RESYNC").room.match_id, t.rounds[0][0].match_id, "the same match continues");
});

test("casual matches and lobbies survive a server restart", async () => {
  const store = new MemoryStore();
  const first = setup({ store, rollDie: () => 6 });
  const a = await first.client("Alice");
  const b = await first.client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
  const before = a.ws.last("MATCH_EVENT").room;
  assert.equal(before.state.sequence, 1);
  const c = await first.client("Cara");
  await c.send({ type: "CREATE_ROOM", player_count: 4 });
  const lobbyCode = c.ws.last("ROOM_CREATED").room.code;
  first.advance(1000); // the regular tick saves the live state
  const tokenA = a.ws.last("WELCOME").reconnect_token;
  const tokenB = b.ws.last("WELCOME").reconnect_token;
  const tokenC = c.ws.last("WELCOME").reconnect_token;

  const second = setup({ store, rollDie: () => 2 });
  const a2 = await second.client("Alice", { reconnect_token: tokenA });
  assert.equal(a2.ws.last("WELCOME").player_id, before.players[0].player_id, "same player identity after restart");
  const resync = a2.ws.last("RESYNC").room;
  assert.equal(resync.status, "PLAYING");
  assert.equal(resync.match_id, before.match_id);
  assert.deepEqual(resync.state.progress, before.state.progress, "board position is kept");
  assert.equal(resync.turn_ms_left, 30_000, "the turn timer starts fresh after a restart");
  // Alice rolled a six and has a pawn to move: the match carries on.
  await a2.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: 0 });
  assert.equal(a2.ws.last("MATCH_EVENT").sequence, 2);
  const b2 = await second.client("Bob", { reconnect_token: tokenB });
  assert.equal(b2.ws.last("RESYNC").room.state.sequence, 2);
  // The lobby is still there and can be joined by code.
  const c2 = await second.client("Cara", { reconnect_token: tokenC });
  assert.equal(c2.ws.last("RESYNC").room.code, lobbyCode);
  const d = await second.client("Dan");
  await d.send({ type: "JOIN_ROOM", code: lobbyCode });
  assert.equal(d.ws.last("ROOM_JOINED")?.room.code ?? d.ws.last("ROOM_SNAPSHOT").room.code, lobbyCode);
  // A player who never comes back still forfeits after the grace period.
  b2.conn.close();
  second.advance(91_000);
  assert.ok(a2.ws.last("MATCH_COMPLETED"), "match ends when the other player stays away");
});

test("restored guest sessions do not accept a wrong reconnect token", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const a = await first.client("Alice");
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  first.advance(1000);
  const saved = JSON.stringify([...store.loadItems("session"), ...store.loadItems("room")]);
  assert.ok(saved.includes(a.ws.last("WELCOME").player_id), "the session is saved");
  assert.ok(!saved.includes(a.ws.last("WELCOME").reconnect_token), "raw reconnect tokens are not written to disk");
  const second = setup({ store });
  const x = await second.client("Mallory", { reconnect_token: "f".repeat(64) });
  assert.notEqual(x.ws.last("WELCOME").player_id, a.ws.last("WELCOME").player_id);
  assert.equal(x.ws.last("RESYNC"), null);
});

test("cloud save keeps a signed-in player's offline game and stats", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const guest = await first.client("Guest");
  await guest.send({ type: "CLOUD_SAVE", save: { match: { mode: "classic" } } });
  assert.equal(guest.ws.last("ERROR").reason, "NOT_SIGNED_IN");
  const a = await signedIn(first.client, "Ann");
  await a.send({ type: "CLOUD_LOAD" });
  assert.equal(a.ws.last("CLOUD_DATA").save, null);
  const match = { mode_id: "classic", saved_at: 100, state: { turn_index: 1 } };
  await a.send({ type: "CLOUD_SAVE", save: { match, profile: { games_played: 3 } } });
  assert.deepEqual(a.ws.last("CLOUD_SAVED").slots, ["profile", "match"]);
  await a.send({ type: "CLOUD_SAVE", save: { profile: { games_played: 4 } } });
  await a.send({ type: "CLOUD_SAVE", save: [] });
  assert.equal(a.ws.last("ERROR").reason, "INVALID_SAVE");
  await a.send({ type: "CLOUD_SAVE", save: { match: { blob: "x".repeat(13_000) } } });
  assert.equal(a.ws.last("ERROR").reason, "SAVE_TOO_LARGE");

  const token = a.ws.last("AUTH_OK").session_token;
  const second = setup({ store });
  const again = await second.client("?", { session_token: token });
  await again.send({ type: "CLOUD_LOAD" });
  const save = again.ws.last("CLOUD_DATA").save;
  assert.deepEqual(save.match, match, "unfinished game survives a restart");
  assert.equal(save.profile.games_played, 4);
  await again.send({ type: "CLOUD_SAVE", save: { match: null } });
  await again.send({ type: "CLOUD_LOAD" });
  assert.equal(again.ws.last("CLOUD_DATA").save.match, undefined, "finished game is cleared");
  // Another account sees nothing of it.
  const other = await signedIn(second.client, "Ben");
  await other.send({ type: "CLOUD_LOAD" });
  assert.equal(other.ws.last("CLOUD_DATA").save, null);
});

test("a 3-player room seats Red, Green and Yellow and then is full", async () => {
  const { client } = setup();
  const a = await client("Alice");
  const b = await client("Bob");
  const c = await client("Cara");
  const d = await client("Dev");
  await a.send({ type: "CREATE_ROOM", player_count: 3 });
  const code = a.ws.last("ROOM_CREATED").room.code;
  await b.send({ type: "JOIN_ROOM", code });
  await c.send({ type: "JOIN_ROOM", code });
  const room = a.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(room.player_count, 3);
  assert.deepEqual(room.players.filter(Boolean).map((p) => p.seat).sort(), [0, 1, 2]);
  await d.send({ type: "JOIN_ROOM", code });
  assert.ok(d.ws.last("ERROR"), "a fourth player cannot join");
});

/** Plays a started match to its end through the protocol: whoever's turn it is rolls, then moves its first legal pawn. */
async function playToEnd(clients, maxSteps = 20_000, stopWhen = () => false) {
  const bySeat = new Map();
  for (const c of clients) bySeat.set(c.ws.last("MATCH_STARTED").room.players.find((p) => p && p.player_id === c.id).seat, c);
  let room = (clients[0].ws.last("MATCH_EVENT") || clients[0].ws.last("MATCH_STARTED")).room;
  for (let step = 0; step < maxSteps && room.status === "PLAYING" && !stopWhen(room); step++) {
    const s = room.state;
    const c = bySeat.get(s.seats[s.turn_index]);
    if (s.phase === 0) {
      await c.send({ type: "ROLL_REQUEST", action_id: actionId() });
    } else {
      const pawn = rules.legalMoves(s, s.last_roll)[0].pawn;
      await c.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: pawn });
    }
    const err = c.ws.last("ERROR");
    assert.equal(err, null, "no request is refused: " + JSON.stringify(err));
    const done = c.ws.last("MATCH_COMPLETED");
    room = done ? done.room : c.ws.last("MATCH_EVENT").room;
  }
  return room;
}

for (const count of [2, 4]) {
  test(`a ${count}-player quick match plays to a natural finish with every place decided`, async () => {
    let seed = 7;
    const { client } = setup({ rollDie: () => { seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + (seed % 6); } });
    const names = ["Alice", "Bob", "Cara", "Dev"].slice(0, count);
    const clients = [];
    for (const n of names) clients.push(await client(n));
    for (const c of clients) await c.send({ type: "QUICK_MATCH", player_count: count });
    for (const c of clients) assert.ok(c.ws.last("MATCH_STARTED"), c.ws.last("WELCOME").player_id + " was told the match started");
    const room = await playToEnd(clients);
    assert.equal(room.status, "COMPLETED");
    for (const c of clients) {
      const done = c.ws.last("MATCH_COMPLETED");
      assert.ok(done, "every player gets the result");
      assert.equal(done.result.status, "completed");
      assert.deepEqual(done.result.players.map((p) => p.place).sort(), names.map((_, i) => i + 1), "every place is decided");
    }
    await clients[0].send({ type: "MY_HISTORY" });
    assert.equal(clients[0].ws.last("MY_HISTORY").matches.length, 1, "the match is in the player's history");
  });
}

test("random search never pairs you with a player who left, and frees their seat", async () => {
  // Bots would fill Alice's search at 20 seconds; this test is about the ghost's seat.
  const { client, advance } = setup({ botFillMs: 60_000 });
  const ghost = await client("Ghost");
  await ghost.send({ type: "QUICK_MATCH", player_count: 2 });
  ghost.conn.close();
  const a = await client("Alice");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCHMAKING_STATUS").status, "SEARCHING", "no match with the player who left");
  assert.equal(a.ws.last("MATCHMAKING_STATUS").room.quick, true);
  advance(21_000);
  const b = await client("Bob");
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const started = b.ws.last("MATCH_STARTED");
  assert.ok(started, "Bob joins Alice's search and the match starts");
  assert.deepEqual(started.room.players.map((p) => p.display_name).sort(), ["Alice", "Bob"]);
  assert.equal(ghost.ws.last("MATCH_STARTED"), null);
});

test("a player who drops out of a search briefly keeps their place", async () => {
  const { client, advance } = setup();
  const a = await client("Alice");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  const token = a.ws.last("WELCOME").reconnect_token;
  a.conn.close();
  advance(5_000);
  const back = await client("Alice", { reconnect_token: token });
  assert.equal(back.ws.last("WELCOME").in_room, true, "still searching after a short drop");
  assert.equal(back.ws.last("RESYNC").room.status, "LOBBY");
  const b = await client("Bob");
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.ok(back.ws.last("MATCH_STARTED"), "the match starts with the returning player");
});

test("friends' rooms keep an offline player's seat for a while, then free it", async () => {
  const { client, advance } = setup();
  const host = await client("Host");
  await host.send({ type: "CREATE_ROOM", player_count: 2 });
  const code = host.ws.last("ROOM_CREATED").room.code;
  const friend = await client("Friend");
  await friend.send({ type: "JOIN_ROOM", code });
  const token = friend.ws.last("WELCOME").reconnect_token;
  friend.conn.close();
  advance(60_000);
  assert.equal(host.ws.last("ROOM_SNAPSHOT").room.players.filter(Boolean).length, 2, "seat kept for a minute");
  advance(5 * 60_000);
  assert.equal(host.ws.last("ROOM_SNAPSHOT").room.players.filter(Boolean).length, 1, "seat freed after five minutes");
  const back = await client("Friend", { reconnect_token: token });
  assert.equal(back.ws.last("WELCOME").in_room, false, "the app is told it no longer has a room");
  await back.send({ type: "JOIN_ROOM", code });
  assert.equal(host.ws.last("ROOM_SNAPSHOT").room.players.filter(Boolean).length, 2, "the friend can join again with the code");
});

test("keep-alive pings are answered", async () => {
  const { client } = setup();
  const a = await client("Alice");
  await a.send({ type: "PING", t: 5 });
  assert.equal(a.ws.last("PONG").t, 5);
});

test("players who share one internet address are limited separately", async () => {
  const { client } = setup({ rateLimits: true });
  const players = [];
  for (let i = 0; i < 10; i++) players.push(await client("P" + i));
  for (const p of players) {
    for (let i = 0; i < 3; i++) await p.send({ type: "QUICK_MATCH", player_count: 4 });
    await p.send({ type: "LEAVE_ROOM" });
  }
  for (const p of players) assert.equal(p.ws.all("ERROR").filter((e) => e.reason === "RATE_LIMITED").length, 0, "nobody is rate limited");
});

// --- Turn timers and no pausing -------------------------------------------

/** Starts a 2-player quick match; returns both clients and the client whose turn it is first. */
async function startTimedMatch(extra = {}) {
  const ctx = setup({ rollTimeoutMs: 10_000, moveTimeoutMs: 15_000, ...extra });
  const a = await ctx.client("Alice");
  const b = await ctx.client("Bob");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const room = a.ws.last("MATCH_STARTED").room;
  const firstId = room.players.find((p) => p && p.seat === room.state.seats[room.state.turn_index]).player_id;
  const first = a.id === firstId ? a : b;
  const other = first === a ? b : a;
  return { ...ctx, a, b, first, other, room };
}

test("the roll timer rolls for a player who does not roll in time", async () => {
  const { advance, first, other, room } = await startTimedMatch({ rollDie: () => 3 });
  assert.equal(room.turn_timeout_ms, 10_000, "10 seconds to roll");
  assert.equal(room.roll_timeout_ms, 10_000);
  assert.equal(room.move_timeout_ms, 15_000);
  assert.equal(room.turn_ms_left, 10_000);
  const before = other.ws.all("MATCH_EVENT").length;
  advance(9_000);
  assert.equal(other.ws.all("MATCH_EVENT").length, before, "nothing happens before the time is up");
  advance(1_000);
  const auto = other.ws.last("MATCH_EVENT");
  assert.equal(auto.auto, true);
  assert.equal(auto.auto_step, "roll");
  assert.equal(auto.auto_seat, room.state.seats[room.state.turn_index]);
  assert.equal(auto.events[0].type, "ROLLED");
  assert.equal(auto.room.state.turn_index, 1, "a 3 cannot leave base, so the turn passed on");
  assert.equal(first.ws.last("MATCH_EVENT").sequence, auto.sequence, "both players see the automatic roll");
});

test("the move timer moves a pawn for a player who rolled but did not move", async () => {
  const { advance, first, other } = await startTimedMatch({ rollDie: () => 6 });
  await first.send({ type: "ROLL_REQUEST", action_id: actionId() });
  const rolled = other.ws.last("MATCH_EVENT");
  assert.equal(rolled.room.state.phase, 1, "waiting for a pawn to be picked");
  assert.equal(rolled.room.turn_timeout_ms, 15_000, "15 seconds to move");
  assert.equal(rolled.room.turn_ms_left, 15_000);
  advance(14_000);
  assert.equal(other.ws.last("MATCH_EVENT").sequence, rolled.sequence, "no move before the time is up");
  advance(1_000);
  const moved = other.ws.last("MATCH_EVENT");
  assert.equal(moved.auto, true);
  assert.equal(moved.auto_step, "move");
  assert.equal(moved.events[0].type, "PAWN_MOVED");
  assert.equal(moved.events[0].from, -1, "the six brings a pawn out of base");
  assert.equal(moved.room.state.phase, 0, "a six earns another roll");
  assert.equal(moved.room.turn_timeout_ms, 10_000, "the roll timer starts again");
});

test("acting in time resets the countdown for the next step", async () => {
  const { advance, first, other } = await startTimedMatch({ rollDie: () => 6 });
  advance(8_000);
  await first.send({ type: "ROLL_REQUEST", action_id: actionId() });
  advance(8_000);
  const rolled = other.ws.last("MATCH_EVENT");
  assert.ok(!rolled.auto, "the manual roll was not replaced by an automatic one");
  advance(6_000);
  assert.equal(other.ws.last("MATCH_EVENT").sequence, rolled.sequence, "the move timer counts its own 15 seconds");
  advance(1_000);
  assert.equal(other.ws.last("MATCH_EVENT").auto_step, "move");
});

test("the countdown waits for the apps to show the last action", async () => {
  const { first, other, room } = await startTimedMatch({ rollDie: () => 6, animationGrace: true });
  assert.ok(room.turn_ms_left > room.turn_timeout_ms, "extra time to open the board");
  await first.send({ type: "ROLL_REQUEST", action_id: actionId() });
  const rolled = other.ws.last("MATCH_EVENT").room;
  assert.equal(rolled.turn_timeout_ms, 15_000);
  assert.equal(rolled.turn_ms_left, 15_000 + 1400, "the dice animation does not eat into the move timer");
});

test("online matches cannot be paused, not even by disconnecting", async () => {
  const { advance, first, other } = await startTimedMatch({ rollDie: () => 3 });
  await first.send({ type: "PAUSE" });
  assert.equal(first.ws.last("ERROR").reason, "UNKNOWN_COMMAND", "there is no pause command");
  first.conn.close();
  advance(10_000);
  const auto = other.ws.last("MATCH_EVENT");
  assert.equal(auto.auto, true, "the clock keeps running while the player is away");
  assert.equal(auto.events[0].type, "ROLLED");
});

test("only missed rolls count toward an idle forfeit, not timed-out moves", async () => {
  let n = 0;
  const { advance, first, other } = await startTimedMatch({ rollDie: () => (n++ % 2 === 0 ? 6 : 2), maxIdleTurns: 1 });
  const seatOf = (c) => c.ws.last("MATCH_STARTED").room.players.find((p) => p && p.player_id === c.id).seat;
  const firstSeat = seatOf(first);
  let timedOutMoves = 0;
  // The first player always rolls in time but never picks a pawn; the other plays normally.
  for (let i = 0; i < 40 && timedOutMoves < 4; i++) {
    const room = other.ws.last("MATCH_EVENT")?.room || other.ws.last("MATCH_STARTED").room;
    if (room.status !== "PLAYING") break;
    const s = room.state;
    const seat = s.seats[s.turn_index];
    const c = seat === firstSeat ? first : other;
    if (s.phase === 0) await c.send({ type: "ROLL_REQUEST", action_id: actionId() });
    else if (c === other) await c.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: rules.legalMoves(s, s.last_roll)[0].pawn });
    else { advance(15_000); timedOutMoves++; }
  }
  assert.equal(timedOutMoves, 4, "the first player let the move timer run out several times");
  const latest = other.ws.last("MATCH_EVENT").room;
  assert.equal(latest.status, "PLAYING");
  assert.ok(!latest.state.forfeited.includes(firstSeat), "a player who keeps rolling is not removed");
});

test("auto-move prefers a capture, then home, then leaving base, then a safe square, then the furthest pawn", () => {
  const at = (progress, roll) => {
    const s = rules.freshState([0, 2]);
    s.progress[0] = progress;
    s.phase = 1; s.last_roll = roll;
    return s;
  };
  // Capture: seat 0 pawn 1 at 4 moves 1 to track 5, where seat 2's pawn sits (seat 2 progress 31 = track 5).
  let s = at([20, 4, -1, -1], 1);
  s.progress[2] = [31, -1, -1, -1];
  assert.equal(rules.autoMovePawn(s), 1, "capture beats the furthest pawn");
  s = at([10, 53, -1, -1], 3);
  assert.equal(rules.autoMovePawn(s), 1, "bringing a pawn home");
  s = at([30, -1, -1, -1], 6);
  assert.equal(rules.autoMovePawn(s), 1, "a six brings a pawn out of base");
  s = at([20, 6, -1, -1], 2);
  assert.equal(rules.autoMovePawn(s), 1, "landing on a safe square (track 8)");
  s = at([20, 10, -1, -1], 2);
  assert.equal(rules.autoMovePawn(s), 0, "otherwise the furthest pawn");
  const copy = JSON.stringify(s);
  rules.autoMovePawn(s);
  assert.equal(JSON.stringify(s), copy, "choosing a pawn does not change the match");
});

test("the match goes on after 1st place; the winner can leave and keeps 1st", async () => {
  let seed = 11;
  const { client } = setup({ rollDie: () => { seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + (seed % 6); } });
  const clients = [];
  for (const n of ["Alice", "Bob", "Cara"]) clients.push(await client(n));
  for (const c of clients) await c.send({ type: "QUICK_MATCH", player_count: 3 });
  let room = await playToEnd(clients, 20_000, (r) => r.state.finish_order.length >= 1);
  assert.equal(room.status, "PLAYING", "first place does not end a 3-player match");
  const firstSeat = room.state.finish_order[0];
  assert.notEqual(room.state.seats[room.state.turn_index], firstSeat, "the finished player's turn is skipped");
  const seatOf = (c) => c.ws.last("MATCH_STARTED").room.players.find((p) => p && p.player_id === c.id).seat;
  const winner = clients.find((c) => seatOf(c) === firstSeat);
  const rest = clients.filter((c) => c !== winner);

  await winner.send({ type: "FORFEIT" });
  assert.equal(winner.ws.last("ERROR"), null, "leaving after finishing is accepted");
  assert.ok(winner.ws.last("LEFT_ROOM"), "the winner is out of the room");
  assert.ok(!rest[0].ws.all("MATCH_EVENT").some((m) => m.events.some((e) => e.type === "PLAYER_FORFEITED")), "leaving after finishing is not a forfeit");

  room = await playToEnd(rest);
  assert.equal(room.status, "COMPLETED");
  const result = rest[0].ws.last("MATCH_COMPLETED").result;
  assert.equal(result.status, "completed");
  const winnerRow = result.players.find((p) => p.seat === firstSeat);
  assert.equal(winnerRow.place, 1, "the player who left after finishing keeps 1st");
  assert.equal(winnerRow.forfeited, false);
  assert.deepEqual(result.players.map((p) => p.place).sort(), [1, 2, 3], "2nd and 3rd are decided too");
  assert.equal(result.ranking.length, 3);
});

test("rules: 4 players play on until 1st, 2nd and 3rd are decided; 2 players end at the winner", () => {
  const finishSeat = (s, seat) => {
    while (rules.currentSeat(s) !== seat) { s.turn_index = (s.turn_index + 1) % s.seats.length; }
    s.progress[seat] = [56, 56, 56, 55];
    s.phase = 0;
    rules.applyRoll(s, 1);
    return rules.applyMove(s, 3);
  };
  const s = rules.freshState([0, 1, 2, 3]);
  let events = finishSeat(s, 2);
  assert.deepEqual(events.filter((e) => e.type === "PLAYER_FINISHED").map((e) => e.place), [1]);
  assert.ok(!events.some((e) => e.type === "GAME_OVER"), "1st place does not end the match");
  assert.equal(rules.currentSeat(s), 3, "turn passes to the next player still racing");
  events = finishSeat(s, 0);
  assert.equal(events.find((e) => e.type === "PLAYER_FINISHED").place, 2);
  assert.ok(!events.some((e) => e.type === "GAME_OVER"), "2nd place does not end the match");
  assert.equal(rules.currentSeat(s), 1, "finished players are skipped");
  events = finishSeat(s, 3);
  assert.equal(events.find((e) => e.type === "PLAYER_FINISHED").place, 3);
  const over = events.find((e) => e.type === "GAME_OVER");
  assert.ok(over, "the match ends once 3rd place is decided");
  assert.deepEqual(over.ranking, [2, 0, 3, 1], "last player left is 4th");

  const two = rules.freshState([0, 2]);
  events = finishSeat(two, 2);
  assert.deepEqual(events.find((e) => e.type === "GAME_OVER").ranking, [2, 0], "2 players: the first finisher ends it");
});

test("health names the deployed build", async () => {
  const { createRoutes } = require("../src/http_routes");
  const { game } = setup({ autoTournaments: false });
  const route = createRoutes(game, { build: "abc1234" });
  const out = await route({ method: "GET", url: new URL("http://x/health"), ip: "1.2.3.4" });
  const body = JSON.parse(out.body);
  assert.equal(body.ok, true);
  assert.equal(body.build, "abc1234");
  const plain = JSON.parse((await createRoutes(game, {})({ method: "GET", url: new URL("http://x/health"), ip: "1.2.3.4" })).body);
  assert.equal(plain.build, null);
});

// --- Rejoin after a dropped connection ---------------------------------------

test("rejoin: an offline player's turns play quickly, never count as idle, and the seat is kept", async () => {
  const { advance, first, other, client } = await startTimedMatch({ rollDie: () => 3, maxIdleTurns: 1, awayTurnMs: 3_000 });
  const token = first.ws.last("WELCOME").reconnect_token;
  first.conn.close();
  const seen = other.ws.last("ROOM_SNAPSHOT").room.players.find((p) => p && p.player_id === first.id);
  assert.equal(seen.connected, false, "the others see the player is offline");
  assert.equal(seen.away_ms_left, 90_000, "and how long the seat is kept");
  advance(3_000);
  const auto = other.ws.last("MATCH_EVENT");
  assert.equal(auto.auto, true, "the offline player's turn plays after a short wait, not the full timer");
  // Rolls of 3 never leave base, so turns alternate. Many missed turns while offline.
  for (let i = 0; i < 6; i++) {
    const s = other.ws.last("MATCH_EVENT").room.state;
    if (s.seats[s.turn_index] !== auto.auto_seat) await other.send({ type: "ROLL_REQUEST", action_id: actionId() });
    advance(3_000);
  }
  const room = other.ws.last("MATCH_EVENT").room;
  assert.equal(room.status, "PLAYING", "missed turns while offline do not forfeit the seat");
  assert.ok(room.players.find((p) => p.player_id === first.id).away_ms_left < 90_000, "the countdown runs");
  const back = await client("Alice", { reconnect_token: token });
  assert.equal(back.ws.last("RESYNC").room.status, "PLAYING", "the player is back in the same match");
  assert.equal(back.ws.last("RESYNC").room.players.find((p) => p.player_id === first.id).connected, true);
});

test("rejoin: back on your own turn you get the full timer again", async () => {
  const { advance, first, other, client } = await startTimedMatch({ rollDie: () => 3, awayTurnMs: 3_000 });
  const token = first.ws.last("WELCOME").reconnect_token;
  first.conn.close();
  const before = other.ws.all("MATCH_EVENT").length;
  advance(1_000);
  const back = await client("Alice", { reconnect_token: token });
  assert.equal(back.ws.last("RESYNC").room.turn_ms_left, 10_000, "a fresh 10 seconds to roll");
  advance(5_000);
  assert.equal(other.ws.all("MATCH_EVENT").length, before, "no automatic roll while they are back in time");
  await back.send({ type: "ROLL_REQUEST", action_id: actionId() });
  assert.ok(!other.ws.last("MATCH_EVENT").auto, "they rolled themselves");
});

test("rejoin: an app that stops sending keep-alives counts as offline; one that never sent any does not", async () => {
  const { advance, first, other } = await startTimedMatch({ rollDie: () => 3, silenceMs: 40_000 });
  await first.send({ type: "PING" });
  await other.send({ type: "ROLL_REQUEST", action_id: actionId() }); // not their turn: ignored
  advance(39_000);
  const player = (c) => (other.ws.last("ROOM_SNAPSHOT") || other.ws.last("MATCH_EVENT")).room.players.find((p) => p.player_id === c.id);
  advance(2_000);
  assert.equal(player(first).connected, false, "silent for 40 seconds after keep-alives: offline");
  assert.equal(first.ws.readyState, 3, "the dead socket is closed");
  assert.equal(player(other).connected, true, "a client that never pings is not judged by silence");
});

test("one step email sign-in: creates the account the first time, signs in after", async () => {
  const { client } = setup();
  const a = await client("Ana");
  await a.send({ type: "EMAIL_CONTINUE", email: "Ana@Example.com", password: "secret-pass" });
  const first = a.ws.last("AUTH_OK");
  assert.ok(first, "signed in");
  assert.equal(first.new_account, true, "new account made");
  assert.equal(first.account.display_name, "Ana", "the guest name is kept");
  const b = await client("Other device");
  await b.send({ type: "EMAIL_CONTINUE", email: "ana@example.com", password: "secret-pass" });
  assert.equal(b.ws.last("AUTH_OK").new_account, false, "same account signs in");
  assert.equal(b.ws.last("AUTH_OK").account.account_id ?? b.ws.last("AUTH_OK").account.id, first.account.account_id ?? first.account.id);
  const c = await client("Wrong");
  await c.send({ type: "EMAIL_CONTINUE", email: "ana@example.com", password: "not-the-pass" });
  assert.equal(c.ws.last("ERROR").reason, "INVALID_CREDENTIALS");
  await c.send({ type: "EMAIL_CONTINUE", email: "new@example.com", password: "short" });
  assert.equal(c.ws.last("ERROR").reason, "WEAK_PASSWORD");
});
