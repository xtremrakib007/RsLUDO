"use strict";
// Team Up (2 vs 2): partners sit opposite (Red+Yellow against Green+Blue).
const test = require("node:test");
const assert = require("node:assert/strict");
const rules = require("../src/rules");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

const team = () => rules.freshState([0, 1, 2, 3], { team: true });
const HOME = 56;

test("team up: partners are opposite seats, classic has no teams", () => {
  const s = team();
  assert.equal(s.team, true);
  assert.equal(rules.partnerOf(s, 0), 2);
  assert.equal(rules.partnerOf(s, 1), 3);
  assert.equal(rules.sameTeam(s, 0, 1), false);
  const classic = rules.freshState([0, 1, 2, 3]);
  assert.equal(classic.team, undefined);
  assert.equal(rules.partnerOf(classic, 0), -1);
  assert.equal(rules.freshState([0, 2], { team: true }).team, undefined, "team up needs four players");
});

test("team up: a pawn landing on its partner's pawn does not capture it", () => {
  const s = team();
  // Red pawn on progress 5 moves 1 to track 6; Yellow (partner) stands there (progress 32).
  s.progress[0][0] = 5; s.progress[2][0] = 32;
  s.phase = 1; s.last_roll = 1;
  const events = rules.applyMove(s, 0);
  assert.ok(!events.some((e) => e.type === "PAWN_CAPTURED"));
  assert.equal(s.progress[2][0], 32);
});

test("team up: opponents are still captured", () => {
  const s = team();
  // Green (seat 1) pawn on track 6 is progress 45 for seat 1.
  s.progress[0][0] = 5; s.progress[1][0] = 45;
  s.phase = 1; s.last_roll = 1;
  const events = rules.applyMove(s, 0);
  assert.ok(events.some((e) => e.type === "PAWN_CAPTURED" && e.victim_seat === 1));
  assert.equal(s.progress[1][0], -1);
});

test("classic: same squares still capture (no teams)", () => {
  const s = rules.freshState([0, 1, 2, 3]);
  s.progress[0][0] = 5; s.progress[2][0] = 32;
  s.phase = 1; s.last_roll = 1;
  const events = rules.applyMove(s, 0);
  assert.ok(events.some((e) => e.type === "PAWN_CAPTURED" && e.victim_seat === 2));
});

test("team up: one partner home is not a win; that player then moves the partner's pawns", () => {
  const s = team();
  s.progress[0] = [HOME, HOME, HOME, 55];
  s.phase = 1; s.last_roll = 1;
  const events = rules.applyMove(s, 3);
  assert.ok(events.some((e) => e.type === "PLAYER_FINISHED" && e.seat === 0));
  assert.ok(!events.some((e) => e.type === "GAME_OVER"), "the team needs both partners home");
  assert.notEqual(s.phase, 2);
  assert.equal(rules.currentSeat(s), 1, "turn passes on");
  assert.equal(rules.isOut(s, 0), false, "a finished partner keeps their turns");
  // Play round to Red again: Green, Yellow and Blue roll something that moves nothing.
  for (let i = 0; i < 3; i++) rules.applyRoll(s, 3);
  assert.equal(rules.currentSeat(s), 0);
  assert.equal(rules.movingSeat(s, 0), 2, "Red now moves Yellow's pawns");
  rules.applyRoll(s, 6);
  const moves = rules.legalMoves(s, 6);
  assert.equal(moves.length, 4);
  assert.ok(moves.every((m) => m.seat === 2));
  rules.applyMove(s, 1);
  assert.equal(s.progress[2][1], 0, "Red brought a Yellow pawn out");
  assert.deepEqual(s.progress[0], [HOME, HOME, HOME, HOME]);
});

