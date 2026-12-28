"use strict";
// 5 and 6 players: a board with six arms, and apps that cannot show it are kept out.
const test = require("node:test");
const assert = require("node:assert/strict");
const rules = require("../src/rules");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return [...this.inbox].reverse().find((m) => m.type === type) || null; }
}
function setup(extra = {}) {
  let now = 1_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false, ...extra });
  const client = async (name, hello = { six_arms: true }) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name, ...hello });
    return { ws, send, id: ws.last("WELCOME").player_id };
  };
  return { game, client, advance: (ms) => { now += ms; } };
}
const HOME = 82;

test("six: seats, track and home for each player count", () => {
  assert.deepEqual(rules.seatsFor(5), [0, 1, 2, 3, 4]);
  assert.deepEqual(rules.seatsFor(6), [0, 1, 2, 3, 4, 5]);
  assert.equal(rules.homeOf(rules.freshState(rules.seatsFor(4))), 56);
  assert.equal(rules.homeOf(rules.freshState(rules.seatsFor(5))), HOME);
  assert.equal(rules.trackIndex(5, 13, 6), 0, "the last colour walks on to the first one's start");
  assert.equal(rules.trackIndex(0, 76, 6), 76);
  assert.equal(rules.trackIndex(0, 77, 6), -1, "then the home column");
  assert.equal(rules.trackIndex(3, 13), 0, "the four-armed board is as before");
  for (const i of [52, 60, 65, 73]) assert.ok(rules.isSafe(i));
});

test("six: a pawn walks past 56 and needs the exact number to get home", () => {
  const s = rules.freshState(rules.seatsFor(6));
  s.progress[0] = [55, -1, -1, -1];
  rules.applyRoll(s, 3);
  rules.applyMove(s, 0);
  assert.equal(s.progress[0][0], 58);
  assert.equal(rules.currentSeat(s), 1);
  s.turn_index = 0;
  s.progress[0] = [80, HOME, HOME, HOME];
  assert.deepEqual(rules.legalMoves(s, 3), []);
  rules.applyRoll(s, 2);
  const events = rules.applyMove(s, 0);
  assert.ok(events.some((e) => e.type === "PLAYER_FINISHED" && e.place === 1));
  assert.equal(s.phase, 0, "the others play on for the next places");
});

test("six: captures work across the new arms", () => {
  const s = rules.freshState(rules.seatsFor(6));
  s.progress[5] = [10, -1, -1, -1]; // square 75
  s.progress[0] = [73, -1, -1, -1];
  rules.applyRoll(s, 2);
  const events = rules.applyMove(s, 0);
  assert.ok(events.some((e) => e.type === "PAWN_CAPTURED" && e.victim_seat === 5));
  assert.equal(s.progress[5][0], -1);
});

test("six: whole matches of every game are played to the end", () => {
  for (const count of [5, 6]) for (const options of [{}, { quick: true }, { kill: true }]) {
    const s = rules.freshState(rules.seatsFor(count), options);
    let steps = 0;
    while (s.phase !== 2 && steps++ < 50_000) rules.autoAction(s, () => 1 + Math.floor(Math.random() * 6));
    assert.equal(s.phase, 2);
    assert.equal(new Set(rules.ranking(s)).size, count);
    for (const seat of s.seats) for (const p of s.progress[seat]) assert.ok(p >= -1 && p <= HOME);
  }
});

test("six: six players find each other and the match starts", async () => {
  const { client } = setup();
  const all = [];
  for (const name of ["Ana", "Ben", "Cid", "Dia", "Eli", "Fay"]) {
    const c = await client(name);
    all.push(c);
    await c.send({ type: "QUICK_MATCH", player_count: 6 });
  }
  const { room } = all[0].ws.last("MATCH_STARTED");
  assert.deepEqual(room.players.map((p) => p.seat), [0, 1, 2, 3, 4, 5]);
  assert.deepEqual(room.state.seats, [0, 1, 2, 3, 4, 5]);
});

test("six: bots fill a search for five", async () => {
  const { game, client, advance } = setup({ botFillMs: 10_000 });
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 5 });
  advance(11_000);
  await game.tick();
  assert.equal(a.ws.last("MATCH_STARTED").room.players.filter((p) => p.bot).length, 4);
});

test("six: an app without the board is told to update", async () => {
  const { game, client } = setup();
  const host = await client("Ana"), old = await client("Old", {}), fresh = await client("New");
  await host.send({ type: "CREATE_ROOM", player_count: 6 });
  const code = host.ws.last("ROOM_CREATED").room.code;
  await old.send({ type: "JOIN_ROOM", code });
  assert.equal(old.ws.last("ERROR").reason, "UPDATE_NEEDED");
  game._internals.history().push({ match_id: "m0", completed_at: "2027-01-01T00:00:00Z", status: "COMPLETED", players: [host, old].map((c, i) => ({ player_id: c.id, account_id: null, display_name: "", place: i + 1 })) });
  await host.send({ type: "INVITE_PLAYER", player_id: old.id });
  assert.equal(host.ws.last("ERROR").reason, "PLAYER_NEEDS_UPDATE");
  assert.equal(old.ws.last("INVITE"), null);
  await fresh.send({ type: "JOIN_ROOM", code });
  assert.equal(fresh.ws.last("ROOM_SNAPSHOT").room.player_count, 6);
  // Rooms for up to four are open to every app.
  const four = await client("Four");
  await four.send({ type: "CREATE_ROOM", player_count: 4 });
  await old.send({ type: "JOIN_ROOM", code: four.ws.last("ROOM_CREATED").room.code });
  assert.equal(old.ws.last("ROOM_SNAPSHOT").room.player_count, 4);
});

test("six: signing in after connecting keeps the board", async () => {
  const { client } = setup();
  const host = await client("Ana"), b = await client("Ben");
  await host.send({ type: "CREATE_ROOM", player_count: 5 });
  await b.send({ type: "REGISTER", email: "ben@example.com", password: "password123", display_name: "Ben" });
  await b.send({ type: "JOIN_ROOM", code: host.ws.last("ROOM_CREATED").room.code });
  assert.equal(b.ws.last("ROOM_SNAPSHOT").room.player_count, 5);
});

test("six: there is no board for seven, and Team Up stays at four", async () => {
  const { client } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 7 });
  assert.equal(a.ws.last("ERROR").reason, "INVALID_PLAYER_COUNT");
  await a.send({ type: "CREATE_ROOM", player_count: 6, team: true });
  assert.equal(a.ws.last("ROOM_CREATED").room.team, false);
});
