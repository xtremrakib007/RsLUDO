"use strict";
// Snakes & Ladders online: the rules, and whole matches through the server.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const rules = require("../src/rules");
const snakes = require("../src/snakes");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

const classic = snakes.BOARDS.find((b) => b.id === "classic");
const fresh = (seats = [0, 2]) => rules.freshState(seats, { snakes: classic });
const types = (events) => events.map((e) => e.type);

test("snakes: the boards are the ones in the app", () => {
  const source = fs.readFileSync(path.join(__dirname, "../../scripts/core/snakes_ladders/snl_boards.gd"), "utf8");
  const pairs = (text) => Object.fromEntries([...text.matchAll(/(\d+): (\d+)/g)].map((m) => [m[1], Number(m[2])]));
  const app = [...source.matchAll(/create\("(\w+)", "([^"]+)", "[^"]*",\s*\{([^}]*)\},\s*\{([^}]*)\}\)/g)]
    .map((m) => ({ id: m[1], title: m[2], ladders: pairs(m[3]), snakes: pairs(m[4]) }));
  assert.equal(app.length, 5);
  assert.deepEqual(JSON.parse(JSON.stringify(snakes.BOARDS)), app);
});

test("snakes: ladders go up, snakes go down, and passing them does nothing", () => {
  const s = fresh();
  assert.deepEqual(rules.applyRoll(s, 4).slice(1), [{ type: "PAWN_MOVED", seat: 0, pawn: 0, from: 0, to: 4 }, { type: "LADDER_CLIMB", seat: 0, from: 4, to: 25 }]);
  assert.equal(rules.currentSeat(s), 2);
  s.positions[2] = 24;
  assert.deepEqual(types(rules.applyRoll(s, 3)), ["ROLLED", "PAWN_MOVED", "SNAKE_SLIDE"]);
  assert.equal(s.positions[2], 5);
  assert.deepEqual(types(rules.applyRoll(s, 5)), ["ROLLED", "PAWN_MOVED"]);
  assert.equal(s.positions[0], 30, "over the snake at 27");
});

test("snakes: a six rolls again, three sixes end the turn, and 100 needs an exact roll", () => {
  const s = fresh();
  rules.applyRoll(s, 6); rules.applyRoll(s, 6);
  assert.deepEqual([rules.currentSeat(s), s.positions[0]], [0, 12]);
  assert.deepEqual(types(rules.applyRoll(s, 6)), ["ROLLED", "THREE_SIXES"]);
  assert.deepEqual([rules.currentSeat(s), s.positions[0]], [2, 12]);
  s.positions[2] = 97;
  assert.deepEqual(types(rules.applyRoll(s, 4)), ["ROLLED", "NO_MOVES"]);
  s.turn_index = 1;
  assert.deepEqual(types(rules.applyRoll(s, 3)), ["ROLLED", "PAWN_MOVED", "PLAYER_FINISHED", "GAME_OVER"]);
  assert.deepEqual(rules.ranking(s), [2, 0]);
  assert.throws(() => rules.applyRoll(s, 1), /ROLL_NOT_ALLOWED/);
});

test("snakes: three players play on for the places, and who leaves comes last", () => {
  const s = fresh([0, 1, 2, 3]);
  Object.assign(s.positions, { 0: 94, 1: 50, 2: 60, 3: 80 });
  assert.ok(!types(rules.applyRoll(s, 6)).includes("GAME_OVER"));
  assert.equal(rules.currentSeat(s), 1, "a six on 100 does not roll again");
  assert.throws(() => rules.applyMove(s, 0), /MOVE_NOT_ALLOWED/);
  rules.forfeit(s, 3);
  assert.equal(s.positions[3], 0);
  const end = rules.forfeit(s, 1);
  assert.deepEqual(end.at(-1).ranking, [0, 2, 1, 3]);
});

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return [...this.inbox].reverse().find((m) => m.type === type) || null; }
}
function setup(options = {}) {
  let now = 1_800_000_000_000, seed = 7, action = 0;
  const game = createGameServer({
    store: new MemoryStore(), clock: () => now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false,
    rollDie: () => { seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + (Math.floor(seed / 65536) % 6); }, ...options,
  });
  const client = async (name, hello = { six_arms: true, snakes_ladders: true }) => {
    const ws = new FakeSocket(), conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    c.roll = () => c.send({ type: "ROLL_REQUEST", action_id: String(++action).padStart(16, "0") });
    await c.send({ type: "HELLO", display_name: name, ...hello });
    c.id = ws.last("WELCOME").player_id;
    return c;
  };
  return { game, client, advance: (ms) => { now += ms; game.tick(); } };
}

test("snakes: a random match is played to the end by rolling only, then a rematch", async () => {
  const { client } = setup({ pickBoard: () => 2 });
  const a = await client("Ana"), b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 2, snakes_game: true });
  const kill = await client("Kim");
  await kill.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(kill.ws.last("MATCH_STARTED"), null, "a Ludo search does not join a Snakes search");
  await b.send({ type: "QUICK_MATCH", player_count: 2, snakes_game: true });
  const { room } = a.ws.last("MATCH_STARTED");
  assert.equal(room.snakes_game, true);
  assert.equal(room.state.board.id, "long_snakes");
  assert.deepEqual(room.state.positions, { 0: 0, 2: 0 });
  await a.send({ type: "ONLINE_PLAYERS" });
  assert.equal(a.ws.last("PRESENCE").modes.snakes_ladders, 2);
  for (let i = 0; i < 2000 && !a.ws.last("MATCH_COMPLETED"); i++) {
    const state = (a.ws.last("MATCH_EVENT") || { room }).room.state;
    await (state.seats[state.turn_index] === 0 ? a : b).roll();
    assert.equal(a.ws.last("ERROR"), null);
  }
  const { result } = a.ws.last("MATCH_COMPLETED");
  assert.equal(result.mode, "snakes_ladders");
  assert.equal(result.players.find((p) => p.place === 1).coins > 0, true);
  await a.send({ type: "REMATCH" });
  const again = a.ws.last("ROOM_SNAPSHOT").room;
  assert.deepEqual([again.status, again.snakes_game], ["LOBBY", true]);
});

test("snakes: bots fill empty seats and play, and late rolls happen by themselves", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 4, snakes_game: true });
  advance(20_000);
  assert.equal(a.ws.last("MATCH_STARTED").room.players.filter((p) => p.bot).length, 3);
  for (let i = 0; i < 60; i++) advance(1000);
  assert.ok(a.ws.inbox.some((m) => m.type === "MATCH_EVENT" && m.auto && m.auto_step === "roll"), "Ana's roll");
  assert.ok(new Set(a.ws.inbox.flatMap((m) => m.events || []).filter((e) => e.type === "ROLLED").map((e) => e.seat)).size === 4);
});

test("snakes: older apps are told to update, and five players are refused", async () => {
  const { client } = setup();
  const a = await client("Ana"), old = await client("Old", { six_arms: true });
  await a.send({ type: "CREATE_ROOM", player_count: 6, snakes_game: true });
  assert.equal(a.ws.last("ERROR").reason, "INVALID_PLAYER_COUNT");
  await a.send({ type: "CREATE_ROOM", player_count: 2, snakes_game: true });
  await old.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
  assert.equal(old.ws.last("ERROR").reason, "UPDATE_NEEDED");
});
