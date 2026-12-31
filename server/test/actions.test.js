"use strict";
// Rolls and moves that arrive twice, late or out of turn, and the speed count in /health.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { createLatency } = require("../src/latency");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return this.inbox.filter((m) => m.type === type).pop() || null; }
}
const newId = () => crypto.randomBytes(16).toString("hex");

async function match() {
  let now = 1_700_000_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: false, animationGrace: false, autoTournaments: false, presenceDelayMs: 0 });
  const people = [];
  for (const name of ["Ann", "Bob"]) {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name });
    await send({ type: "QUICK_MATCH", player_count: 2 });
    people.push({ ws, send, id: ws.last("WELCOME").player_id });
  }
  const room = [...game._internals.rooms.values()].find((r) => r.status === "PLAYING");
  const actor = () => { const seat = room.state.seats[room.state.turn_index]; return people.find((p) => p.id === room.seats.find((m) => m.seat === seat).id); };
  return { game, room, people, actor, advance: (ms) => { now += ms; game.tick(); } };
}

test("a roll sent again gets its first answer, also after the turn has passed", async () => {
  const s = await match();
  // Roll until a turn ends with that roll: no pawn can leave without a six.
  let ann, id, before;
  do {
    ann = s.actor(); id = newId(); before = s.room.state.sequence;
    if (s.room.state.phase === 1) { await ann.send({ type: "MOVE_REQUEST", action_id: id, pawn_index: 0 }); continue; }
    await ann.send({ type: "ROLL_REQUEST", action_id: id });
  } while (s.actor() === ann);
  const first = ann.ws.last("MATCH_EVENT");
  assert.equal(first.action_id, id, "the answer names the roll");
  const state = structuredClone(s.room.state);
  await ann.send({ type: "ROLL_REQUEST", action_id: id, sequence: before });
  const again = ann.ws.last("MATCH_EVENT");
  assert.equal(again.duplicate, true);
  assert.equal(again.action_id, id);
  assert.deepEqual(again.events, first.events, "the same dice");
  assert.deepEqual(s.room.state, state, "and nothing was played twice");
  assert.equal(s.game.health().roll_response.this_hour.retries, 1);
});

test("a late copy the server never saw cannot play a later step", async () => {
  const s = await match();
  const ann = s.actor();
  await ann.send({ type: "ROLL_REQUEST", action_id: newId(), sequence: s.room.state.sequence + 1 });
  assert.equal(ann.ws.last("ERROR").reason, "STALE_ACTION");
  assert.equal(s.room.state.sequence, 0);
  assert.equal(s.game.health().roll_response.this_hour.stale, 1);
  await ann.send({ type: "ROLL_REQUEST", action_id: newId(), sequence: 0 });
  assert.equal(s.room.state.sequence, 1, "the right step is played");
});

test("refusals name the action; the timer's own rolls name none", async () => {
  const s = await match();
  const bob = s.people.find((p) => p !== s.actor());
  const id = newId();
  await bob.send({ type: "ROLL_REQUEST", action_id: id });
  assert.deepEqual([bob.ws.last("ERROR").reason, bob.ws.last("ERROR").request, bob.ws.last("ERROR").action_id], ["NOT_YOUR_TURN", "ROLL_REQUEST", id]);
  await bob.send({ type: "ROLL_REQUEST", action_id: "<script>" });
  assert.equal(bob.ws.last("ERROR").action_id, undefined, "nothing odd is sent back");
  s.advance(60_000);
  assert.equal(bob.ws.last("MATCH_EVENT").auto, true);
  assert.equal(bob.ws.last("MATCH_EVENT").action_id, undefined);
});

test("roll times are counted by the hour, without names", () => {
  let now = 0;
  const latency = createLatency({ clock: () => now });
  assert.equal(latency.view().this_hour.p95_ms, null);
  for (let i = 0; i < 98; i++) latency.add(90);
  latency.add(700); latency.add(2500);
  for (const bad of [-1, 1.5, "90", null, undefined, 1e9, NaN]) latency.add(bad);
  assert.deepEqual(latency.view().this_hour, { rolls: 100, p50_ms: 100, p95_ms: 100, p99_ms: 750, retries: 0, stale: 0, rejoins: 0 });
  now += 3_600_000;
  assert.equal(latency.view().last_hour.rolls, 100);
  assert.equal(latency.view().this_hour.rolls, 0);
  now += 2 * 3_600_000;
  assert.equal(latency.view().last_hour, null);
});
