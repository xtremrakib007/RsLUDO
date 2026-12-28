"use strict";
// Bots fill the empty seats of a quick match when nobody else joins in time.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const rules = require("../src/rules");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  all(type) { return this.inbox.filter((m) => m.type === type); }
}

/** Set dice for every test: the same rolls each run, so results never depend on luck. */
const DICE = [6, 3, 1, 5, 2, 6, 4, 2, 5, 1, 3, 6, 6, 2, 4, 3, 5, 1, 2, 4];
function setDice() { let i = 0; return () => DICE[i++ % DICE.length]; }

function setup(extra = {}) {
  const clockRef = extra.clockRef || { now: 1_000_000 };
  const store = extra.store || new MemoryStore();
  const game = createGameServer({
    store, clock: () => clockRef.now, rateLimits: false, rollTimeoutMs: 10_000, moveTimeoutMs: 15_000,
    animationGrace: false, presenceDelayMs: 0, autoTournaments: false, rollDie: setDice(), randomInt: () => 0, ...extra,
  });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = {
      ws, conn, name,
      send: (msg) => conn.message(JSON.stringify(msg)),
      get id() { return ws.last("AUTH_OK")?.player_id || ws.last("WELCOME").player_id; },
    };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  /** Moves the clock on in one-second ticks, like the real server. */
  const advance = (ms) => {
    for (let left = ms; left > 0; left -= 1000) { clockRef.now += Math.min(1000, left); game.tick(); }
  };
  return { game, store, client, advance, clockRef };
}
const actionId = () => crypto.randomBytes(8).toString("hex");
const bots = (room) => room.players.filter((p) => p && p.bot);

test("bots: a lone quick-match search gets a bot after 20 seconds and the match starts", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  const searching = a.ws.last("MATCHMAKING_STATUS");
  assert.equal(searching.status, "SEARCHING");
  assert.equal(searching.room.bot_fill_ms, 20_000, "the app is told when bots come");
  assert.equal(searching.room.bot_fill_ms_left, 20_000);
  advance(19_000);
  assert.equal(a.ws.last("MATCH_STARTED"), null, "still searching before 20 seconds");
  advance(1_000);
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started, "the match starts at 20 seconds");
  const [bot] = bots(started.room);
  assert.ok(bot, "a bot took the empty seat");
  assert.match(bot.display_name, / \(Bot\)$/, "bots say they are bots");
  assert.equal(bot.connected, true);
  assert.equal(started.room.players.filter((p) => p && !p.bot)[0].display_name, "Ana");
  await a.send({ type: "ONLINE_PLAYERS" });
  const presence = a.ws.last("PRESENCE");
  assert.equal(presence.online_count, 1, "bots are not counted as online players");
  assert.deepEqual(presence.players, [], "nor listed");
  assert.deepEqual(presence.modes, { classic: 1, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 });
});

test("bots: a second player joining in time plays without bots", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(15_000);
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started);
  assert.equal(bots(started.room).length, 0);
});

test("bots: a four-player search keeps the people it found and fills the rest with bots", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 4 });
  advance(10_000);
  await b.send({ type: "QUICK_MATCH", player_count: 4 });
  advance(10_000);
  const started = b.ws.last("MATCH_STARTED");
  assert.ok(started, "the 20 seconds count from when the search started");
  assert.equal(bots(started.room).length, 2);
  assert.equal(new Set(started.room.players.map((p) => p.display_name)).size, 4, "every bot has its own name");
  assert.deepEqual(started.room.players.map((p) => p.seat).sort(), [0, 1, 2, 3]);
});

test("bots: no bots while a searching player is offline; they come once that seat is free again", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 4 });
  await b.send({ type: "QUICK_MATCH", player_count: 4 });
  advance(15_000);
  b.conn.close();
  advance(10_000);
  assert.equal(a.ws.last("MATCH_STARTED"), null, "Ben may still come back within his 20 seconds");
  advance(11_000);
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started, "Ben's seat was freed and bots filled the room");
  assert.equal(bots(started.room).length, 3);
  assert.equal(b.ws.last("MATCH_STARTED"), null);
});

test("bots: friends' rooms and Team Up parties never get bots", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  const c = await client("Cal");
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await c.send({ type: "CREATE_PARTY" });
  assert.equal(a.ws.last("ROOM_CREATED").room.bot_fill_ms, 0);
  advance(5 * 60_000);
  assert.equal(a.ws.last("MATCH_STARTED"), null);
  assert.equal(c.ws.last("MATCH_STARTED"), null);
});

test("bots: a Team Up pair searching together gets two bots as opponents", async () => {
  const { client, advance } = setup();
  const leader = await client("Ana");
  const friend = await client("Ben");
  await leader.send({ type: "CREATE_PARTY" });
  await friend.send({ type: "JOIN_ROOM", code: leader.ws.last("ROOM_CREATED").room.code });
  advance(60_000); // waiting for the partner does not count
  await leader.send({ type: "PARTY_SEARCH" });
  advance(19_000);
  assert.equal(leader.ws.last("MATCH_STARTED"), null, "the 20 seconds start when the pair starts searching");
  advance(1_000);
  const started = leader.ws.last("MATCH_STARTED");
  assert.ok(started);
  assert.equal(started.room.team, true);
  const seatOf = (name) => started.room.players.find((p) => p.display_name === name).seat;
  assert.equal(seatOf("Ana") % 2, seatOf("Ben") % 2, "the friends stay partners");
  const botSeats = bots(started.room).map((p) => p.seat);
  assert.equal(botSeats.length, 2);
  assert.equal(botSeats[0] % 2, botSeats[1] % 2, "the bots are the other team");
  assert.notEqual(botSeats[0] % 2, seatOf("Ana") % 2);
});

