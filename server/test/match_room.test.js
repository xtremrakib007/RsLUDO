"use strict";
// One match on its own (src/match_room.js): sleep, restart, tickets, and the result handed over once.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { MemoryStore } = require("../src/store");
const { createMatchRoom } = require("../src/match_room");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; this.closed = null; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close(code) { this.readyState = 3; this.closed = code; }
  last(type) { return this.inbox.filter((m) => m.type === type).pop() || null; }
}
const hash = (t) => crypto.createHash("sha256").update(t).digest("hex");
const newId = () => crypto.randomBytes(16).toString("hex");

function lab({ bots = 0, players = 2, ...options } = {}) {
  const l = { now: 1_700_000_000_000, store: new MemoryStore(), results: [], down: false, players: [] };
  const seats = players === 2 ? [0, 2] : [0, 1, 2, 3];
  for (let i = 0; i < players; i++) l.players.push({ id: "p" + i, name: "P" + i, seat: seats[i], ticket: "ticket-" + i, bot: i >= players - bots });
  l.setup = { match_id: "m1", players: l.players.map(({ ticket, ...p }) => ({ ...p, ticket_hash: hash(ticket) })) };
  l.wake = (sockets = []) => { l.room = createMatchRoom({ store: l.store, clock: () => l.now, animationGrace: false, sockets, deliver: async (r) => { if (l.down) throw Error("down"); l.results.push(r.match_id); }, ...options }); return l.room; };
  l.join = async (i, ticket = "ticket-" + i) => {
    const ws = new FakeSocket();
    const conn = l.room.connect(ws, "1.1.1.1");
    const c = { ws, conn, id: "p" + i, send: (m) => c.conn.message(JSON.stringify(m)) };
    await c.send({ type: "HELLO", reconnect_token: ticket, display_name: "Someone else" });
    return c;
  };
  /** Asleep and awake again: the memory is gone, the connections are not. */
  l.sleep = (people, pings = true) => {
    const sockets = people.map((c) => { const ws = new FakeSocket(); ws.inbox = c.ws.inbox; c.ws = ws; return { ws, id: c.id, last_rx: l.now, pings }; });
    l.wake(sockets);
    for (const c of people) c.conn = l.room.connect(c.ws, "1.1.1.1");
  };
  l.state = () => [...l.room.game._internals.rooms.values()][0];
  l.step = async (people) => {
    const { state } = l.state();
    const member = l.state().seats.find((m) => m.seat === state.seats[state.turn_index]);
    const actor = people.find((c) => c.id === member.id);
    const at = state.sequence;
    if (state.phase === 0) return actor.send({ type: "ROLL_REQUEST", action_id: newId(), sequence: at });
    for (let pawn = 0; pawn < 4 && l.state().state.sequence === at; pawn++) await actor.send({ type: "MOVE_REQUEST", action_id: newId(), pawn_index: pawn });
  };
  l.wake();
  l.room.create(l.setup);
  return l;
}
const stored = (l) => JSON.parse(l.store.loadItems("room")[0][1]);

test("only tickets get in, for their own seat, and only match messages are answered", async () => {
  const l = lab();
  const stranger = await l.join(0, "guess");
  assert.equal(stranger.ws.last("ERROR").reason, "TICKET_INVALID");
  assert.equal(stranger.ws.closed, 4401);
  const nobody = new FakeSocket();
  await l.room.connect(nobody, "x").message(JSON.stringify({ type: "ROLL_REQUEST", action_id: newId() }));
  assert.equal(nobody.last("ERROR").reason, "AUTH_REQUIRED");
  const a = await l.join(0);
  assert.equal(a.ws.last("WELCOME").player_id, "p0");
  assert.equal(a.ws.last("RESYNC").room.status, "PLAYING");
  assert.equal(a.ws.last("RESYNC").room.players[0].display_name, "P0", "the name comes from the hub");
  for (const type of ["CREATE_ROOM", "QUICK_MATCH", "LOGIN", "REMATCH", "ONLINE_PLAYERS"]) {
    await a.send({ type });
    assert.equal(a.ws.last("ERROR").reason, "UNKNOWN_COMMAND", type);
  }
  assert.ok(!JSON.stringify(l.store).includes("ticket-0"), "tickets are not kept, only their hash");
});

test("opening the same match twice changes nothing; another match is refused", () => {
  const l = lab();
  const before = JSON.stringify(stored(l));
  assert.deepEqual(l.room.create(l.setup), { created: false });
  assert.equal(JSON.stringify(stored(l)), before);
  assert.throws(() => l.room.create({ ...l.setup, match_id: "m2" }), /OTHER_MATCH/);
});

test("asleep between every two steps, a whole match plays on for connected players", async () => {
  const l = lab();
  const people = [await l.join(0), await l.join(1)];
  let steps = 0;
  while (l.state().status === "PLAYING" && steps++ < 5000) {
    l.sleep(people);
    const deadline = l.state().turn_deadline;
    assert.equal(deadline, stored(l).turn_deadline, "sleep does not move the turn clock");
    l.now += 1000;
    await l.step(people);
  }
  assert.equal(l.state().status, "COMPLETED");
  const seen = people[0].ws.inbox.filter((m) => m.type === "MATCH_EVENT").map((m) => m.sequence);
  assert.deepEqual(seen, seen.map((_, i) => i + 1), "every step once and in order");
  // (`step` tries pawns until one may move)
  assert.deepEqual(people.flatMap((c) => c.ws.inbox).filter((m) => m.type === "ERROR" && m.reason !== "ILLEGAL_MOVE"), []);
  assert.deepEqual(l.results, ["m1"]);
});