test("team up: the team wins when the second partner is home; ranking puts both partners first", () => {
  const s = team();
  s.progress[0] = [HOME, HOME, HOME, HOME];
  s.finish_order = [0];
  s.progress[1] = [10, 20, -1, -1];
  s.progress[3] = [40, 41, 42, 43]; // Blue is further along than Yellow
  s.progress[2] = [HOME, HOME, HOME, 54];
  s.turn_index = 0; s.phase = 1; s.last_roll = 2;
  // Red moves Yellow's last pawn home.
  const events = rules.applyMove(s, 3);
  const over = events.find((e) => e.type === "GAME_OVER");
  assert.ok(over, "both partners home ends the match");
  assert.deepEqual(over.ranking.slice(0, 2), [0, 2]);
  assert.equal(rules.winningTeam(s), 0);
  assert.equal(s.phase, 2);
});

test("team up: if a partner who has not finished leaves, the other team wins", () => {
  const s = team();
  s.progress[0] = [10, -1, -1, -1];
  const events = rules.forfeit(s, 2);
  const over = events.find((e) => e.type === "GAME_OVER");
  assert.ok(over);
  assert.equal(rules.winningTeam(s), 1);
  assert.deepEqual(new Set(over.ranking.slice(0, 2)), new Set([1, 3]));
});

test("team up: a finished partner who leaves only stops helping", () => {
  const s = team();
  s.progress[0] = [HOME, HOME, HOME, HOME];
  s.finish_order = [0];
  const events = rules.forfeit(s, 0);
  assert.ok(!events.some((e) => e.type === "GAME_OVER"));
  assert.deepEqual(s.progress[0], [HOME, HOME, HOME, HOME], "their pawns stay home");
  assert.equal(rules.isOut(s, 0), true);
  assert.equal(rules.movingSeat(s, 0), 0);
});

test("team up: the timer's auto move works for a helper and never captures a partner", () => {
  const s = team();
  s.progress[0] = [HOME, HOME, HOME, HOME];
  s.finish_order = [0];
  s.progress[2] = [5, -1, -1, -1];
  s.phase = 1; s.last_roll = 1;
  assert.equal(rules.autoMovePawn(s), 0);
});

function setup() {
  const now = 1_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, rollDie: () => 6, autoTournaments: false });
  const client = async (name) => {
    const inbox = [];
    const ws = { readyState: 1, send: (t) => inbox.push(JSON.parse(t)), close() {} };
    const conn = game.connect(ws, "127.0.0.1");
    const c = { inbox, send: (m) => conn.message(JSON.stringify(m)), last: (type) => [...inbox].reverse().find((m) => m.type === type) };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  return { client };
}

test("server: a Team Up room starts a team match and tells the apps", async () => {
  const { client } = setup();
  const players = [await client("A"), await client("B"), await client("C"), await client("D")];
  await players[0].send({ type: "CREATE_ROOM", player_count: 4, team: true });
  const created = players[0].last("ROOM_CREATED").room;
  assert.equal(created.team, true);
  for (const p of players.slice(1)) { await p.send({ type: "JOIN_ROOM", code: created.code }); await p.send({ type: "SET_READY", ready: true }); }
  await players[0].send({ type: "START_MATCH" });
  const started = players[2].last("MATCH_STARTED");
  assert.equal(started.room.team, true);
  assert.equal(started.room.state.team, true);
  assert.deepEqual(started.room.state.teams, { 0: 0, 1: 1, 2: 0, 3: 1 });
});

test("server: Team Up is ignored for 2 players, and quick match keeps team and classic searches apart", async () => {
  const { client } = setup();
  const a = await client("A");
  await a.send({ type: "CREATE_ROOM", player_count: 2, team: true });
  assert.equal(a.last("ROOM_CREATED").room.team, false);
  await a.send({ type: "LEAVE_ROOM" });
  const b = await client("B");
  await a.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await b.send({ type: "QUICK_MATCH", player_count: 4 });
  assert.notEqual(a.last("MATCHMAKING_STATUS").room.room_id, b.last("MATCHMAKING_STATUS").room.room_id);
  assert.equal(a.last("MATCHMAKING_STATUS").room.team, true);
  assert.equal(b.last("MATCHMAKING_STATUS").room.team, false);
});
