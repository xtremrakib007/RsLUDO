"use strict";
// Matches on their own together with the hub that opens and counts them (src/own_matches.js).
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { createMatchHost } = require("../src/match_host");
const { MemoryStore } = require("../src/store");

const MIN = 60_000;
const settle = async () => { for (let i = 0; i < 20; i++) await null; await new Promise((done) => setImmediate(done)); };
class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close(code) { this.readyState = 3; this.closed = code; }
  last(type) { return this.inbox.findLast((m) => m.type === type) || null; }
  count(type) { return this.inbox.filter((m) => m.type === type).length; }
}

/** A hub and its matches. `broken`: what the hub's calls to a match do instead. */
function world({ share = 100, botFillMs = 0, broken = {}, ...options } = {}) {
  const w = { now: Date.UTC(2027, 0, 6, 12), store: new MemoryStore(), stores: new Map(), broken, calls: [], hubDown: false, n: 0 };
  const clock = () => w.now;
  w.startHost = () => {
    w.host = createMatchHost({
      clock, animationGrace: false, rateLimits: false,
      stores: { ids: () => [...w.stores.keys()], open: (id) => { if (!w.stores.has(id)) w.stores.set(id, new MemoryStore()); return w.stores.get(id); }, drop: (id) => w.stores.delete(id) },
      deliver: (result) => { if (w.hubDown) throw Error("DOWN"); return w.hub.ownMatchResult(structuredClone(result)); },
    });
  };
  const matches = Object.fromEntries(["open", "leave", "tell", "chat", "look"].map((name) => [name, async (...args) => {
    w.calls.push([name, ...structuredClone(args)]);
    return structuredClone(await (w.broken[name] || w.host.matches[name])(...args));
  }]));
  w.startHub = () => { w.hub = createGameServer({ store: w.store, clock, matches, animationGrace: false, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, botFillMs, matchOpenMs: 30, coinEntries: [100], ...options }); };
  w.startHost();
  w.startHub();
  w.setShare = (match_rooms) => w.hub._internals.live.change({ match_rooms }, "test");
  w.setShare(share);
  w.advance = async (ms) => { for (const end = w.now + ms; w.now < end;) { w.now = Math.min(end, w.now + 1000); w.hub.tick(); await w.host.tick(); await settle(); } };
  w.join = async (name, { able = true, account = false, ...hello } = {}) => {
    const c = { name };
    c.connect = async (extra = {}) => {
      c.ws = new FakeSocket();
      c.conn = w.hub.connect(c.ws, "1.1.1.1");
      await c.send({ type: "HELLO", display_name: name, six_arms: true, snakes_ladders: true, ...(able ? { match_rooms: true } : {}), ...hello, ...extra });
    };
    c.send = async (msg) => { await c.conn.message(JSON.stringify(msg)); await settle(); };
    /** Goes to the match the hub named last. */
    c.enter = async () => {
      const own = c.ws.inbox.findLast((m) => m.own).own;
      c.match = new FakeSocket();
      c.matchConn = w.host.connect("/match/" + own.match_id, c.match, "1.1.1.1");
      await c.play({ type: "HELLO", reconnect_token: own.ticket });
    };
    c.play = async (msg) => { await c.matchConn.message(JSON.stringify(msg)); await settle(); };
    await c.connect();
    c.id = c.ws.last("WELCOME").player_id;
    c.token = c.ws.last("WELCOME").reconnect_token;
    if (account) {
      await c.send({ type: "EMAIL_CONTINUE", email: name.toLowerCase() + "@example.com", password: "password123" });
      c.account_id = c.ws.last("AUTH_OK").account.account_id;
      c.id = c.ws.last("AUTH_OK").player_id;
      c.session = c.ws.last("AUTH_OK").session_token;
    }
    return c;
  };
  w.room = (c) => w.hub._internals.rooms.get(w.hub._internals.players.get(c.id).room_id);
  /** A quick match for these players. */
  w.start = async (people, msg = {}) => {
    for (const c of people) await c.send({ type: "QUICK_MATCH", player_count: people.length, ...msg });
    for (const c of people) if (c.ws.last("MATCH_STARTED")?.own) await c.enter();
  };
  return w;
}
const ACTIONS = { 0: "ROLL_REQUEST", 1: "MOVE_REQUEST" };
/** Plays until the match is over (or `steps` steps). */
async function playOn(w, people, steps = Infinity) {
  let n = 0;
  const room = () => people.map((c) => c.match.inbox.findLast((m) => m.room)?.room).sort((a, b) => b.state.sequence - a.state.sequence)[0];
  for (let i = 0; i < 20_000 && n < steps; i++) {
    const r = room();
    if (r.status !== "PLAYING") return r;
    const c = people.find((x) => x.id === r.players.find((p) => p.seat === r.state.seats[r.state.turn_index]).player_id);
    for (let pawn = 0; pawn < 4; pawn++) {
      const before = c.match.count("MATCH_EVENT");
      await c.play({ type: ACTIONS[r.state.phase], pawn_index: pawn, action_id: (w.n++).toString(16).padStart(32, "0"), last_ms: 120 });
      if (c.match.count("MATCH_EVENT") > before) { n++; break; }
    }
  }
  return room();
}

