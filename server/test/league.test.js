"use strict";
// The weekly league: groups, points, prizes and moving up and down.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { createLeague, outcome, weekEnd, GROUP_SIZE } = require("../src/league");
const { weekOf } = require("../src/live_settings");
const { MemoryStore } = require("../src/store");

const DAY = 86_400_000;
const START = Date.UTC(2027, 0, 6, 12); // a Wednesday

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup(store = new MemoryStore(), time = { now: START }) {
  const game = createGameServer({ store, clock: () => time.now, rateLimits: false, animationGrace: false, presenceDelayMs: 0, autoTournaments: false, botFillMs: 0 });
  const client = async (name, sign = true) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name, six_arms: true });
    if (sign) await send({ type: "EMAIL_CONTINUE", email: name.toLowerCase() + "@example.com", password: "password123" });
    const c = { ws, send };
    c.league = async () => { await send({ type: "LEAGUE" }); return ws.last("LEAGUE"); };
    c.account = async () => { await send({ type: "ACCOUNT" }); return ws.last("ACCOUNT").account; };
    return c;
  };
  /** `loser` leaves, so `winner` wins 100. */
  const win = async (winner, loser) => {
    for (const c of [winner, loser]) await c.send({ type: "QUICK_MATCH", player_count: 2 });
    await loser.send({ type: "FORFEIT", action_id: crypto.randomUUID() });
  };
  return { game, store, time, client, win };
}

/** The league on its own, with made-up accounts. */
function alone(count, tier = 0) {
  const time = { now: START };
  const list = Array.from({ length: count }, (_, i) => ({ id: "p" + String(i).padStart(2, "0"), display_name: "P" + i, league_tier: tier }));
  const accounts = { get: (id) => list.find((a) => a.id === id) || null, saveAccounts() {}, changeEach(ids, change) { ids.map(this.get).filter(Boolean).forEach(change); } };
  const moves = [];
  const league = createLeague({ store: new MemoryStore(), clock: () => time.now, accounts, addCoinMove: (id, move) => { if (move.coins) moves.push([id, move.coins]); }, sendAccounts() {} });
  return { time, list, moves, league };
}

test("weeks start on Monday at 00:00 UTC", () => {
  const monday = Date.UTC(2027, 0, 11);
  assert.equal(weekEnd(weekOf(START)), monday);
  assert.equal(weekOf(monday), weekOf(monday - 1) + 1);
});

test("what a place brings", () => {
  assert.deepEqual(outcome(0, 1, 5, 400), { coins: 300, tier: 1 });
  assert.deepEqual(outcome(0, 5, 20, 100), { coins: 0, tier: 1 });
  assert.deepEqual(outcome(1, 6, 20, 100), { coins: 0, tier: 1 });
  assert.deepEqual(outcome(1, 1, 1, 90), { coins: 0, tier: 1 }, "too few points");
  assert.deepEqual(outcome(3, 1, 20, 900), { coins: 2000, tier: 3 }, "already at the top");
  assert.deepEqual(outcome(2, 18, 20, 10), { coins: 0, tier: 1 });
  assert.deepEqual(outcome(2, 9, 9, 10), { coins: 0, tier: 2 }, "a small group moves nobody down");
  assert.deepEqual(outcome(0, 20, 20, 10), { coins: 0, tier: 0 }, "nothing below Bronze");
});

