"use strict";
// The server stops without any warning, as Cloudflare does: nothing the players saw is lost.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { readAll } = require("../src/records");
const { READY } = require("../src/live_saver");
const { createGameServer } = require("../src/game_server");
const { MemoryStore, JsonStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return this.inbox.filter((m) => m.type === type).pop() || null; }
}
const newId = () => crypto.randomBytes(16).toString("hex");
let now = 1_700_000_000_000;

function start(store, extra = {}) {
  const game = createGameServer({ store, clock: () => now, rateLimits: false, animationGrace: false, autoTournaments: false, presenceDelayMs: 0, ...extra });
  const client = async (name, hello = {}, ip = "127.0.0.1") => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, ip);
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    if (ws.last("WELCOME")) Object.assign(c, { id: ws.last("WELCOME").player_id, token: ws.last("WELCOME").reconnect_token });
    return c;
  };
  return { game, client };
}
/** The store the live server uses, on Node's own SQLite. */
async function sqlStore() {
  const { DatabaseSync } = require("node:sqlite");
  const { SqlStore } = await import("../cloudflare/sql_store.js");
  const db = new DatabaseSync(":memory:");
  const writes = [];
  const sql = { exec(text, ...values) { if (!text.startsWith("SELECT") && !text.startsWith("CREATE")) writes.push(text); const rows = db.prepare(text).all(...values); return { toArray: () => rows }; } };
  return { store: new SqlStore(sql), writes };
}
/** Plays `steps` rolls and moves; returns the last event a player saw. */
async function play(people, steps) {
  let seen = null;
  for (let i = 0; i < steps; i++) {
    const room = seen ? seen.room : people[0].ws.last("MATCH_STARTED").room;
    const { state } = room;
    const id = room.players.find((p) => p.seat === state.seats[state.turn_index]).player_id;
    const actor = people.find((p) => p.id === id);
    if (state.phase === 0) await actor.send({ type: "ROLL_REQUEST", action_id: newId() });
    else for (let pawn = 0; pawn < 4 && actor.ws.last("MATCH_EVENT").sequence === state.sequence; pawn++) await actor.send({ type: "MOVE_REQUEST", action_id: newId(), pawn_index: pawn });
    seen = actor.ws.last("MATCH_EVENT");
  }
  return seen;
}

for (const kind of ["memory", "files", "the live server's SQLite"]) {
  test(`stopped right after a roll, it goes on from exactly there (${kind})`, async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-"));
    const store = kind === "memory" ? new MemoryStore() : kind === "files" ? new JsonStore(dir) : (await sqlStore()).store;
    const s = start(store);
    const people = [await s.client("Ann"), await s.client("Bob")];
    for (const p of people) await p.send({ type: "QUICK_MATCH", player_count: 2 });
    for (const steps of [1, 2, 6]) {
      const seen = await play(people, steps);
      // No tick, no flush: only what was written on the way.
      const next = start(kind === "files" ? new JsonStore(dir) : store);
      const back = await next.client("Ann", { reconnect_token: people[0].token });
      const { room } = back.ws.last("RESYNC");
      assert.equal(back.id, people[0].id);
      assert.deepEqual(room.state, seen.room.state, "the very step the players saw");
      assert.equal(back.ws.last("WELCOME").restarted, true, "and the app can say so");
      const again = await next.client("Ann", { reconnect_token: people[0].token });
      assert.equal(again.ws.last("WELCOME").restarted, undefined, "once");
      assert.equal(next.game.health().roll_response.this_hour.rejoins, 1);
    }
    fs.rmSync(dir, { recursive: true, force: true });
  });
}

test("a finished match is finished after a restart, and paid once", async () => {
  const store = new MemoryStore();
  const s = start(store);
  const ann = await s.client("Ann"), bob = await s.client("Bob");
  await ann.send({ type: "REGISTER", email: "ann@example.com", password: "long enough 1", display_name: "Ann" });
  for (const p of [ann, bob]) await p.send({ type: "QUICK_MATCH", player_count: 2 });
  await bob.send({ type: "FORFEIT" });
  assert.ok(ann.ws.last("MATCH_COMPLETED"));
  const paid = readAll(store, "accounts")[0].stats;
  const next = start(store);
  for (let i = 0; i < 200; i++) { now += 1000; next.game.tick(); }
  assert.equal(readAll(store, "history").length, 1);
  assert.deepEqual(readAll(store, "accounts")[0].stats, paid);
});

