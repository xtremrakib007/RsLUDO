"use strict";
// Counts, warnings and the admin's report (src/monitor.js).
const test = require("node:test");
const assert = require("node:assert/strict");
const { createMonitor, RULES } = require("../src/monitor");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const fs = require("node:fs");
const path = require("node:path");

const MIN = 60_000, HOUR = 60 * MIN;
const quietly = (run) => { const was = console.error, lines = []; console.error = (...a) => lines.push(a.join(" ")); try { run(); } finally { console.error = was; } return lines; };
function setup(options = {}) {
  const w = { now: Date.UTC(2027, 0, 6, 12), store: new MemoryStore(), rows: 0 };
  w.start = (more = {}) => (w.monitor = createMonitor({ store: w.store, clock: () => w.now, build: "aaa", rows: () => w.rows, ...options, ...more }));
  w.ids = () => { let out; quietly(() => { out = w.monitor.warnings(); }); return out.map((a) => a.id + (a.now ? "" : " (over)")); };
  w.start();
  return w;
}

test("slow rolls warn, and the warning goes an hour after they are fast again", () => {
  const w = setup();
  for (let i = 0; i < 49; i++) w.monitor.roll(900, "AS");
  assert.deepEqual(w.ids(), [], "too few to say anything");
  w.monitor.roll(900, "AS");
  assert.deepEqual(w.ids(), ["slow_rolls"]);
  w.now += 31 * MIN;
  for (let i = 0; i < 50; i++) w.monitor.roll(90, "EU");
  assert.deepEqual(w.ids(), ["slow_rolls (over)"]);
  w.now += 31 * MIN;
  assert.deepEqual(w.ids(), []);
  const { week } = w.monitor.report();
  assert.equal(week.regions.AS.p95_ms, 1000);
  assert.equal(week.regions.EU.p95_ms, 100);
  assert.equal(week.rolls.rolls, 100);
});

test("a few slow rolls among many fast ones do not warn", () => {
  const w = setup();
  for (let i = 0; i < 199; i++) w.monitor.roll(i % 50 === 0 ? 3000 : 100);
  assert.deepEqual(w.ids(), []);
});

test("nonsense times and unknown regions are ignored", () => {
  const w = setup();
  for (const ms of [-1, 1.5, "90", null, undefined, 60_001]) w.monitor.roll(ms, "EU");
  w.monitor.roll(90, "__proto__");
  assert.deepEqual(w.monitor.report().week.regions, {});
  assert.equal(w.monitor.report().week.rolls.rolls, 1);
});

test("a save that fails warns at once, and still fails for whoever saved", () => {
  const w = setup();
  const store = w.monitor.watched();
  store.save("x", 1);
  assert.equal(store.load("x"), 1);
  w.store.saveItems = () => { throw Error("SQLITE_FULL"); };
  assert.throws(() => store.saveItems("room", [], []), /SQLITE_FULL/);
  assert.deepEqual(w.ids(), ["not_saved"]);
});

test("the clock coming late means busy; waking up now and then does not", () => {
  const w = setup();
  quietly(() => { for (let i = 0; i < 20; i++) { w.now += 30_000; w.monitor.tick({ players: 0, matches: 0 }); } });
  assert.deepEqual(w.ids(), []);
  quietly(() => { for (let i = 0; i < 12; i++) { w.now += 4000; w.monitor.tick({ players: 3, matches: 1 }); } });
  assert.deepEqual(w.ids(), ["server_busy"]);
  assert.equal(w.monitor.report().recent.max_late_ms, 3000);
  assert.equal(w.monitor.report().recent.peak_players, 3);
});

