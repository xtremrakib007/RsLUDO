"use strict";
// Accounts are read from the store when they are needed and let go of afterwards.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { AccountService } = require("../src/accounts");
const { buildLeaderboard } = require("../src/coins");
const { readAll } = require("../src/records");
const { READY } = require("../src/live_saver");
const { createGameServer } = require("../src/game_server");
const { MemoryStore, JsonStore } = require("../src/store");

const MIN = 60_000, DAY = 86_400_000;
async function sqlStore() {
  const { DatabaseSync } = require("node:sqlite");
  const { SqlStore } = await import("../cloudflare/sql_store.js");
  const db = new DatabaseSync(":memory:");
  return new SqlStore({ exec(text, ...values) { const rows = db.prepare(text).all(...values); return { toArray: () => rows }; } });
}
const STORES = {
  memory: () => new MemoryStore(),
  files: () => new JsonStore(fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-accounts-"))),
  "the live server's SQLite": sqlStore,
};
class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return this.inbox.findLast((m) => m.type === type) || null; }
}
function world(store = new MemoryStore()) {
  const w = { now: Date.UTC(2027, 0, 6), store };
  w.start = () => { w.game = createGameServer({ store, clock: () => w.now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, botFillMs: 0 }); w.accounts = w.game._internals.accounts; };
  w.join = async (name, hello = {}) => {
    const ws = new FakeSocket(), conn = w.game.connect(ws, "1.1.1.1");
    const c = { ws, conn, send: async (msg) => { await conn.message(JSON.stringify(msg)); return c; } };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    c.signUp = async () => { await c.send({ type: "EMAIL_CONTINUE", email: name.toLowerCase() + "@example.com", password: "password123" }); c.id = ws.last("AUTH_OK").account.account_id; return c; };
    return c;
  };
  /** Long enough that nobody's account is in memory any more. */
  w.forget = () => { for (let i = 0; i < 3; i++) { w.now += MIN + 1; w.accounts.trim(); } assert.equal(w.accounts.inMemory(), 0); };
  w.start();
  return w;
}
const person = (n, more = {}) => ({ id: "a" + n, email: `p${n}@example.com`, password_hash: null, display_name: "P" + n, created_at: new Date(Date.UTC(2026, 0, 1) + n * 1000).toISOString(), stats: {}, ...more });
const text = (store) => JSON.stringify([store.data, Object.values(store.kinds).map((m) => [...m])]);

for (const [name, make] of Object.entries(STORES)) {
  test(`found by what is known of it, also after it was let go of (${name})`, async () => {
    const store = await make();
    let now = Date.UTC(2027, 0, 6);
    const accounts = new AccountService(store, () => now);
    const forget = () => { for (let i = 0; i < 3; i++) { now += MIN + 1; accounts.trim(); } assert.equal(accounts.inMemory(), 0); };
    for (let n = 0; n < 5; n++) accounts.add(person(n));
    const a = accounts.get("a1");
    assert.equal(accounts.get("a1"), a, "one object while it is in use");
    Object.assign(a, { email: "new@example.com", firebase_uid: "g1", phones: [{ token: "t".repeat(900), at: 1 }], friends: ["a2", "a3"], blocked: ["a4"] });
    accounts.saveAccounts("a1");
    forget();
    assert.equal(accounts.findByEmail("p1@example.com"), null);
    assert.equal(accounts.findByEmail("new@example.com").id, "a1");
    assert.equal(accounts.findByFirebase("g1").id, "a1");
    assert.deepEqual(accounts.withPhone("t".repeat(900)).map((x) => x.id), ["a1"]);
    assert.deepEqual(accounts.whoKnows("a4").map((x) => x.id), ["a1"]);
    assert.equal(accounts.total(), 5);
    assert.equal(accounts.get("nobody"), null);
    assert.equal(accounts.get(undefined), null);
    const one = accounts.createSession("a1"), two = accounts.createSession("a1"), other = accounts.createSession("a2");
    accounts.revokeSession(one);
    assert.equal(accounts.resolveSession(one), null);
    assert.equal(accounts.resolveSession(two).id, "a1");
    accounts.remove("a1");
    assert.equal(accounts.resolveSession(two), null);
    assert.equal(accounts.resolveSession(other).id, "a2");
    assert.equal(accounts.findByEmail("new@example.com"), null);
    assert.equal(accounts.total(), 4);
    assert.deepEqual(store.itemIds("by").filter((id) => id.endsWith(":a1")), [], "nothing left behind");
    assert.equal(store.countItems("sign_in"), 1);
    if (store.dir) fs.rmSync(store.dir, { recursive: true });
  });

  test(`records are read a page at a time, in order (${name})`, async () => {
    const store = await make(), ids = ["a", "b:1", "b:2", "b:3", "c"];
    store.saveItems("x", [...ids].reverse().map((id) => [id, "t" + id]), []);
    assert.deepEqual(store.itemsAfter("x", "", 2), [["a", "ta"], ["b:1", "tb:1"]]);
    assert.deepEqual(store.itemsAfter("x", "b:1", 9).map(([id]) => id), ["b:2", "b:3", "c"]);
    assert.deepEqual(store.itemIds("x", "b:"), ["b:1", "b:2", "b:3"]);
    assert.equal(store.loadItem("x", "c"), "tc");
    assert.equal(store.loadItem("x", "d"), null);
    assert.deepEqual([store.countItems("x"), store.countItems("y")], [5, 0]);
    if (store.dir) fs.rmSync(store.dir, { recursive: true });
  });
}