test("a match saved by the server before this one is taken over", async () => {
  const store = new MemoryStore();
  const s = start(store);
  const people = [await s.client("Ann"), await s.client("Bob")];
  for (const p of people) await p.send({ type: "QUICK_MATCH", player_count: 2 });
  const seen = await play(people, 3);
  const read = (kind) => store.loadItems(kind).map(([, text]) => JSON.parse(text));
  // As it was: one document. Older items lying around do not count then.
  const old = { version: 1, saved_at: now, sessions: read("session"), rooms: read("room") };
  const upgrade = new MemoryStore();
  upgrade.save("live", old);
  upgrade.saveItems("room", [["stale", JSON.stringify({ ...old.rooms[0], id: "stale" })]], []);
  const next = start(upgrade);
  assert.deepEqual((await next.client("Bob", { reconnect_token: people[1].token })).ws.last("RESYNC").room.state, seen.room.state);
  assert.deepEqual(upgrade.loadItems("room").map(([id]) => id), [old.rooms[0].id], "moved over, the stale one is gone");
  assert.equal(upgrade.load("live", null), null, "and never read again");
  assert.ok((await start(upgrade).client("Ann", { reconnect_token: people[0].token })).ws.last("RESYNC"));
});

test("a roll writes one small row, and a quiet server nothing", async () => {
  const { store, writes } = await sqlStore();
  const s = start(store);
  const people = [];
  for (let i = 0; i < 40; i++) { const p = await s.client("P" + i); await p.send({ type: "QUICK_MATCH", player_count: 4 }); people.push(p); }
  s.game.tick();
  writes.length = 0;
  await play(people.slice(0, 4), 1);
  assert.equal(writes.length, 1, "only this match: " + writes);
  s.game.tick(); s.game.tick();
  assert.equal(writes.length, 1, "nothing else has changed");
});

test("rooms and players that are gone are removed from the store", async () => {
  const store = new MemoryStore();
  const s = start(store);
  const ann = await s.client("Ann");
  await ann.send({ type: "CREATE_ROOM", player_count: 2 });
  s.game.tick();
  assert.equal(store.loadItems("room").length, 1);
  await ann.send({ type: "LEAVE_ROOM" });
  ann.conn.close();
  s.game.tick();
  assert.equal(store.loadItems("room").length, 0);
  now += 25 * 3_600_000;
  s.game.tick(); s.game.tick();
  assert.deepEqual(store.itemIds("session"), [READY]);
});

test("after a restart many phones behind one address get in; one room cannot flood the server", async () => {
  const s = start(new MemoryStore(), { rateLimits: true });
  const people = [];
  for (let i = 0; i < 300; i++) people.push(await s.client("P" + i, {}, "10.0.0.1"));
  assert.ok(people.every((p) => p.id), "all greeted");
  const [ann, bob, cat, dan] = people;
  await ann.send({ type: "CREATE_ROOM", player_count: 4 });
  const { code } = ann.ws.last("ROOM_CREATED").room;
  for (const p of [bob, cat, dan]) await p.send({ type: "JOIN_ROOM", code });
  now += 11_000;
  for (const p of [ann, bob, cat, dan]) for (const type of ["SET_READY", "ONLINE_PLAYERS", "SET_LOOK"]) for (let i = 0; i < 36; i++) await p.send({ type, ready: true, look: "king" });
  assert.equal(dan.ws.last("ERROR")?.reason, "RATE_LIMITED", "the room used up its share");
  await people[10].send({ type: "PING" });
  assert.ok(people[10].ws.last("PONG"), "others do not notice");
  await dan.send({ type: "RESYNC_REQUEST" });
  assert.ok(dan.ws.last("RESYNC"), "and the match itself always gets through");
});
