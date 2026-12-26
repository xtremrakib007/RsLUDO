"use strict";
// Quick mode: two pawns each, both start on the board, and the first player home wins.
const test = require("node:test");
const assert = require("node:assert/strict");
const rules = require("../src/rules");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

const HOME = 56;

test("quick: two pawns start on the start square, the other two sit out as home", () => {
  const s = rules.freshState([0, 1, 2], { quick: true });
  assert.equal(s.quick_game, true);
  assert.equal(s.pawns_in_play, 2);
  for (const seat of [0, 1, 2]) assert.deepEqual(s.progress[seat], [0, 0, HOME, HOME]);
  const classic = rules.freshState([0, 2]);
  assert.equal(classic.quick_game, undefined);
  assert.deepEqual(classic.progress[0], [-1, -1, -1, -1]);
});

test("quick: Team Up never plays Quick mode", () => {
  const s = rules.freshState([0, 1, 2, 3], { team: true, quick: true });
  assert.equal(s.team, true);
  assert.equal(s.quick_game, undefined);
  assert.deepEqual(s.progress[0], [-1, -1, -1, -1]);
});

test("quick: any roll can move a pawn at the start, and pawns sitting out never move", () => {
  const s = rules.freshState([0, 2], { quick: true });
  const moves = rules.legalMoves(s, 3);
  assert.deepEqual(moves.map((m) => m.pawn), [0, 1]);
  assert.deepEqual(rules.applyRoll(s, 3).map((e) => e.type), ["ROLLED"]);
  assert.equal(s.phase, 1, "waiting for a pawn to be chosen, not skipped for want of a 6");
});

test("quick: the match ends as soon as one player has both pawns home", () => {
  const s = rules.freshState([0, 1, 2, 3], { quick: true });
  s.progress[0] = [HOME, 53, HOME, HOME];
  s.progress[1] = [30, 20, HOME, HOME];
  s.progress[2] = [10, 4, HOME, HOME];
  s.progress[3] = [40, 35, HOME, HOME];
  s.phase = 1; s.last_roll = 3;
  const events = rules.applyMove(s, 1);
  const over = events.find((e) => e.type === "GAME_OVER");
  assert.ok(events.some((e) => e.type === "PLAYER_FINISHED" && e.seat === 0 && e.place === 1));
  assert.ok(over, "no playing on for 2nd and 3rd");
  assert.equal(s.phase, 2);
  assert.equal(over.winner, 0);
  assert.deepEqual(over.ranking, [0, 3, 1, 2], "the others are placed by how far their pawns got");
});

test("quick: classic still plays on after the first player finishes", () => {
  const s = rules.freshState([0, 1, 2]);
  s.progress[0] = [HOME, HOME, HOME, 53];
  s.phase = 1; s.last_roll = 3;
  const events = rules.applyMove(s, 3);
  assert.ok(events.some((e) => e.type === "PLAYER_FINISHED"));
  assert.ok(!events.some((e) => e.type === "GAME_OVER"));
});

test("quick: a captured pawn goes back to base and needs a 6", () => {
  const s = rules.freshState([0, 2], { quick: true });
  // Yellow (seat 2) pawn on track 6 is progress 32 for seat 2; Red moves 0 -> 6.
  s.progress[2][0] = 32;
  s.phase = 1; s.last_roll = 6;
  const events = rules.applyMove(s, 0);
  assert.ok(events.some((e) => e.type === "PAWN_CAPTURED" && e.victim_seat === 2));
  assert.equal(s.progress[2][0], -1);
  s.turn_index = 1; s.phase = 0;
  assert.deepEqual(rules.legalMoves(s, 5).map((m) => m.pawn), [1], "the captured pawn stays in base on a 5");
});

test("quick: a timed-out turn moves one of the two pawns in play", () => {
  const s = rules.freshState([0, 2], { quick: true });
  s.phase = 1; s.last_roll = 4;
  assert.ok([0, 1].includes(rules.autoMovePawn(s)));
});

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup() {
  const game = createGameServer({ store: new MemoryStore(), clock: () => 1_000_000, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false });
  const client = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  return { game, client };
}

test("quick: random Quick mode players are matched with each other, not with Classic players", async () => {
  const { client } = setup();
  const a = await client("Ana");
  const b = await client("Ben");
  const c = await client("Cal");
  await a.send({ type: "QUICK_MATCH", player_count: 2, quick_game: true });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCH_STARTED"), null, "a Classic search does not join a Quick one");
  assert.equal(b.ws.last("MATCH_STARTED"), null);
  await c.send({ type: "QUICK_MATCH", player_count: 2, quick_game: true });
  const started = c.ws.last("MATCH_STARTED");
  assert.ok(started, "two Quick players start a match");
  assert.equal(started.room.quick_game, true);
  assert.equal(started.room.state.quick_game, true);
  assert.deepEqual(started.room.state.progress["0"], [0, 0, HOME, HOME]);
  assert.equal(a.ws.last("MATCH_STARTED").room.room_id, started.room.room_id);
});

test("quick: a private Quick room plays Quick mode, and Team Up rooms ignore it", async () => {
  const { client } = setup();
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "CREATE_ROOM", player_count: 2, quick_game: true });
  const room = a.ws.last("ROOM_CREATED").room;
  assert.equal(room.quick_game, true);
  await b.send({ type: "JOIN_ROOM", code: room.code });
  await b.send({ type: "SET_READY", ready: true });
  await a.send({ type: "START_MATCH" });
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started, a.ws.last("ERROR") && a.ws.last("ERROR").reason);
  assert.equal(started.room.state.quick_game, true);
  const c = await client("Cal");
  await c.send({ type: "CREATE_ROOM", player_count: 4, team: true, quick_game: true });
  const teamRoom = c.ws.last("ROOM_CREATED").room;
  assert.equal(teamRoom.team, true);
  assert.equal(teamRoom.quick_game, false);
});