test("switched off, every match stays on the hub", async () => {
  const w = world({ share: 0 });
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  assert.equal(people[0].ws.last("MATCH_STARTED").own, undefined);
  assert.ok(people[0].ws.last("MATCH_STARTED").room.state);
  assert.deepEqual(w.calls, []);
});

test("only the admin's share of the new matches goes", async () => {
  let n = 0;
  const w = world({ share: 30, randomInt: (max) => (max === 100 ? (n += 10) % 100 : 0) });
  for (let i = 0; i < 10; i++) await w.start([await w.join("A" + i), await w.join("B" + i)]);
  assert.equal(w.host._open.size, 3);
  assert.equal(w.hub.health().own_matches, 3);
  assert.equal(w.hub.health().active_matches, 10);
  w.setShare(0);
  await w.start([await w.join("X"), await w.join("Y")]);
  assert.equal(w.hub.health().own_matches, 3, "those being played stay");
});

test("one player with an older app: the match stays on the hub", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Old", { able: false })];
  await w.start(people);
  for (const c of people) assert.ok(c.ws.last("MATCH_STARTED").room.state);
  assert.deepEqual(w.calls, []);
});

test("a whole coin match on its own is counted once on the hub", async () => {
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  await w.start(people, { entry: 100 });
  const [a, b] = people;
  const started = a.ws.last("MATCH_STARTED");
  assert.equal(started.room.status, "PLAYING");
  assert.equal(started.room.state.sequence, 0);
  assert.equal(started.room.entry, 100);
  assert.deepEqual(started.room.players.map((p) => [p.player_id, p.connected]), people.map((c) => [c.id, true]), "nobody shows as reconnecting");
  assert.notEqual(started.own.ticket, b.ws.last("MATCH_STARTED").own.ticket);
  assert.deepEqual(a.ws.last("ACCOUNT").account.coin_moves.map((x) => x.coins), [-100]);
  const hubSaw = a.ws.inbox.length;
  const end = await playOn(w, people);
  assert.equal(end.status, "COMPLETED");
  assert.ok(!a.ws.inbox.slice(hubSaw).some((m) => m.type === "MATCH_EVENT"), "no roll passes the hub");
  const shown = a.match.last("MATCH_COMPLETED").result, counted = a.ws.last("MATCH_COMPLETED").result;
  for (const key of ["match_id", "ranking", "players", "entry", "completed_at", "status", "mode"]) assert.deepEqual(counted[key], shown[key], key);
  const winner = people.find((c) => c.id === shown.players.find((p) => p.place === 1).player_id);
  const account = winner.ws.last("ACCOUNT").account;
  assert.deepEqual([account.stats.games_played, account.stats.wins], [1, 1]);
  assert.equal(account.coin_moves.filter((x) => x.kind === "prize").length, 1);
  await winner.send({ type: "LEAGUE" });
  assert.ok(winner.ws.last("LEAGUE").entries.some((e) => e.me && e.points > 0));
  assert.equal(w.hub._internals.history().length, 1);
  assert.equal(w.hub.health().own_roll_response.this_hour.p50_ms, 150);
  // Handed in again, as after an answer that got lost.
  const again = { ...w.hub._internals.history()[0] };
  assert.deepEqual(w.hub.ownMatchResult(again), { counted: false });
  assert.equal(w.hub._internals.history().length, 1);
  await w.advance(11 * MIN);
  assert.equal(w.host._open.size, 0, "the match cleans up after itself");
  assert.equal(w.stores.size, 0);
});

