"use strict";
// Coin tables: everyone pays the same entry when a quick match starts; the winner takes the pot.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const coins = require("../src/coins");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return [...this.inbox].reverse().find((m) => m.type === type) || null; }
}
function setup(extra = {}) {
  let now = 1_000_000;
  const store = extra.store || new MemoryStore();
  const game = createGameServer({ store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false, ...extra });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)), moves: () => (ws.last("ACCOUNT") || ws.last("AUTH_OK") || ws.last("WELCOME")).account.coin_moves };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  const signedIn = async (name) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.token = c.ws.last("AUTH_OK").session_token;
    return c;
  };
  return { game, store, client, signedIn, advance: (ms) => { now += ms; } };
}
const amounts = (c) => c.moves().map((m) => m.coins);
const settle = (c) => c.send({ type: "COIN_MOVES_DONE", ids: c.moves().map((m) => m.id) });
const quick = (c, entry, player_count = 2, more = {}) => c.send({ type: "QUICK_MATCH", player_count, entry, ...more });

test("tables: prizes always add up to the pot", () => {
  for (const count of [2, 3, 4, 5, 6]) {
    const p = coins.entryPrizes(500, count);
    assert.equal(p.first + p.second, 500 * count);
    const rows = Array.from({ length: count }, (_, i) => ({ place: i + 1, forfeited: false }));
    assert.equal(rows.reduce((sum, r) => sum + coins.prizeForRow(r, rows, 500), 0), 500 * count);
    rows[1].forfeited = true;
    assert.equal(coins.prizeForRow(rows[0], rows, 500), 500 * count, "a second place who left gets nothing back");
    assert.equal(coins.prizeForRow(rows[1], rows, 500), 0);
  }
  assert.deepEqual(coins.entryPrizes(1000, 4), { first: 3000, second: 1000 });
  assert.deepEqual(coins.parseEntries("500, 100,x,-5,100"), [100, 500]);
  assert.deepEqual(coins.parseEntries(""), []);
  assert.deepEqual(coins.parseEntries(undefined), [100, 500, 1000]);
});

test("tables: the entry is paid at the start and the winner gets the pot", async () => {
  const { signedIn } = setup();
  const a = await signedIn("Ana"), b = await signedIn("Ben");
  await quick(a, 500);
  assert.deepEqual(amounts(a), [], "searching costs nothing");
  assert.equal(a.ws.last("ROOM_SNAPSHOT").room.entry, 500);
  await quick(b, 500);
  assert.deepEqual(a.ws.last("MATCH_STARTED").room.prizes, { first: 1000, second: 0 });
  assert.deepEqual([amounts(a), amounts(b)], [[-500], [-500]]);
  await settle(a);
  await b.send({ type: "FORFEIT" });
  const result = a.ws.last("MATCH_COMPLETED").result;
  assert.equal(result.entry, 500);
  assert.deepEqual(amounts(a), [1000]);
  assert.deepEqual(amounts(b), [-500], "leaving loses the entry");
  assert.equal(a.ws.last("ACCOUNT").account.stats.coins_won, 100, "the leaderboard counts only the usual match coins");
});

test("tables: cancelling a search is free", async () => {
  const { signedIn } = setup();
  const a = await signedIn("Ana");
  await quick(a, 100);
  await a.send({ type: "LEAVE_ROOM" });
  await quick(a, 100);
  assert.equal(a.ws.last("ERROR"), null);
  assert.deepEqual(amounts(a), []);
});

test("tables: only players with the same entry meet", async () => {
  const { signedIn, client } = setup();
  const a = await signedIn("Ana"), b = await signedIn("Ben"), old = await client("Old app");
  await quick(a, 100);
  await quick(b, 500);
  await old.send({ type: "QUICK_MATCH", player_count: 2 });
  for (const c of [a, b, old]) assert.equal(c.ws.last("MATCH_STARTED"), null);
  const code = a.ws.last("ROOM_SNAPSHOT").room.code;
  await old.send({ type: "LEAVE_ROOM" });
  await old.send({ type: "JOIN_ROOM", code });
  assert.equal(old.ws.last("ERROR").reason, "ROOM_UNAVAILABLE", "nobody walks into a coin table by its code");
});

test("tables: guests, odd entries, Team Up and unsettled coins are refused", async () => {
  const { signedIn, client } = setup();
  const guest = await client("Guest"), a = await signedIn("Ana"), b = await signedIn("Ben");
  await quick(guest, 100);
  assert.equal(guest.ws.last("ERROR").reason, "ENTRY_SIGN_IN");
  for (const entry of [77, -100, "x", 1e9]) {
    await quick(a, entry);
    assert.equal(a.ws.last("ERROR").reason, "INVALID_ENTRY");
  }
  await quick(a, 100, 4, { team: true });
  assert.equal(a.ws.last("ERROR").reason, "INVALID_ENTRY");
  await quick(a, 100);
  await quick(b, 100);
  await b.send({ type: "FORFEIT" });
  await b.send({ type: "LEAVE_ROOM" });
  await quick(b, 100);
  assert.equal(b.ws.last("ERROR").reason, "COINS_NOT_READY");
  await settle(b);
  await quick(b, 100);
  assert.equal(b.ws.last("ROOM_SNAPSHOT").room.entry, 100);
});

test("tables: a prize waits for a player who is offline, through a restart", async () => {
  const store = new MemoryStore();
  const { game, signedIn } = setup({ store });
  const a = await signedIn("Ana"), b = await signedIn("Ben");
  await quick(a, 1000);
  await quick(b, 1000);
  await settle(a);
  a.conn.close();
  await b.send({ type: "FORFEIT" });
  game.flush?.();
  const again = setup({ store });
  const back = await again.client("Ana", { session_token: a.token });
  assert.deepEqual(back.moves().map((m) => m.coins), [2000]);
  await settle(back);
  const later = await again.client("Ana", { session_token: a.token });
  assert.deepEqual(later.moves(), [], "booked once");
});

test("tables: bots pay and win like anyone else, and a rematch is free", async () => {
  const { game, signedIn, advance } = setup();
  const a = await signedIn("Ana"), b = await signedIn("Ben");
  await quick(a, 100, 3);
  await quick(b, 100, 3);
  advance(21_000);
  game.tick();
  const started = a.ws.last("MATCH_STARTED").room;
  assert.equal(started.players.filter((p) => p.bot).length, 1);
  assert.deepEqual(started.prizes, { first: 200, second: 100 });
  await a.send({ type: "FORFEIT" });
  await b.send({ type: "FORFEIT" });
  assert.deepEqual([amounts(a), amounts(b)], [[-100], [-100]]);

  await settle(a); await settle(b);
  await quick(a, 100); await quick(b, 100);
  await settle(a); await settle(b);
  await b.send({ type: "FORFEIT" });
  await a.send({ type: "REMATCH" });
  assert.equal(a.ws.last("ROOM_SNAPSHOT").room.entry, 0);
});

test("tables: switched off, no entries are offered or taken", async () => {
  const { signedIn } = setup({ coinEntries: [] });
  const a = await signedIn("Ana");
  assert.deepEqual(a.ws.last("WELCOME").coin_entries, []);
  await quick(a, 100);
  assert.equal(a.ws.last("ERROR").reason, "INVALID_ENTRY");
});
