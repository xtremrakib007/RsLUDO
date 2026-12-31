"use strict";
// Tokens: every player in a room sees how the others' pawns look.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return [...this.inbox].reverse().find((m) => m.type === type) || null; }
}
function setup(store = new MemoryStore()) {
  let now = 1_000_000;
  const game = createGameServer({ store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false });
  const client = async (name, extra = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name, ...extra });
    return { ws, send };
  };
  return { game, client, advance: (ms) => { now += ms; } };
}
const looks = (room) => room.players.map((p) => p && p.look);

test("look: players in a match see each other's tokens", async () => {
  const { client } = setup();
  const a = await client("Ana"), b = await client("Ben");
  await a.send({ type: "SET_LOOK", look: "king" });
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.deepEqual(looks(b.ws.last("MATCH_STARTED").room), ["king", "classic"], "a player who never chose one wears Classic");
});

test("look: a change in the waiting room reaches everyone there", async () => {
  const { client } = setup();
  const a = await client("Ana"), b = await client("Ben");
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
  await b.send({ type: "SET_LOOK", look: "ninja" });
  assert.deepEqual(looks(a.ws.last("ROOM_SNAPSHOT").room), ["classic", "ninja"]);
});

test("look: only short plain names are taken", async () => {
  const { client } = setup();
  const a = await client("Ana");
  for (const look of ["", "<b>", "x".repeat(40), { a: 1 }, null]) {
    a.ws.inbox.length = 0;
    await a.send({ type: "SET_LOOK", look });
    assert.equal(a.ws.last("ERROR").reason, "INVALID_LOOK");
  }
});

test("look: male and female avatars reach the others and survive a restart", async () => {
  const store = new MemoryStore();
  const { game, client } = setup(store);
  const a = await client("Ana"), b = await client("Ben");
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
  await b.send({ type: "SET_LOOK", look: "classic", avatar: "f" });
  const avatars = () => a.ws.last("ROOM_SNAPSHOT").room.players.map((p) => p.avatar);
  assert.deepEqual(avatars(), [undefined, "f"]);
  await b.send({ type: "SET_LOOK", look: "king", avatar: "<b>" });
  assert.deepEqual(avatars(), [undefined, undefined], "anything else counts as not chosen");
  await b.send({ type: "SET_LOOK", look: "king", avatar: "m" });
  game.flush();
  setup(store).game.flush();
  assert.ok(store.loadItems("session").some(([, s]) => JSON.parse(s).avatar === "m"), "kept by the restarted server");
});