test("a rematch starts from the hub and may go on its own again", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  await playOn(w, people);
  await people[0].send({ type: "REMATCH" });
  assert.equal(people[1].ws.last("ROOM_SNAPSHOT").room.status, "LOBBY");
  await people[1].send({ type: "SET_READY", ready: true });
  await people[0].send({ type: "START_MATCH" });
  assert.equal(people[0].ws.count("MATCH_STARTED"), 2);
  assert.equal(w.host._open.size, 2);
});

test("bots play along on their own, for half the coins and no win", async () => {
  const w = world({ botFillMs: 5000 });
  const ann = await w.join("Ann", { account: true });
  await ann.send({ type: "QUICK_MATCH", player_count: 2 });
  await w.advance(6000);
  await ann.enter();
  assert.ok(ann.match.last("RESYNC").room.players.some((p) => p.bot));
  for (let i = 0; i < 2000 && !ann.match.last("MATCH_COMPLETED"); i++) {
    const r = ann.match.inbox.findLast((m) => m.room).room;
    const mine = r.players.find((p) => p.player_id === ann.id).seat === r.state.seats[r.state.turn_index];
    if (mine) await playOn(w, [ann, { id: r.players.find((p) => p.bot).player_id, match: new FakeSocket(), play: async () => {} }].filter((c) => c === ann), 1);
    else await w.advance(1000);
  }
  const row = w.hub._internals.history()[0];
  assert.equal(row.bots, true);
  assert.equal(ann.ws.last("ACCOUNT").account.stats.games_played, 1);
  assert.equal(ann.ws.last("ACCOUNT").account.stats.wins, 0);
});

test("when a match does not open it is played on the hub, and the next ones too for a while", async () => {
  for (const open of [async () => { throw Error("NO"); }, () => new Promise(() => {})]) {
    const w = world({ broken: { open } });
    const quiet = console.error; console.error = () => {};
    const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
    await w.start(people, { entry: 100 });
    await new Promise((done) => setTimeout(done, 50));
    console.error = quiet;
    const started = people[0].ws.last("MATCH_STARTED");
    assert.equal(started.own, undefined);
    assert.ok(started.room.state);
    assert.deepEqual(people[0].ws.last("ACCOUNT").account.coin_moves.map((x) => x.coins), [-100], "one entry");
    w.broken = {};
    await w.start([await w.join("C"), await w.join("D")]);
    assert.equal(w.hub.health().own_matches, 0);
    await w.advance(61_000);
    await w.start([await w.join("E"), await w.join("F")]);
    assert.equal(w.hub.health().own_matches, 1);
  }
});

test("leaving frees the player at once and the others play on", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob"), await w.join("Cat")];
  await w.start(people);
  const [a, b, c] = people;
  await a.send({ type: "FORFEIT" });
  assert.ok(a.ws.last("LEFT_ROOM"));
  assert.ok(b.match.last("MATCH_EVENT").events.some((e) => e.type === "PLAYER_FORFEITED"));
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(a.ws.last("MATCHMAKING_STATUS").status, "SEARCHING");
  await playOn(w, [b, c]);
  assert.ok(b.ws.last("MATCH_COMPLETED"));
  assert.equal(a.ws.last("MATCH_COMPLETED"), null);
  assert.equal(w.hub._internals.history()[0].players.find((p) => p.player_id === a.id).forfeited, true);
});

test("leaving while the match is still opening counts as well", async () => {
  let go;
  const w = world({ matchOpenMs: 5000 });
  w.broken.open = (setup) => new Promise((done) => { go = () => done(w.host.matches.open(setup)); });
  const people = [await w.join("Ann"), await w.join("Bob")];
  for (const c of people) await c.send({ type: "QUICK_MATCH", player_count: 2 });
  await people[0].send({ type: "LEAVE_ROOM" });
  go();
  await settle(); await settle();
  assert.equal(people[0].ws.last("MATCH_STARTED"), null);
  assert.equal(people[1].ws.last("MATCH_COMPLETED").result.players.find((p) => p.player_id === people[1].id).place, 1);
});

test("an app that starts again finds its match through the hub", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob", { account: true })];
  await w.start(people);
  await playOn(w, people, 6);
  const before = people[0].match.inbox.findLast((m) => m.room).room.state;
  for (const [c, hello] of [[people[0], { reconnect_token: people[0].token }], [people[1], { session_token: people[1].session }]]) {
    c.conn.close(); c.matchConn.close();
    await c.connect(hello);
    assert.equal(c.ws.last("WELCOME").in_room, true);
    assert.equal(c.ws.last("RESYNC").room.status, "PLAYING");
    await c.enter();
    assert.deepEqual(c.match.last("RESYNC").room.state, before);
  }
  assert.equal((await playOn(w, people)).status, "COMPLETED");
});