test("Cloudflare's daily limits: warned before, by UTC day, and only on the free plan", () => {
  const w = setup({ plan: "free" });
  w.monitor.count("messages", 69 * 20_000);
  assert.deepEqual(w.ids(), []);
  w.rows = 70_000;
  assert.deepEqual(w.ids(), ["daily_limit"]);
  assert.match(w.monitor.warnings()[0].text, /70% of Cloudflare's free saves/);
  w.monitor.save();
  assert.equal(w.monitor.report().today.rows, 70_000, "the same after saving");
  w.now += 13 * HOUR;
  assert.deepEqual(w.ids(), []);
  const paid = setup({ plan: "paid" });
  paid.rows = 1e9;
  assert.deepEqual(paid.ids(), []);
});

test("a day awake with one player is close to the free running time", () => {
  const w = setup({ plan: "free" });
  w.now = Date.UTC(2027, 0, 7);
  quietly(() => { for (let s = 0; s < 20 * 3600; s++) { w.now += 1000; w.monitor.tick({ players: 1, matches: 0 }); } });
  assert.ok(Math.abs(w.monitor.report().today.gb_s - 20 * 3600 * 0.128) < 5);
  assert.deepEqual(w.ids(), ["daily_limit"]);
});

test("counts survive a restart; a new version starts clean and is listed next to the old one", () => {
  const w = setup();
  w.monitor.count("errors", 9);
  w.monitor.save();
  w.start();
  assert.deepEqual(w.ids(), ["errors"]);
  w.start({ build: "bbb" });
  w.monitor.count("finished", 2);
  const report = w.monitor.report();
  assert.equal(report.recent.build, "bbb");
  assert.deepEqual(report.builds.map((b) => [b.build, b.counts.errors || 0]), [["bbb", 0], ["aaa", 9]]);
});

test("a week is kept, in hours, and stays small", () => {
  const w = setup();
  for (let i = 0; i < 10 * 96; i++) { w.now += 15 * MIN; w.monitor.count("finished"); w.monitor.roll(100, "AS"); }
  w.monitor.save();
  const { slots } = w.store.data.monitor;
  assert.ok(slots.length <= 7 * 24 + 10, String(slots.length));
  assert.ok(Math.abs(slots.reduce((sum, s) => sum + s.n.finished, 0) - 7 * 96) <= 4);
  assert.ok(JSON.stringify(slots).length < 60_000);
  assert.equal(w.monitor.report().hours.length, 24);
});

test("every warning has its chapter in the runbook", () => {
  const book = fs.readFileSync(path.join(__dirname, "..", "..", "docs", "RUNBOOK.md"), "utf8");
  for (const id of [...Object.keys(RULES), "daily_limit", "many_accounts", "server_down", "website_down"]) assert.ok(book.includes("### `" + id + "`"), id);
});

test("many accounts warn before the memory is full", () => {
  const w = setup();
  quietly(() => { w.now += 2 * MIN; w.monitor.tick({ players: 1, matches: 0, accounts: 14_999 }); });
  assert.deepEqual(w.ids(), []);
  quietly(() => { w.now += 2 * MIN; w.monitor.tick({ players: 1, matches: 0, accounts: 15_000 }); });
  assert.deepEqual(w.ids(), ["many_accounts"]);
});

// --- in the game server ---
class Socket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return this.inbox.findLast((m) => m.type === type) || null; }
}
function server(options = {}) {
  const w = { now: Date.UTC(2027, 0, 6, 12), store: new MemoryStore() };
  w.start = () => { w.game = createGameServer({ store: w.store, clock: () => w.now, build: "aaa", rateLimits: false, autoTournaments: false, botFillMs: 0, animationGrace: false, presenceDelayMs: 0, ...options }); };
  w.start();
  w.join = async (name) => {
    const ws = new Socket(), conn = w.game.connect(ws, "9.9.9.9", "AS");
    const c = { ws, conn, send: (m) => conn.message(JSON.stringify(m)) };
    await c.send({ type: "HELLO", display_name: name });
    c.id = ws.last("WELCOME").player_id;
    return c;
  };
  return w;
}

test("a mistake in the server is counted and logged without names or messages, and the player gets a plain answer", async () => {
  const w = server(), ann = await w.join("Ann Secret");
  Object.defineProperty(w.game._internals.players.get(ann.id), "look", { get() {}, set() { throw TypeError("broken inside"); } });
  const was = console.error, lines = []; console.error = (line) => lines.push(line);
  await ann.send({ type: "SET_LOOK", look: "gold", note: "private words" });
  await ann.send({ type: "MOVE_REQUEST" });
  console.error = was;
  assert.deepEqual(ann.ws.inbox.filter((m) => m.type === "ERROR").map((m) => [m.request, m.reason]), [["SET_LOOK", "REQUEST_FAILED"], ["MOVE_REQUEST", "MATCH_NOT_ACTIVE"]]);
  assert.equal(w.game.monitor.report().week.counts.errors, 1);
  assert.equal(lines.length, 1);
  assert.equal(JSON.parse(lines[0]).request, "SET_LOOK");
  assert.ok(!/Ann|private|9\.9\.9\.9/.test(lines[0]), lines[0]);
});

test("one broken room does not stop the clocks of the others", async () => {
  const w = server(), people = [];
  for (const name of ["A", "B", "C", "D"]) { const c = await w.join(name); await c.send({ type: "QUICK_MATCH", player_count: 2 }); people.push(c); }
  const rooms = [...w.game._internals.rooms.values()];
  assert.equal(rooms.length, 2);
  rooms[0].state = null;
  const before = rooms[1].state.sequence;
  w.now += 11_000;
  const lines = quietly(() => w.game.tick());
  assert.ok(rooms[1].state.sequence > before);
  assert.equal(JSON.parse(lines[0]).match_id, rooms[0].match_id);
});

