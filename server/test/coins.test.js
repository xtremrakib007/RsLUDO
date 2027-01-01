"use strict";
// Coins won online and the leaderboard ranked by them.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { readAll } = require("../src/records");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const rules = require("../src/rules");
const coins = require("../src/coins");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup(extra = {}) {
  let now = 1_000_000;
  let seed = 11;
  const store = extra.store || new MemoryStore();
  const game = createGameServer({
    store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false,
    rollDie: () => { seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + (seed % 6); }, ...extra,
  });
  const client = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)), get id() { return ws.last("AUTH_OK")?.player_id || ws.last("WELCOME").player_id; } };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  const signedIn = async (name) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    assert.ok(c.ws.last("AUTH_OK"), name + " signed in");
    return c;
  };
  return { game, store, client, signedIn };
}

const actionId = () => crypto.randomBytes(8).toString("hex");

/** Plays a started match to the end: whoever's turn it is rolls, then moves its first legal pawn. */
async function playToEnd(clients) {
  const bySeat = new Map();
  for (const c of clients) bySeat.set(c.ws.last("MATCH_STARTED").room.players.find((p) => p && p.player_id === c.id).seat, c);
  let room = clients[0].ws.last("MATCH_STARTED").room;
  for (let step = 0; step < 20_000 && room.status === "PLAYING"; step++) {
    const s = room.state;
    const c = bySeat.get(s.seats[s.turn_index]);
    if (s.phase === 0) await c.send({ type: "ROLL_REQUEST", action_id: actionId() });
    else await c.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: rules.legalMoves(s, s.last_roll)[0].pawn });
    const done = c.ws.last("MATCH_COMPLETED");
    room = done ? done.room : c.ws.last("MATCH_EVENT").room;
  }
  assert.equal(room.status, "COMPLETED");
  return clients[0].ws.last("MATCH_COMPLETED").result;
}

async function quickMatch(players, count = players.length) {
  for (const c of players) await c.send({ type: "QUICK_MATCH", player_count: count });
  return playToEnd(players);
}

async function board(c, scope) {
  await c.send(scope ? { type: "LEADERBOARD", scope } : { type: "LEADERBOARD" });
  return c.ws.last("LEADERBOARD");
}

test("coins: by place, by team, nothing for leaving early", () => {
  assert.equal(coins.coinsForResult({ place: 1 }), 100);
  assert.equal(coins.coinsForResult({ place: 2 }), 40);
  assert.equal(coins.coinsForResult({ place: 3 }), 20);
  assert.equal(coins.coinsForResult({ place: 4 }), 10);
  assert.equal(coins.coinsForResult({ place: 4, forfeited: true }), 0);
  assert.equal(coins.coinsForResult({ place: 2, won: true }, true), 100, "both partners of the winning team");
  assert.equal(coins.coinsForResult({ place: 1, won: false }, true), 10);
});

test("leaderboard: most coins first, your own rank even outside the top", () => {
  const accounts = [];
  for (let i = 0; i < 30; i++) accounts.push({ id: "a" + i, display_name: "P" + i, stats: { games_played: 1, wins: 0, coins_won: i * 10 } });
  accounts.push({ id: "new", display_name: "New", stats: { games_played: 0, wins: 0, coins_won: 0 } });
  const out = coins.buildLeaderboard(accounts, "a2", 20);
  assert.equal(out.entries.length, 20);
  assert.equal(out.entries[0].player_id, "a29");
  assert.equal(out.entries[0].coins_won, 290);
  assert.equal(out.me.rank, 28, "a2 is 28th of 30");
  assert.equal(out.total, 30, "players with no online match are not ranked");
  assert.equal(coins.buildLeaderboard(accounts, "new").me, null);
  // Ties on coins go to more wins.
  const tie = coins.buildLeaderboard([
    { id: "x", display_name: "X", stats: { games_played: 3, wins: 1, coins_won: 120 } },
    { id: "y", display_name: "Y", stats: { games_played: 3, wins: 2, coins_won: 120 } },
  ]);
  assert.deepEqual(tie.entries.map((e) => e.player_id), ["y", "x"]);
});

test("online match: signed-in players earn coins on their account and the result shows them", async () => {
  const { signedIn } = setup();
  const ana = await signedIn("Ana");
  const ben = await signedIn("Ben");
  const result = await quickMatch([ana, ben]);
  const winner = result.players.find((p) => p.place === 1);
  const second = result.players.find((p) => p.place === 2);
  assert.equal(winner.coins, 100);
  assert.equal(second.coins, 40);
  assert.ok(!JSON.stringify(result).includes("account_id"), "the public result hides account ids");
  const winnerClient = winner.player_id === ana.id ? ana : ben;
  assert.equal(winnerClient.ws.last("ACCOUNT").account.stats.coins_won, 100, "the account update carries the new total");
});

