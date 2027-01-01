"use strict";
// Accounts, sign-ins, cloud saves and match history kept one record each (src/records.js).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { createGameServer } = require("../src/game_server");
const { createRecords, readAll } = require("../src/records");
const { MemoryStore, JsonStore } = require("../src/store");

const DAY = 86_400_000;
class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { return this.inbox.findLast((m) => m.type === type) || null; }
}
class CountingStore extends MemoryStore {
  constructor() { super(); this.puts = []; this.docs = []; }
  save(name, value) { this.docs.push(name); super.save(name, value); }
  saveItems(kind, puts, gone) { for (const [id] of puts) this.puts.push(kind + ":" + id); super.saveItems(kind, puts, gone); }
}
function world(store = new MemoryStore()) {
  const w = { now: Date.UTC(2027, 0, 6), store };
  w.start = () => { w.game = createGameServer({ store, clock: () => w.now, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, botFillMs: 0 }); };
  w.join = async (name, hello = {}) => {
    const ws = new FakeSocket(), conn = w.game.connect(ws, "1.1.1.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name, ...hello });
    return { ws, send, signUp: () => send({ type: "EMAIL_CONTINUE", email: name.toLowerCase() + "@example.com", password: "password123" }) };
  };
  w.start();
  return w;
}
/** Accounts as a server from before this change left them. */
const oldDocs = () => ({
  accounts: [1, 2, 3].map((n) => ({ id: "a" + n, email: `p${n}@example.com`, display_name: "P" + n, created_at: "2026-01-0" + n, stats: { games_played: n, wins: 0, coins_won: n } })),
  history: [1, 2].map((n) => ({ result_id: "r" + n, match_id: "m" + n, completed_at: `2026-01-0${n}T00:00:00.000Z`, status: "completed", ranking: [0], players: [{ player_id: "x", account_id: "a1", seat: 0, place: 1 }] })),
  cloud: { a1: { profile: { coins: 5 } } },
});
const withDocs = (docs, store = new MemoryStore()) => { for (const [name, doc] of Object.entries(docs)) store.save(name, doc); return store; };

test("the first start takes the old documents over and leaves them as the backup", () => {
  const docs = oldDocs(), store = withDocs(docs);
  const w = world(store);
  for (const name of Object.keys(docs)) {
    assert.deepEqual(readAll(store, name), docs[name], name);
    assert.deepEqual(store.load(name), docs[name], name + " as it was");
  }
  assert.equal(w.game._internals.history().length, 2);
  w.start();
  assert.deepEqual(w.game._internals.accounts.accounts, docs.accounts);
});

test("one player's change writes one record", async () => {
  const w = world(withDocs(oldDocs(), new CountingStore()));
  const ann = await w.join("Ann");
  await ann.signUp();
  w.game.tick();
  Object.assign(w.store, { puts: [], docs: [] });
  await ann.send({ type: "UPDATE_PROFILE", display_name: "Annie" });
  await ann.send({ type: "CLOUD_SAVE", save: { profile: { coins: 7 } } });
  const id = ann.ws.last("AUTH_OK").account.account_id;
  assert.deepEqual(w.store.puts.filter((x) => !x.startsWith("session:")), ["account:" + id, "cloud:" + id]);
  assert.deepEqual(w.store.docs, [], "no whole document");
});

test("the backup is renewed once a day", async () => {
  const w = world(new CountingStore());
  const ann = await w.join("Ann");
  await ann.signUp();
  w.game.tick();
  assert.equal(w.store.load("accounts").length, 1);
  await ann.send({ type: "UPDATE_PROFILE", display_name: "Annie" });
  w.now += DAY - 1000;
  w.game.tick();
  assert.equal(w.store.load("accounts")[0].display_name, "Ann");
  w.now += 2000;
  w.game.tick();
  assert.equal(w.store.load("accounts")[0].display_name, "Annie");
});

test("after going back to an older server and forward again nobody is missing", () => {
  const store = withDocs(oldDocs());
  let w = world(store);
  w.game.tick();
  // Since the backup: a new account, known only as a record.
  w.game._internals.accounts.accounts.push({ id: "a4", created_at: "2026-02-01", stats: {} });
  w.game._internals.accounts.byId.set("a4", w.game._internals.accounts.accounts.at(-1));
  w.game._internals.accounts.saveAccounts("a4");
  w.game._internals.accounts.get("a2").stats.coins_won = 99;
  w.game._internals.accounts.saveAccounts("a2");
  // The older server starts from the document, changes one account, deletes one and adds one.
  const doc = store.load("accounts");
  doc[0].display_name = "Changed";
  doc.splice(2, 1); // and deletes a3
  doc.push({ id: "a5", created_at: "2026-02-02", stats: {} });
  store.save("accounts", doc);
  w = world(store);
  assert.deepEqual(w.game._internals.accounts.accounts.map((a) => a.id), ["a1", "a2", "a4", "a5"]);
  assert.equal(w.game._internals.accounts.get("a1").display_name, "Changed");
  assert.equal(w.game._internals.accounts.get("a2").stats.coins_won, 99, "newer than the document, and untouched by the older server");
  assert.equal(readAll(store, "accounts").length, 4);
});

test("a deleted account is gone from the records and the backup at once", async () => {
  const w = world();
  const ann = await w.join("Ann"), bob = await w.join("Bob");
  await ann.signUp();
  await bob.signUp();
  await ann.send({ type: "CLOUD_SAVE", save: { profile: { coins: 7 } } });
  const id = ann.ws.last("AUTH_OK").account.account_id;
  w.now += 2 * DAY;
  w.game.tick();
  assert.ok(JSON.stringify(w.store.data).includes(id));
  await ann.send({ type: "DELETE_ACCOUNT", password: "password123" });
  assert.ok(ann.ws.last("ACCOUNT_DELETED"));
  const kept = JSON.stringify(w.store.data) + JSON.stringify(Object.values(w.store.kinds).map((m) => [...m]));
  assert.ok(!kept.includes(id));
  assert.ok(!kept.includes("ann@example.com"));
  assert.equal(readAll(w.store, "accounts").length, 1);
});

test("someone who comes back every week stays signed in over restarts", async () => {
  const w = world();
  const ann = await w.join("Ann");
  await ann.signUp();
  const token = ann.ws.last("AUTH_OK").session_token;
  for (let week = 0; week < 8; week++) {
    w.now += 7 * DAY;
    w.start();
    const back = await w.join("Ann", { session_token: token });
    assert.equal(back.ws.last("WELCOME").auth_error, null, "week " + week);
  }
});

test("history stays in order and within its limit, also in files", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-records-"));
  const store = new JsonStore(dir);
  const rows = createRecords({ store, name: "history" });
  rows.load();
  for (const day of ["03", "01", "02"]) rows.put(`2026-01-${day}|r${day}`, { result_id: "r" + day });
  rows.drop(["2026-01-01|r01"]);
  assert.deepEqual(readAll(store, "history").map((r) => r.result_id), ["r02", "r03"]);
  fs.rmSync(dir, { recursive: true });
});

test("a sign-in writes and ends only itself", async () => {
  const w = world(new CountingStore());
  const ann = await w.join("Ann"), bob = await w.join("Bob");
  await ann.signUp();
  w.now += 1000;
  await w.join("Ann", { session_token: ann.ws.last("AUTH_OK").session_token }); // used again
  w.store.puts = [];
  await bob.signUp();
  assert.equal(w.store.puts.filter((x) => x.startsWith("sign_in:")).length, 1);
  await bob.send({ type: "LOGOUT", session_token: bob.ws.last("AUTH_OK").session_token });
  assert.equal(Object.keys(readAll(w.store, "sessions")).length, 1);
});