test("quick matches bring points; guests and rooms with friends do not", async () => {
  const s = setup();
  const ann = await s.client("Ann"), bob = await s.client("Bob"), gus = await s.client("Gus", false);
  const before = await ann.league();
  assert.equal(before.signed_in, true);
  assert.deepEqual(before.entries, []);
  assert.equal(before.ends_in_s, 4.5 * 86400);
  assert.equal((await gus.league()).signed_in, false);
  await s.win(ann, bob);
  await s.win(ann, gus);
  const view = await ann.league();
  assert.deepEqual(view.entries, [{ place: 1, display_name: "Ann", points: 200, me: true }], "who left earned nothing");
  await ann.send({ type: "LEAVE_ROOM" });
  await ann.send({ type: "CREATE_ROOM", player_count: 2 });
  await bob.send({ type: "LEAVE_ROOM" });
  await bob.send({ type: "JOIN_ROOM", code: ann.ws.last("ROOM_CREATED").room.code });
  await bob.send({ type: "SET_READY", ready: true });
  await ann.send({ type: "START_MATCH" });
  await bob.send({ type: "FORFEIT", action_id: crypto.randomUUID() });
  assert.equal((await ann.account()).stats.coins_won, 300, "the friends' match was played");
  assert.equal((await ann.league()).entries[0].points, 200, "but is not in the league");
});

test("Monday pays the prizes once and moves players up", async () => {
  const s = setup();
  const ann = await s.client("Ann"), bob = await s.client("Bob");
  await s.win(ann, bob);
  await s.win(ann, bob);
  await s.win(bob, ann);
  s.time.now += 5 * DAY;
  // The server restarts over the weekend.
  s.game.flush();
  const next = setup(s.store, s.time);
  const back = await next.client("Ann");
  const account = await back.account();
  assert.deepEqual(account.league_result, { week: weekOf(START), tier: 0, new_tier: 1, place: 1, players: 2, points: 200, coins: 300 });
  assert.deepEqual(account.coin_moves.filter((m) => m.kind === "league"), [{ id: "league:" + weekOf(START), kind: "league", coins: 300 }]);
  assert.equal(account.league_tier, 1);
  assert.equal(account.stats.coins_won, 200, "prizes do not count on the leaderboard");
  await back.send({ type: "LEAGUE_SEEN" });
  await back.send({ type: "COIN_MOVES_DONE", ids: account.coin_moves.map((m) => m.id) });
  next.game.tick();
  const after = await back.account();
  assert.equal(after.league_result, undefined);
  assert.deepEqual(after.coin_moves, []);
  const view = await back.league();
  assert.equal(view.tier, 1);
  assert.deepEqual(view.entries, [], "a new week starts empty");
});

test("groups hold 20 players of the same league, and the last three move down", () => {
  const { league, list, moves, time } = alone(GROUP_SIZE + 2, 2);
  list.forEach((a, i) => league.add(a.id, 1000 - i * 10));
  assert.equal(league.view("p00").entries.length, GROUP_SIZE);
  assert.equal(league.view("p21").entries.length, 2);
  list[21].league_tier = 0; // Changing leagues waits for the next week.
  assert.equal(league.view("p21").tier, 2);
  time.now += 7 * DAY;
  league.roll();
  assert.equal(list[4].league_tier, 3);
  assert.equal(list[5].league_tier, 2);
  assert.equal(list[16].league_tier, 2);
  assert.deepEqual([17, 18, 19].map((i) => list[i].league_tier), [1, 1, 1]);
  assert.deepEqual(moves, [["p00", 1000], ["p01", 500], ["p02", 250], ["p20", 1000], ["p21", 500]]);
});

test("the same points: whoever had them first is ahead", () => {
  const { league, time } = alone(2);
  league.add("p01", 100);
  time.now += 1000;
  league.add("p00", 100);
  assert.deepEqual(league.view("p00").entries.map((e) => e.display_name), ["P1", "P0"]);
});

test("a deleted account leaves its group", async () => {
  const s = setup();
  const ann = await s.client("Ann"), bob = await s.client("Bob");
  await s.win(ann, bob);
  await s.win(bob, ann);
  await ann.send({ type: "LEAVE_ROOM" });
  await ann.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(ann.ws.last("ACCOUNT_DELETED"), JSON.stringify(ann.ws.last("ERROR")));
  assert.deepEqual((await bob.league()).entries.map((e) => e.display_name), ["Bob"]);
});