test("an older app on another device is not sent to a match it cannot reach", async () => {
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob")];
  await w.start(people);
  const ws = new FakeSocket(), conn = w.hub.connect(ws, "2.2.2.2");
  await conn.message(JSON.stringify({ type: "HELLO", session_token: people[0].session }));
  assert.equal(ws.last("WELCOME").in_room, false);
  assert.equal(ws.last("RESYNC"), null);
});

test("who drops right after the start shows as reconnecting; who has not arrived yet does not", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob"), await w.join("Cat")];
  for (const c of people) await c.send({ type: "QUICK_MATCH", player_count: 3 });
  await people[0].enter();
  await people[1].enter();
  people[1].matchConn.close();
  await settle();
  const connected = () => people[0].match.last("ROOM_SNAPSHOT").room.players.map((p) => p.connected);
  assert.deepEqual(connected(), [true, false, true]);
  await w.advance(9000);
  await people[1].enter();
  assert.deepEqual(connected(), [true, true, false]);
});

test("the hub restarts: the match never notices, its result is counted after", async () => {
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob")];
  await w.start(people);
  await playOn(w, people, 4);
  w.hubDown = true;
  const quiet = console.error; console.error = () => {};
  await playOn(w, people);
  console.error = quiet;
  assert.ok(people[0].match.last("MATCH_COMPLETED"), "the players see the result without the hub");
  w.startHub();
  w.hubDown = false;
  assert.equal(w.hub.health().own_matches, 1, "still waited for");
  await w.advance(10_000);
  assert.equal(w.hub._internals.history().length, 1);
  assert.equal(w.hub._internals.accounts.get(people[0].account_id).stats.games_played, 1);
  w.startHub();
  assert.equal(w.hub._internals.history().length, 1);
});

test("the matches restart: everyone comes back with the same ticket", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  await playOn(w, people, 6);
  w.startHost();
  for (const c of people) await c.enter();
  assert.equal(people[0].match.last("WELCOME").restarted, true);
  await playOn(w, people);
  assert.equal(w.hub._internals.history().length, 1);
});

test("a match that is gone without a result gives the entries back", async () => {
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  await w.start(people, { entry: 100 });
  w.host._open.clear();
  const quiet = console.error; console.error = () => {};
  await w.advance(11 * MIN);
  console.error = quiet;
  for (const c of people) {
    assert.equal(c.ws.last("ROOM_CLOSED").reason, "MATCH_LOST");
    assert.equal(c.ws.last("ACCOUNT").account.coin_moves.reduce((sum, x) => sum + x.coins, 0), 0);
  }
  assert.equal(w.hub._internals.history().length, 0);
  assert.equal(w.hub._internals.rooms.size, 0);
});

test("blocks, names, a chat pause and switched-off features reach the match; a report gets the messages", async () => {
  const adminAccounts = [];
  const w = world({ adminAccounts });
  adminAccounts.push((await w.join("Boss", { account: true })).account_id);
  w.startHub(); // The admin list is read at the start.
  const boss = await w.join("Boss", { account: true });
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  const [a, b] = people;
  await w.start(people);
  const says = async (c, text) => { await w.advance(2000); await c.play({ type: "CHAT_SEND", text }); };
  await says(b, "rude words");
  assert.equal(a.match.last("CHAT").message.text, "rude words");
  await a.send({ type: "REPORT_PLAYER", player_id: b.id, reason: "chat" });
  assert.ok(a.ws.last("REPORT_SENT"));
  assert.deepEqual(w.store.load("reports")[0].messages.map((m) => m.text), ["rude words"]);
  await a.send({ type: "BLOCK_PLAYER", player_id: b.id });
  await says(b, "again");
  assert.equal(a.match.last("CHAT").message.text, "rude words", "blocked now");
  await a.send({ type: "UNBLOCK_PLAYER", player_id: b.id, account_id: b.account_id });
  await says(b, "hello");
  assert.equal(a.match.last("CHAT").message.text, "hello");
  await b.send({ type: "UPDATE_PROFILE", display_name: "Robert" });
  assert.equal(a.match.last("ROOM_SNAPSHOT").room.players[1].display_name, "Robert");
  await boss.send({ type: "ADMIN_REPORTS" });
  await boss.send({ type: "ADMIN_REPORT_ACTION", report_id: boss.ws.last("ADMIN_REPORTS").reports[0].report_id, action: "mute_1" });
  assert.ok(b.ws.last("CHAT_MUTED"));
  await says(b, "muted?");
  assert.equal(b.match.last("ERROR").reason, "CHAT_MUTED");
  await boss.send({ type: "ADMIN_LIVE_SETTINGS", changes: { off: ["chat"] } });
  await says(a, "anyone?");
  assert.equal(a.match.last("ERROR").reason, "FEATURE_OFF");
});