test("bots: a lone Team Up search gets a bot partner and two bot opponents", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  advance(20_000);
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started);
  assert.equal(started.room.team, true);
  assert.equal(bots(started.room).length, 3);
  assert.equal(started.room.state.team, true);
});

test("bots: bots roll and move on their own, before their timer, and never time out", async () => {
  const { game, client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 4 });
  advance(20_000);
  const room = game._internals.rooms.get(a.ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === a.id).seat;
  // Ana plays her own turns at once (so she never times out and leaves); the bots play themselves.
  for (let second = 0; second < 180 && room.status === "PLAYING"; second++) {
    while (room.status === "PLAYING" && room.state.seats[room.state.turn_index] === mySeat) {
      if (room.state.phase === 0) await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
      else await a.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: rules.legalMoves(room.state, room.state.last_roll)[0].pawn });
    }
    advance(1000);
  }
  const events = a.ws.all("MATCH_EVENT");
  const botSeats = new Set(bots(a.ws.last("MATCH_STARTED").room).map((p) => p.seat));
  const botRolls = events.filter((m) => !m.auto && m.events.some((e) => e.type === "ROLLED" && botSeats.has(e.seat)));
  assert.ok(botRolls.length >= 10, "bots rolled many times: " + botRolls.length);
  assert.ok(events.every((m) => !m.auto || !botSeats.has(m.auto_seat)), "the timer never had to play for a bot");
  const botMoves = events.filter((m) => !m.auto && m.events.some((e) => e.type === "PAWN_MOVED"));
  assert.ok(botMoves.length > 0, "bots moved pawns");
  assert.ok(!events.some((m) => m.events.some((e) => e.type === "PLAYER_FORFEITED" && botSeats.has(e.seat))), "no bot forfeited");
  assert.equal(room.status === "PLAYING" || room.status === "COMPLETED", true);
});

test("bots: a bot waits for the apps to show the last turn, then pauses 0.6 to 1.4 seconds", async () => {
  const { game, client, advance, clockRef } = setup({ animationGrace: true, rollDie: () => 3 });
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(20_000);
  const room = game._internals.rooms.get(a.ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === a.id).seat;
  room.state.turn_index = room.state.seats.indexOf(mySeat);
  room.state.phase = 0;
  // Ana rolls a 3 with every pawn at home: no move, so it is the bot's turn.
  await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
  assert.equal(a.ws.last("MATCH_EVENT").events.at(-1).type, "NO_MOVES");
  const shownMs = 1400 + 700; // dice + "no moves" banner
  const wait = room.bot_due - clockRef.now;
  assert.ok(wait >= shownMs + 600 && wait <= shownMs + 1400, "bot waits " + wait + " ms");
  const sequence = room.state.sequence;
  advance(shownMs);
  assert.equal(room.state.sequence, sequence, "the bot waits while the apps show Ana's roll");
  advance(2000);
  assert.ok(room.state.sequence > sequence, "then it rolls");
  assert.equal(a.ws.last("MATCH_EVENT").auto, undefined, "the bot rolled itself, not the timer");
});

test("bots: when the last person leaves, the match ends and the bots are gone", async () => {
  const { game, client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 4 });
  advance(20_000);
  const roomId = a.ws.last("MATCH_STARTED").room.room_id;
  await a.send({ type: "LEAVE_ROOM" });
  const room = game._internals.rooms.get(roomId);
  assert.equal(room.status, "COMPLETED", "nobody is left to play for");
  assert.equal(room.state.phase, 2);
  advance(11 * 60_000);
  assert.equal(game._internals.rooms.has(roomId), false);
  assert.equal([...game._internals.players.values()].filter((p) => p.bot).length, 0, "bot sessions are forgotten");
});

test("bots: when every person has finished, the bots' places are settled at once", async () => {
  const rolls = [];
  const { game, client, advance } = setup({ rollDie: () => (rolls.length ? rolls.shift() : 3) });
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 3 });
  advance(20_000);
  const room = game._internals.rooms.get(a.ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === a.id).seat;
  // Ana is one step from home and it is her turn.
  room.state.progress[mySeat] = [56, 56, 56, 55];
  room.state.turn_index = room.state.seats.indexOf(mySeat);
  room.state.phase = 0;
  room.bot_due = null;
  rolls.push(1);
  await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
  await a.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: 3 });
  assert.equal(room.status, "COMPLETED");
  const done = a.ws.last("MATCH_COMPLETED").result;
  assert.equal(done.players.find((p) => p.player_id === a.id).place, 1);
  assert.deepEqual(done.players.map((p) => p.place).sort(), [1, 2, 3], "every place is given");
  assert.equal(done.bots, true);
  advance(1000);
});

