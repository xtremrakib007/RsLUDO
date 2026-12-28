"use strict";
// Live player counts per game mode for the app's "Select game" picker.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup() {
  let now = 1_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false });
  const client = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  const modes = async (c) => { await c.send({ type: "ONLINE_PLAYERS" }); return c.ws.last("PRESENCE").modes; };
  return { game, client, modes };
}

test("modes: nobody playing gives zero for every mode", async () => {
  const { client, modes } = setup();
  const a = await client("Ana");
  assert.deepEqual(await modes(a), { classic: 0, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 });
});

test("modes: players searching, waiting in rooms and playing are counted by mode", async () => {
  const { client, modes } = setup();
  const watcher = await client("Watcher");
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.deepEqual(await modes(watcher), { classic: 1, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 }, "a classic search counts");
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCH_STARTED") !== null, true, "the two-player match started");
  assert.deepEqual(await modes(watcher), { classic: 2, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 }, "a classic match counts both players");
  const c = await client("Cal");
  await c.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  const d = await client("Dee");
  await d.send({ type: "CREATE_ROOM", player_count: 4, team: true });
  assert.deepEqual(await modes(watcher), { classic: 2, team_up: 2, quick: 0, kill: 0, snakes_ladders: 0 }, "a Team Up search and a Team Up friends' room count as Team Up");
});

test("modes: a Team Up party with a friend counts both partners", async () => {
  const { client, modes } = setup();
  const watcher = await client("Watcher");
  const leader = await client("Ana");
  const friend = await client("Ben");
  await leader.send({ type: "CREATE_PARTY" });
  await friend.send({ type: "JOIN_ROOM", code: leader.ws.last("ROOM_CREATED").room.code });
  assert.deepEqual(await modes(watcher), { classic: 0, team_up: 2, quick: 0, kill: 0, snakes_ladders: 0 });
});

test("modes: players who leave or go offline stop counting", async () => {
  const { game, client, modes } = setup();
  const watcher = await client("Watcher");
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "CREATE_ROOM", player_count: 3 });
  await b.send({ type: "QUICK_MATCH", player_count: 4 });
  assert.deepEqual(await modes(watcher), { classic: 2, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 });
  await a.send({ type: "LEAVE_ROOM" });
  assert.deepEqual(await modes(watcher), { classic: 1, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 }, "leaving a room");
  b.conn.close();
  game.broadcastPresence();
  assert.deepEqual(watcher.ws.last("PRESENCE").modes, { classic: 0, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 }, "going offline");
});

test("modes: counts reach everyone when a room changes", async () => {
  const { client } = setup();
  const watcher = await client("Watcher");
  const a = await client("Ana");
  watcher.ws.inbox.length = 0;
  await a.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await new Promise((resolve) => setTimeout(resolve, 5));
  assert.deepEqual(watcher.ws.last("PRESENCE").modes, { classic: 0, team_up: 1, quick: 0, kill: 0, snakes_ladders: 0 }, "the watcher got new counts without asking");
});

test("modes: Quick mode searches and rooms count as Quick", async () => {
  const { client, modes } = setup();
  const watcher = await client("Watcher");
  const a = await client("Ana");
  const b = await client("Ben");
  await a.send({ type: "QUICK_MATCH", player_count: 2, quick_game: true });
  await b.send({ type: "CREATE_ROOM", player_count: 3, quick_game: true });
  assert.deepEqual(await modes(watcher), { classic: 0, team_up: 0, quick: 2, kill: 0, snakes_ladders: 0 });
});