test("blocked before they met in a friends' room: they do not read each other from the start", async () => {
  const w = world();
  const [a, b] = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  await a.send({ type: "BLOCK_PLAYER", player_id: b.id });
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
  await b.send({ type: "SET_READY", ready: true });
  await a.send({ type: "START_MATCH" });
  await a.enter(); await b.enter();
  await b.play({ type: "CHAT_SEND", text: "hi" });
  assert.equal(a.match.last("CHAT"), null);
  assert.equal(b.match.last("CHAT").message.text, "hi");
});

test("a seat's ticket is saved nowhere and opens no other seat", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  const all = JSON.stringify([w.store.data, Object.values(w.store.kinds).map((m) => [...m]), [...w.stores.values()].map((s) => [s.data, Object.values(s.kinds).map((m) => [...m])])]);
  for (const c of people) assert.ok(!all.includes(c.ws.last("MATCH_STARTED").own.ticket));
  assert.equal(people[0].match.last("WELCOME").player_id, people[0].id);
  assert.equal(people[1].match.last("WELCOME").player_id, people[1].id);
  assert.equal(w.host.connect("/match/../accounts", new FakeSocket(), "x"), null);
});

test("cups stay on the hub, where people can watch them", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob")];
  await people[0].send({ type: "CREATE_ROOM", player_count: 2 });
  await people[1].send({ type: "JOIN_ROOM", code: people[0].ws.last("ROOM_CREATED").room.code });
  Object.assign(w.room(people[0]), { tournament_id: "t" });
  w.hub._internals.startMatch(w.room(people[0]));
  await settle();
  assert.deepEqual(w.calls, []);
});

test("with files, as the Node server keeps them: a match goes on after a restart", async () => {
  const fs = require("node:fs"), path = require("node:path");
  const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "rsludo-own-"));
  const { JsonStore } = require("../src/store");
  const w = world();
  w.stores.has = () => true;
  w.stores.get = (id) => new JsonStore(path.join(dir, id));
  w.stores.keys = () => fs.readdirSync(dir);
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  await people[0].play({ type: "CHAT_SEND", text: "hello" });
  await playOn(w, people, 6);
  w.startHost();
  for (const c of people) await c.enter();
  await people[1].play({ type: "CHAT_HISTORY" });
  assert.equal(people[1].match.last("CHAT_HISTORY").messages[0].text, "hello");
  await playOn(w, people);
  assert.equal(w.hub._internals.history().length, 1);
  fs.rmSync(dir, { recursive: true });
});

test("a match that opens too late ends at once and counts for nobody", async () => {
  const w = world();
  let go;
  w.broken.open = (setup) => new Promise((done) => { go = () => done(w.host.matches.open(setup)); });
  const quiet = console.error; console.error = () => {};
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  await new Promise((done) => setTimeout(done, 50));
  console.error = quiet;
  assert.ok(people[0].ws.last("MATCH_STARTED").room.state, "played on the hub");
  go();
  await settle(); await settle();
  assert.equal([...w.host._open.values()][0].game._internals.rooms.values().next().value.status, "COMPLETED");
  assert.equal(w.hub._internals.history().length, 0);
});

test("stopped halfway through opening, a match can be opened again", async () => {
  const w = world();
  const setup = { match_id: "m-half-opened", host_id: "a", players: ["a", "b"].map((id, seat) => ({ id, name: id, ticket_hash: id, seat: seat * 2 })) };
  const store = new MemoryStore();
  w.stores.set(setup.match_id, store);
  const save = store.saveItems.bind(store);
  store.saveItems = (kind, ...rest) => { if (kind === "room") throw Error("STOPPED"); save(kind, ...rest); };
  await assert.rejects(w.host.matches.open(setup), /STOPPED/);
  store.saveItems = save;
  w.startHost();
  assert.equal((await w.host.matches.open(setup)).room.status, "PLAYING");
});