test("matches, searches, drops and returns are counted, with where the rolls come from", async () => {
  const w = server(), a = await w.join("A");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  w.now += 7000;
  const b = await w.join("B");
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const room = [...w.game._internals.rooms.values()][0];
  const turn = [a, b].find((c) => c.id === room.seats.find((m) => m.seat === room.state.seats[room.state.turn_index]).id);
  await turn.send({ type: "ROLL_REQUEST", action_id: "a".repeat(32), last_ms: 120 });
  a.conn.close();
  const c = new Socket(), again = w.game.connect(c, "9.9.9.9");
  await again.message(JSON.stringify({ type: "HELLO", reconnect_token: a.ws.last("WELCOME").reconnect_token }));
  await b.send({ type: "LEAVE_ROOM" });
  const s = w.game.monitor.report().recent;
  for (const [name, n] of Object.entries({ connects: 3, started: 1, finished: 1, abandoned: 1, dropped: 1, back: 1, searches: 1 })) assert.equal(s.counts[name], n, name);
  assert.equal(s.avg_wait_s, 7);
  assert.equal(s.regions.AS.rolls, 1);
});

test("only the admin gets the report; the public address shows warnings and no more", async () => {
  const w = server(), ann = await w.join("Ann");
  await ann.send({ type: "ADMIN_HEALTH" });
  assert.equal(ann.ws.last("ERROR").reason, "ADMIN_ONLY");
  await ann.send({ type: "EMAIL_CONTINUE", email: "ann@example.com", password: "password123" });
  const accountId = ann.ws.last("AUTH_OK").account.account_id;
  const admin = server({ adminAccounts: [accountId] });
  admin.store = w.store; admin.start();
  const c = await admin.join("x");
  await c.send({ type: "EMAIL_CONTINUE", email: "ann@example.com", password: "password123" });
  await c.send({ type: "ADMIN_HEALTH" });
  const report = c.ws.last("ADMIN_HEALTH");
  assert.equal(report.connected_players, 1);
  assert.ok(Array.isArray(report.hours) && Array.isArray(report.alerts) && Array.isArray(report.builds));
  assert.deepEqual(admin.game.health().alerts, []);
  assert.equal(admin.game.health().hours, undefined);
});

test("counts that could not be saved are saved later", () => {
  const w = setup(), save = w.store.save;
  w.monitor.count("errors", 9);
  w.store.save = () => { throw Error("SQLITE_FULL"); };
  quietly(() => w.monitor.tick({ players: 0, matches: 0 }));
  w.store.save = save;
  quietly(() => w.monitor.tick({ players: 0, matches: 0 }));
  w.start();
  assert.deepEqual(w.ids(), ["errors"]);
});

test("a warning seen only by the check from outside also survives a restart", () => {
  const w = setup();
  w.monitor.count("errors", 9);
  w.ids(); w.monitor.save();
  w.now += 14 * MIN;
  w.ids();
  w.start();
  w.now += 50 * MIN;
  assert.deepEqual(w.ids(), ["errors (over)"]);
});

test("a room that stays broken is told once, and closed after half a minute with the entries back", async () => {
  const w = server({ coinEntries: [100] }), people = [];
  for (const name of ["Ann", "Bob"]) {
    const c = await w.join(name);
    await c.send({ type: "EMAIL_CONTINUE", email: name + "@example.com", password: "password123" });
    await c.send({ type: "QUICK_MATCH", player_count: 2, entry: 100 });
    people.push(c);
  }
  const room = [...w.game._internals.rooms.values()][0];
  assert.equal(room.entry, 100);
  room.state = null;
  const lines = quietly(() => { for (let i = 0; i < 40; i++) { w.now += 1000; w.game.tick(); } });
  assert.equal(lines.filter((l) => l.includes('"where":"room"')).length, 1);
  assert.equal(w.game._internals.rooms.size, 0);
  for (const c of people) {
    assert.equal(c.ws.last("ROOM_CLOSED").reason, "MATCH_LOST");
    assert.ok(w.game._internals.accounts.get(c.ws.last("AUTH_OK").account.account_id).coin_moves.some((m) => m.kind === "refund" && m.coins === 100));
  }
});

test("a broken match whose prize is paid gives no entry back as well", async () => {
  const w = server({ coinEntries: [100] }), people = [];
  for (const name of ["Ann", "Bob"]) {
    const c = await w.join(name);
    await c.send({ type: "EMAIL_CONTINUE", email: name + "@example.com", password: "password123" });
    await c.send({ type: "QUICK_MATCH", player_count: 2, entry: 100 });
    people.push(c);
  }
  const room = [...w.game._internals.rooms.values()][0];
  assert.equal(room.entry, 100);
  room.state = null;
  const winner = w.game._internals.accounts.get(people[0].ws.last("AUTH_OK").account.account_id);
  winner.coin_moves.push({ id: room.match_id + ":prize", kind: "prize", coins: 180 });
  quietly(() => { for (let i = 0; i < 40; i++) { w.now += 1000; w.game.tick(); } });
  assert.equal(w.game._internals.rooms.size, 0);
  for (const c of people) assert.equal(w.game._internals.accounts.get(c.ws.last("AUTH_OK").account.account_id).coin_moves.some((m) => m.kind === "refund"), false);
});