test("the leaderboard is the one a sort of everybody gives, while people play, join and leave", () => {
  const store = new MemoryStore(), accounts = new AccountService(store), small = () => crypto.randomInt(4);
  const all = new Map();
  let n = 0;
  const join = () => { const a = person(n++, { stats: { games_played: small(), wins: small(), coins_won: small() * 10, tournament_wins: small() >> 1, cup_points: small() } }); accounts.add(a); all.set(a.id, a); };
  const check = (service) => {
    const people = [...all.values()];
    for (const me of [null, "a7", "a30", "gone"]) {
      const want = buildLeaderboard([...people], me, 20), got = service.ranks.byCoins(me, 20);
      assert.deepEqual(got, { top: want.entries.map((e) => e.player_id), place: want.me ? want.me.rank : 0, total: want.total });
      const cups = people.filter((a) => a.stats.cup_points > 0).sort((a, b) => b.stats.cup_points - a.stats.cup_points || b.stats.tournament_wins - a.stats.tournament_wins);
      const points = service.ranks.byPoints(me, 20);
      assert.deepEqual([points.top, points.place], [cups.slice(0, 20).map((a) => a.id), cups.findIndex((a) => a.id === me) + 1]);
    }
  };
  for (let i = 0; i < 60; i++) join();
  check(accounts);
  for (let round = 0; round < 40; round++) {
    const ids = [...all.keys()], id = ids[crypto.randomInt(ids.length)];
    accounts.addStats(id, { games_played: 1, wins: 1, coins_won: 10 });
    accounts.saveAccounts(id);
    if (round % 3 === 0) { accounts.remove(ids[0]); all.delete(ids[0]); }
    if (round % 2) join();
    check(accounts);
  }
  check(new AccountService(store));
});

test("what was changed but not saved is written before it is let go of", () => {
  let now = 0;
  const store = new MemoryStore(), accounts = new AccountService(store, () => now);
  accounts.add(person(1));
  accounts.get("a1").display_name = "Forgotten";
  for (let i = 0; i < 3; i++) { now += MIN + 1; accounts.trim(); }
  assert.equal(accounts.inMemory(), 0);
  assert.equal(accounts.get("a1").display_name, "Forgotten");
});

test("changing many keeps none of them in memory but those already there", () => {
  const accounts = new AccountService(new MemoryStore());
  for (let n = 0; n < 50; n++) accounts.add(person(n));
  for (let i = 0; i < 2; i++) { accounts.roundAt = -Infinity; accounts.trim(); }
  accounts.get("a7");
  let most = 0;
  accounts.changeEach(Array.from({ length: 50 }, (_, n) => "a" + n), (a) => { a.league_tier = 2; most = Math.max(most, accounts.inMemory()); });
  assert.equal(most, 2);
  assert.equal(accounts.inMemory(), 1);
  assert.ok(readAll(accounts.store, "accounts").every((a) => a.league_tier === 2));
});

test("a round ends early when very many accounts are used", () => {
  const accounts = new AccountService(new MemoryStore(), () => 0);
  for (let n = 0; n < 3000; n++) accounts.add(person(n));
  accounts.trim(); accounts.trim();
  assert.equal(accounts.inMemory(), 3000, "once: they may still be needed");
  for (let n = 3000; n < 6000; n++) accounts.add(person(n));
  accounts.trim();
  assert.equal(accounts.inMemory(), 3000);
});

test("a password changed while the account was let go of is kept, and so is what happened meanwhile", async () => {
  const w = world();
  const ann = await (await w.join("Ann")).signUp();
  const token = ann.ws.last("AUTH_OK").session_token;
  const change = ann.send({ type: "CHANGE_PASSWORD", old_password: "password123", new_password: "another one 1" });
  w.forget();
  w.accounts.addStats(ann.id, { wins: 5 });
  w.accounts.saveAccounts(ann.id);
  w.forget();
  await change;
  w.forget();
  assert.equal(w.accounts.get(ann.id).stats.wins, 5);
  await assert.rejects(w.accounts.login("ann@example.com", "password123"), /INVALID_CREDENTIALS/);
  assert.equal((await w.accounts.login("ann@example.com", "another one 1")).id, ann.id);
  assert.equal(w.accounts.resolveSession(token), null, "signed out everywhere else");
});