/** The hub stops halfway through counting Ann and Bob's match, and starts again. */
async function stoppedWhileCounting(w, people) {
  await w.start(people, { entry: 100 });
  w.hubDown = true;
  const quiet = console.error; console.error = () => {};
  await playOn(w, people);
  const save = w.store.saveItems;
  w.store.saveItems = function (kind, puts, gone) {
    if (kind === "room" && puts.some(([, text]) => JSON.parse(text).status === "COMPLETED")) throw Error("STOPPED");
    return save.call(this, kind, puts, gone);
  };
  w.hubDown = false;
  const theirs = [...w.host._open.values()][0].result();
  assert.throws(() => w.hub.ownMatchResult(structuredClone(theirs)), /STOPPED/);
  w.store.saveItems = save;
  console.error = quiet;
  w.startHub();
  return theirs;
}

test("stopped while counting, and out of the history since: still counted once", async () => {
  const w = world({ historyLimit: 1 });
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  const theirs = await stoppedWhileCounting(w, people);
  const accounts = () => people.map((c) => structuredClone(w.hub._internals.accounts.get(c.account_id)));
  const before = accounts();
  assert.deepEqual(before.map((a) => a.stats.games_played), [1, 1]);
  w.hub._internals.history().length = 0; // newer results pushed it out
  w.hub.ownMatchResult(structuredClone(theirs));
  assert.deepEqual(accounts(), before);
  assert.equal(w.hub.health().own_matches, 0, "and nobody waits for it any more");
});

test("stopped while counting, and the match is gone since: no entries back on top of the prize", async () => {
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  await stoppedWhileCounting(w, people);
  w.broken.look = async () => ({ exists: false });
  const deliver = w.hubDown; w.hubDown = true;
  const quiet = console.error; console.error = () => {};
  await w.advance(11 * MIN);
  console.error = quiet; w.hubDown = deliver;
  assert.equal(w.hub.health().own_matches, 0);
  for (const c of people) assert.ok(!w.hub._internals.accounts.get(c.account_id).coin_moves.some((m) => m.kind === "refund"));
});

test("what happened in a match on its own reaches the hub's counts, once", async () => {
  const w = world();
  const people = [await w.join("Ann"), await w.join("Bob")];
  await w.start(people);
  await playOn(w, people, 4);
  people[0].matchConn.close();
  await settle();
  await people[0].enter();
  const deliver = [];
  const finish = w.hub.ownMatchResult;
  w.hub.ownMatchResult = (result) => { deliver.push(structuredClone(result)); return finish(result); };
  await playOn(w, people);
  const counts = () => w.hub.monitor.report().week;
  assert.equal(counts().counts.dropped, 1);
  assert.equal(counts().counts.back, 1);
  assert.equal(counts().counts.own_finished, 1);
  const before = JSON.stringify([counts().counts, counts().own_rolls]);
  assert.ok(counts().own_rolls.rolls > 0);
  finish(deliver[0]);
  assert.equal(JSON.stringify([counts().counts, counts().own_rolls]), before);
});

test("a broken match on its own tries less and less often, is given up, and the coins come back", async (t) => {
  const lines = []; t.mock.method(console, "error", (line) => lines.push(String(line)));
  const w = world();
  const people = [await w.join("Ann", { account: true }), await w.join("Bob", { account: true })];
  await w.start(people, { entry: 100 });
  const [[id, match]] = w.host._open;
  Object.defineProperty(match._game._internals.rooms.get(id), "turn_deadline", { get() { throw Error("BROKEN"); } });
  let tries = 0;
  const tick = match.tick; match.tick = () => { tries++; return tick(); };
  // Its time is asked for before the first try, and is broken too.
  await match.tick();
  await w.advance(60_000);
  assert.ok(tries > 2 && tries < 7, "tries in a minute: " + tries);
  await w.advance(3 * 60_000);
  assert.equal(w.host._open.size, 0, "given up");
  assert.equal(lines.filter((l) => l.includes('"where":"room"')).length, 1);
  await w.advance(11 * 60_000);
  for (const c of people) {
    assert.equal(c.ws.last("ROOM_CLOSED").reason, "MATCH_LOST");
    assert.equal(w.hub._internals.accounts.get(c.account_id).coin_moves.filter((m) => m.kind === "refund").length, 1);
  }
});