test("bots: a win against bots counts as a game played but not as a win", async () => {
  const rolls = [];
  const { game, client, advance } = setup({ rollDie: () => (rolls.length ? rolls.shift() : 3), passwordHash: { iterations: 1 } });
  const a = await client("Ana");
  await a.send({ type: "REGISTER", email: "ana@example.com", password: "correct horse", display_name: "Ana" });
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(20_000);
  const room = game._internals.rooms.get(a.ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === a.id).seat;
  room.state.progress[mySeat] = [56, 56, 56, 55];
  room.state.turn_index = room.state.seats.indexOf(mySeat);
  room.state.phase = 0;
  room.bot_due = null;
  rolls.push(1);
  await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
  await a.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: 3 });
  assert.equal(room.status, "COMPLETED");
  const stats = a.ws.last("ACCOUNT").account.stats;
  assert.equal(stats.games_played, 1);
  assert.equal(stats.wins, 0, "beating bots does not climb the leaderboard");
});

test("bots: rematch keeps the bots ready, and a lobby left with only bots closes", async () => {
  const rolls = [];
  const { game, client, advance } = setup({ rollDie: () => (rolls.length ? rolls.shift() : 3) });
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(20_000);
  const room = game._internals.rooms.get(a.ws.last("MATCH_STARTED").room.room_id);
  const mySeat = room.seats.find((m) => m.id === a.id).seat;
  room.state.progress[mySeat] = [56, 56, 56, 55];
  room.state.turn_index = room.state.seats.indexOf(mySeat);
  room.state.phase = 0;
  room.bot_due = null;
  rolls.push(1);
  await a.send({ type: "ROLL_REQUEST", action_id: actionId() });
  await a.send({ type: "MOVE_REQUEST", action_id: actionId(), pawn_index: 3 });
  assert.equal(room.status, "COMPLETED", "Ana won; only the bot was left");
  await a.send({ type: "REMATCH" });
  const lobby = a.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(lobby.status, "LOBBY");
  const bot = bots(lobby)[0];
  assert.ok(bot, "the bot stays for the rematch");
  assert.equal(bot.ready, true);
  assert.equal(lobby.host_id, a.id, "a person hosts");
  await a.send({ type: "START_MATCH" });
  assert.equal(room.status, "PLAYING", "Ana can start the rematch with the bot");
  await a.send({ type: "LEAVE_ROOM" });
  assert.equal(room.status, "COMPLETED");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCHMAKING_STATUS").status, "SEARCHING", "Ana is free to search again");
  advance(11 * 60_000);
  assert.equal(game._internals.rooms.has(room.id), false, "the finished room with only bots is gone");
});

test("bots: matches with bots survive a server restart and the bots keep playing", async () => {
  const store = new MemoryStore();
  const clockRef = { now: 1_000_000 };
  const first = setup({ store, clockRef });
  const a = await first.client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  first.advance(20_000);
  const roomId = a.ws.last("MATCH_STARTED").room.room_id;
  first.game.flush();
  const second = setup({ store, clockRef });
  const room = second.game._internals.rooms.get(roomId);
  assert.ok(room && room.status === "PLAYING");
  const bot = room.seats.map((m) => second.game._internals.players.get(m.id)).find((p) => p.bot);
  assert.ok(bot && bot.connected, "the bot is back and connected");
  const before = room.state.sequence;
  second.advance(2 * 60_000);
  assert.ok(room.state.sequence > before, "the match went on");
  const forfeits = room.state.forfeited || [];
  assert.ok(!forfeits.includes(bot.seat), "the bot did not lose its seat for being away");
});

test("bots: botFillMs false turns bots off", async () => {
  const { client, advance } = setup({ botFillMs: false });
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCHMAKING_STATUS").room.bot_fill_ms, 0);
  advance(60_000);
  assert.equal(a.ws.last("MATCH_STARTED"), null);
});

test("bots: bots cannot be invited", async () => {
  const { game, client, advance } = setup();
  const a = await client("Ana");
  const c = await client("Cal");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  advance(20_000);
  const botId = bots(a.ws.last("MATCH_STARTED").room)[0].player_id;
  await c.send({ type: "CREATE_ROOM", player_count: 2 });
  await c.send({ type: "INVITE_PLAYER", player_id: botId });
  assert.equal(c.ws.last("ERROR").reason, "PLAYER_OFFLINE");
  assert.equal(game._internals.players.get(botId).bot, true);
});

test("bots: a Quick mode search gets bots too, and they play Quick mode", async () => {
  const { client, advance } = setup();
  const a = await client("Ana");
  await a.send({ type: "QUICK_MATCH", player_count: 3, quick_game: true });
  advance(20_000);
  const started = a.ws.last("MATCH_STARTED");
  assert.ok(started);
  assert.equal(started.room.quick_game, true);
  assert.equal(bots(started.room).length, 2);
  advance(60_000);
  assert.ok(a.ws.all("MATCH_EVENT").length > 5, "the match goes on with the bots");
});