test("friends, coins, league, cloud save and leaderboard work with nobody in memory", async () => {
  const w = world();
  const ann = await (await w.join("Ann")).signUp(), bob = await (await w.join("Bob")).signUp();
  const both = async (msg) => { for (const p of [ann, bob]) { w.forget(); await p.send(msg); } };
  await both({ type: "QUICK_MATCH", player_count: 2 });
  w.forget();
  await bob.send({ type: "FORFEIT" });
  w.forget();
  await ann.send({ type: "FRIEND_REQUEST", account_id: bob.id });
  w.forget();
  await bob.send({ type: "FRIEND_ACCEPT", account_id: ann.id });
  w.forget();
  await ann.send({ type: "CLOUD_SAVE", save: { profile: { coins: 7 } } });
  w.forget();
  w.start();
  const back = await w.join("Ann", { session_token: ann.ws.last("AUTH_OK").session_token });
  assert.equal(back.ws.last("WELCOME").account.stats.coins_won, 100);
  for (const type of ["FRIENDS", "CLOUD_LOAD", "LEADERBOARD", "LEAGUE"]) { w.forget(); await back.send({ type }); }
  assert.deepEqual(back.ws.last("FRIENDS").friends.map((f) => f.display_name), ["Bob"]);
  assert.equal(back.ws.last("CLOUD_DATA").save.profile.coins, 7);
  assert.deepEqual(back.ws.last("LEADERBOARD").entries.map((e) => e.display_name), ["Ann", "Bob"]);
  assert.equal(back.ws.last("LEADERBOARD").me.rank, 1);
  assert.equal(back.ws.last("LEAGUE").entries[0].points, 100);
  // Ann goes, and nothing of her stays with Bob although he is not in memory.
  w.forget();
  await back.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(back.ws.last("ACCOUNT_DELETED"), JSON.stringify(back.ws.last("ERROR")));
  assert.ok(!text(w.store).includes(ann.id));
  assert.ok(!text(w.store).includes("ann@example.com"));
  assert.equal(w.accounts.get(bob.id).friends.length, 0);
});

test("sign-ins that ran out are removed, a few at a time", () => {
  let now = 1e12;
  const store = new MemoryStore(), accounts = new AccountService(store, () => now);
  accounts.add(person(1));
  for (let i = 0; i < 450; i++) accounts.createSession("a1");
  now += 20 * DAY;
  const fresh = accounts.createSession("a1");
  now += 12 * DAY;
  for (let i = 0; i < 6; i++) { now += MIN; accounts.trim(); }
  assert.equal(store.countItems("sign_in"), 1);
  assert.equal(accounts.resolveSession(fresh).id, "a1");
});

test("when an older server ran in between, the next start notices and finds everybody again", async () => {
  const w = world();
  const ann = await (await w.join("Ann")).signUp(), bob = await (await w.join("Bob")).signUp(), cat = await (await w.join("Cat")).signUp();
  w.accounts.addStats(cat.id, { games_played: 1, coins_won: 5 });
  w.accounts.saveAccounts(cat.id);
  w.forget();
  // It changes accounts and sign-ins without the records that find them, and removes the mark.
  const { store } = w, edit = (id, change) => store.saveItems("account", [[id, JSON.stringify({ ...JSON.parse(store.loadItem("account", id)), ...change })]], []);
  edit(ann.id, { email: "ann2@example.com", friends: [bob.id], stats: { games_played: 1, wins: 1, coins_won: 100 } });
  store.saveItems("account", [["new", JSON.stringify(person(9, { id: "new" }))]], [cat.id]);
  const hash = crypto.createHash("sha256").update("f".repeat(64)).digest("hex");
  store.saveItems("sign_in", [[hash, JSON.stringify({ account_id: "new", created_at: w.now, last_used_at: w.now })]], []);
  store.saveItems("session", [], [READY]);
  w.start();
  assert.equal(w.accounts.findByEmail("ann@example.com"), null);
  assert.equal(w.accounts.findByEmail("ann2@example.com").id, ann.id);
  assert.equal(w.accounts.findByEmail("p9@example.com").id, "new");
  assert.deepEqual(w.accounts.whoKnows(bob.id).map((a) => a.id), [ann.id]);
  assert.deepEqual(w.accounts.ranks.byCoins(null, 20).top, [ann.id]);
  assert.ok(!store.itemIds("by").some((id) => id.endsWith(cat.id)));
  w.accounts.dropAllSessions("new");
  assert.equal(w.accounts.resolveSession("f".repeat(64)), null);
  // The next start has nothing to do.
  let writes = 0;
  const save = store.saveItems.bind(store);
  store.saveItems = (kind, puts, gone) => { if (["by", "rank", "account"].includes(kind)) writes++; save(kind, puts, gone); };
  w.start();
  assert.equal(writes, 0);
});
