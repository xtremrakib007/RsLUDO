"use strict";
// 1 Kill Win: one pawn each starts on the board, and the first capture wins the match.
const test = require("node:test");
const assert = require("node:assert/strict");
const rules = require("../src/rules");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

test("kill: one pawn starts on the board, and Team Up and Quick mode ignore the option", () => {
  const s = rules.freshState([0, 1, 2], { kill: true });
  assert.equal(s.kill_game, true);
  for (const seat of [0, 1, 2]) assert.deepEqual(s.progress[seat], [0, -1, -1, -1]);
  assert.equal(rules.freshState([0, 1, 2, 3], { kill: true, team: true }).kill_game, undefined);
  assert.equal(rules.freshState([0, 2], { kill: true, quick: true }).kill_game, undefined);
});

test("kill: the first capture ends the match and wins it", () => {
  const s = rules.freshState([0, 1, 2, 3], { kill: true });
  s.progress[1][0] = 30;
  s.progress[3][0] = 40;
  // Yellow (seat 2) on track 6 is progress 32 for seat 2; Red moves 2 -> 6.
  s.progress[2][0] = 32; s.progress[0][0] = 2;
  s.phase = 1; s.last_roll = 4;
  const events = rules.applyMove(s, 0);
  assert.deepEqual(events.map((e) => e.type), ["PAWN_MOVED", "PAWN_CAPTURED", "GAME_OVER"]);
  assert.equal(s.phase, 2);
  assert.deepEqual(events[2].ranking, [0, 3, 1, 2], "the winner, then by how far the others got");
});

test("kill: safe squares and pairs still protect, and the match goes on", () => {
  const s = rules.freshState([0, 2], { kill: true });
  s.progress[2] = [34, -1, -1, -1]; // star square, track 8
  s.progress[0][0] = 4; s.phase = 1; s.last_roll = 4;
  assert.ok(!rules.applyMove(s, 0).some((e) => e.type === "GAME_OVER"));
  const pair = rules.freshState([0, 2], { kill: true });
  pair.progress[2] = [32, 32, -1, -1];
  pair.progress[0][0] = 2; pair.phase = 1; pair.last_roll = 4;
  assert.ok(!rules.applyMove(pair, 0).some((e) => e.type === "GAME_OVER"));
  assert.equal(pair.phase, 0);
});

test("kill: bringing all four pawns home also wins", () => {
  const s = rules.freshState([0, 1, 2], { kill: true });
  s.progress[0] = [56, 56, 56, 53]; s.phase = 1; s.last_roll = 3;
  assert.equal(rules.applyMove(s, 3).find((e) => e.type === "GAME_OVER").winner, 0);
});

test("kill: bots and timed-out turns take a winning capture", () => {
  const s = rules.freshState([0, 2], { kill: true });
  s.progress[2][0] = 32; s.progress[0] = [2, 40, -1, -1]; s.phase = 1; s.last_roll = 4;
  assert.equal(rules.autoMovePawn(s), 0);
});

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return [...this.inbox].reverse().find((m) => m.type === type) || null; }
}

test("kill: searches only match each other, are counted, and rooms keep the game", async () => {
  const game = createGameServer({ store: new MemoryStore(), clock: () => 1_000_000, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false });
  const client = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name });
    return { ws, send };
  };
  const [a, b, c, d, e] = [await client("Ana"), await client("Ben"), await client("Cal"), await client("Dee"), await client("Eve")];
  await a.send({ type: "QUICK_MATCH", player_count: 2, kill_game: true });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  await c.send({ type: "QUICK_MATCH", player_count: 2, quick_game: true });
  assert.equal(a.ws.last("MATCH_STARTED"), null, "Classic and Quick searches do not join");
  await d.send({ type: "QUICK_MATCH", player_count: 2, kill_game: true });
  const started = d.ws.last("MATCH_STARTED");
  assert.equal(started.room.kill_game, true);
  assert.deepEqual(started.room.state.progress["0"], [0, -1, -1, -1]);
  assert.equal(b.ws.last("MATCH_STARTED"), null);
  await e.send({ type: "CREATE_ROOM", player_count: 3, kill_game: true });
  assert.equal(e.ws.last("ROOM_CREATED").room.kill_game, true);
  await e.send({ type: "ONLINE_PLAYERS" });
  assert.deepEqual(e.ws.last("PRESENCE").modes, { classic: 1, team_up: 0, quick: 1, kill: 3, snakes_ladders: 0 });
});