test("leaderboard: everyone, played-with friends, your rank; guests get no rank", async () => {
  const { client, signedIn } = setup();
  const ana = await signedIn("Ana");
  const ben = await signedIn("Ben");
  const cat = await signedIn("Cat");
  const dan = await signedIn("Dan");
  await quickMatch([ana, ben]);
  await quickMatch([cat, dan]);

  const all = await board(ana);
  assert.equal(all.scope, "all");
  assert.equal(all.entries.length, 4);
  assert.equal(all.total, 4);
  assert.equal(all.entries[0].coins_won, 100);
  assert.ok(all.me && all.me.display_name === "Ana", "your own entry");
  assert.ok(!JSON.stringify(all).includes("@"), "never exposes emails");

  const friends = await board(ana, "friends");
  assert.equal(friends.scope, "friends");
  assert.deepEqual(friends.entries.map((e) => e.display_name).sort(), ["Ana", "Ben"], "only players Ana has played with");
  assert.ok(friends.me.rank >= 1 && friends.me.rank <= 2);

  const guest = await client("Guest");
  const guestAll = await board(guest);
  assert.equal(guestAll.entries.length, 4, "guests can look at the board");
  assert.equal(guestAll.me, null);
  assert.equal(guestAll.signed_in, false);
  assert.deepEqual((await board(guest, "friends")).entries, []);
});

test("guest coins move to the account when they sign up after playing", async () => {
  const { client, signedIn } = setup();
  const guest = await client("Gus");
  const ben = await signedIn("Ben");
  const result = await quickMatch([guest, ben]);
  const mine = result.players.find((p) => p.player_id === guest.id);
  await guest.send({ type: "REGISTER", email: "gus@example.com", password: "password123", display_name: "Gus" });
  assert.equal(guest.ws.last("AUTH_OK").account.stats.coins_won, mine.coins);
});

test("accounts made before coins existed get them from their past matches", () => {
  const store = new MemoryStore();
  store.save("accounts", [
    { id: "old", email: "old@example.com", display_name: "Old", stats: { games_played: 2, wins: 1, tournaments_played: 0, tournament_wins: 0 } },
    { id: "kept", email: "kept@example.com", display_name: "Kept", stats: { games_played: 1, wins: 0, tournaments_played: 0, tournament_wins: 0, coins_won: 7 } },
  ]);
  store.save("history", [
    { result_id: "r1", players: [{ account_id: "old", place: 1 }, { account_id: null, place: 2 }] },
    { result_id: "r2", team: true, players: [{ account_id: "old", place: 1, won: false }, { account_id: "kept", place: 2, won: true }] },
  ]);
  setup({ store });
  const saved = readAll(store, "accounts");
  assert.equal(saved.find((a) => a.id === "old").stats.coins_won, 110);
  assert.equal(saved.find((a) => a.id === "kept").stats.coins_won, 7, "an existing total is left alone");
});

test("a match with bots pays half the coins and bots earn none", async () => {
  let now = 1_000_000;
  const rolls = [];
  const game = createGameServer({
    store: new MemoryStore(), clock: () => now, rateLimits: false, rollTimeoutMs: 10_000, moveTimeoutMs: 15_000,
    animationGrace: false, presenceDelayMs: 0, autoTournaments: false, rollDie: () => (rolls.length ? rolls.shift() : 3),
  });
  const ws = new FakeSocket();
  const conn = game.connect(ws, "127.0.0.1");
  const send = (msg) => conn.message(JSON.stringify(msg));
  await send({ type: "HELLO", display_name: "Ana" });
  await send({ type: "REGISTER", email: "ana@example.com", password: "password123", display_name: "Ana" });
  const me = ws.last("AUTH_OK").player_id;
  await send({ type: "QUICK_MATCH", player_count: 2 });
  for (let i = 0; i < 21; i++) { now += 1000; game.tick(); }
  const room = game._internals.rooms.get(ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === me).seat;
  room.state.progress[mySeat] = [56, 56, 56, 55];
  room.state.turn_index = room.state.seats.indexOf(mySeat);
  room.state.phase = 0;
  room.bot_due = null;
  rolls.push(1);
  await send({ type: "ROLL_REQUEST", action_id: actionId() });
  await send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: 3 });
  const result = ws.last("MATCH_COMPLETED").result;
  assert.equal(result.bots, true);
  assert.equal(result.players.find((p) => p.player_id === me).coins, 50, "half of a win");
  assert.equal(result.players.find((p) => p.bot).coins, 0, "bots earn nothing");
  const stats = ws.last("ACCOUNT").account.stats;
  assert.equal(stats.coins_won, 50);
  assert.equal(stats.wins, 0, "beating bots adds no win");
});