test("time runs out also when it slept until then", async () => {
  const l = lab();
  const people = [await l.join(0), await l.join(1)];
  const due = l.room.nextDue();
  assert.equal(due, l.now + 10_000);
  l.now = due;
  l.sleep(people);
  await l.room.tick();
  assert.equal(people[0].ws.last("MATCH_EVENT").auto, true);
  assert.ok(l.room.nextDue() > l.now);
});

test("chat and who listens to voice are still there after a sleep", async () => {
  const l = lab();
  const [a, b] = [await l.join(0), await l.join(1)];
  await a.send({ type: "CHAT_SEND", text: "hello" });
  await b.send({ type: "VOICE_STATE", listening: true });
  await a.send({ type: "VOICE_STATE", mic: true });
  l.sleep([a, b]);
  await a.send({ type: "VOICE_DATA", seq: 1, data: "AAAA" });
  assert.equal(b.ws.last("VOICE_DATA").player_id, "p0");
  await b.send({ type: "CHAT_HISTORY" });
  assert.equal(b.ws.last("CHAT_HISTORY").messages[0].text, "hello");
});

test("a restart cuts everyone off; who comes back plays on, who does not loses the seat", async () => {
  const l = lab();
  const people = [await l.join(0), await l.join(1)];
  for (let i = 0; i < 5; i++) await l.step(people);
  const before = stored(l).state;
  l.now += 1000;
  l.wake();
  const back = await l.join(0);
  assert.deepEqual(back.ws.last("RESYNC").room.state, before);
  assert.equal(back.ws.last("WELCOME").restarted, true);
  // Sleeping meanwhile must not give the missing player more time.
  const gone = l.now;
  while (l.state().status === "PLAYING" && l.now - gone < 200_000) {
    l.now = Math.max(l.now, l.room.nextDue());
    l.sleep([back]);
    back.ws.lastRx = l.now;
    await l.room.tick();
  }
  assert.ok(back.ws.last("MATCH_COMPLETED"));
  assert.ok(l.now - gone <= 90_000, "after " + (l.now - gone));
  assert.equal(l.results.length, 1);
});

test("nobody ever comes: the match still ends, is handed over and cleans up", async () => {
  const l = lab({ players: 4, bots: 1 });
  for (let i = 0; i < 3000 && !l.room.over; i++) {
    const due = l.room.nextDue();
    assert.notEqual(due, null, "always a next wake-up while something is open");
    l.now = Math.max(l.now, due);
    if (i % 3 === 0) l.wake();
    await l.room.tick();
  }
  assert.ok(l.room.over);
  assert.equal(l.room.nextDue(), null);
  assert.deepEqual(l.results, ["m1"]);
});

test("the result waits while the keeper is down, also over a restart", async () => {
  const l = lab();
  l.down = true;
  const quiet = console.error; console.error = () => {};
  const [a, b] = [await l.join(0), await l.join(1)];
  await a.send({ type: "FORFEIT" });
  assert.ok(b.ws.last("MATCH_COMPLETED"));
  for (let i = 0; i < 12; i++) { l.now = Math.max(l.now, l.room.nextDue()); if (i % 2) l.wake(); await l.room.tick(); }
  assert.equal(l.room.over, false, "not forgotten");
  l.down = false;
  l.now = Math.max(l.now, l.room.nextDue());
  await l.room.tick();
  console.error = quiet;
  assert.deepEqual(l.results, ["m1"]);
  assert.equal(l.room.over, true);
});

test("a phone that falls silent without closing is noticed after a sleep", async () => {
  const l = lab();
  const people = [await l.join(0), await l.join(1)];
  for (const c of people) await c.send({ type: "PING" });
  l.sleep(people);
  l.now += 30_000;
  people[0].ws.lastRx = l.now;
  l.now += 10_001;
  await l.room.tick();
  const { players } = people[0].ws.last("ROOM_SNAPSHOT").room;
  assert.equal(players[1].connected, false);
  assert.equal(players[0].connected, true);
});
test("a player whose app never pings is not cut off after a sleep", async () => {
  const l = lab();
  const people = [await l.join(0), await l.join(1)];
  l.now += 5_000;
  l.sleep(people, false);
  l.now += 41_000;
  await l.room.tick();
  assert.deepEqual(people.map((c) => c.ws.closed), [null, null]);
  assert.ok([...l.room.game._internals.players.values()].every((p) => p.connected));
});
test("asking for a match that was never opened writes nothing", async () => {
  const { DatabaseSync } = require("node:sqlite");
  const { SqlStore } = await import("../cloudflare/sql_store.js");
  const db = new DatabaseSync(":memory:");
  const sql = { exec(text, ...values) { const rows = db.prepare(text).all(...values); return { toArray: () => rows }; } };
  const tables = () => db.prepare("SELECT name FROM sqlite_master").all().length;
  const open = () => createMatchRoom({ store: new SqlStore(sql, { later: true }), deliver: async () => {} });
  const room = open();
  assert.equal(room.exists, false);
  assert.equal(tables(), 0);
  room.create({ match_id: "m1", players: [0, 2].map((seat) => ({ id: "p" + seat, name: "P", seat, ticket_hash: hash("t" + seat) })) });
  assert.equal(open().exists, true, "and one that was opened is found again");
});
