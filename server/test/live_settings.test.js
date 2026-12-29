"use strict";
// Live settings: what the admin changes for every player without an app update.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { createRoutes } = require("../src/http_routes");
const { weekOf } = require("../src/live_settings");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { JsonStore, MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

const START = Date.UTC(2027, 0, 6, 12);

async function setup(store = new MemoryStore()) {
  const time = { now: START };
  const adminAccounts = [];
  const make = () => createGameServer({ store, clock: () => time.now, rateLimits: false, animationGrace: false, presenceDelayMs: 0, autoTournaments: false, botFillMs: 0, adminAccounts });
  let game = make();
  const client = async (name, sign = true) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: name, six_arms: true, snakes_ladders: true });
    if (sign) await send({ type: "EMAIL_CONTINUE", email: name.toLowerCase() + "@example.com", password: "password123" });
    return { ws, send, error: () => ws.last("ERROR")?.reason };
  };
  const boss = await client("Boss");
  adminAccounts.push(boss.ws.last("AUTH_OK").account.account_id);
  game.flush();
  game = make(); // The admin list is read at the start.
  const admin = await client("Boss");
  const change = async (changes) => { admin.ws.inbox.length = 0; await admin.send({ type: "ADMIN_LIVE_SETTINGS", changes }); return admin.ws.last("LIVE_SETTINGS")?.settings; };
  return { time, store, make, client, admin, change, game: () => game };
}

test("only the admin changes settings, and everyone connected gets them", async () => {
  const s = await setup();
  const ann = await s.client("Ann");
  assert.equal(ann.ws.last("WELCOME").live_settings.message, null);
  await ann.send({ type: "ADMIN_LIVE_SETTINGS", changes: { mission_factor: 3 } });
  assert.equal(ann.error(), "ADMIN_ONLY");
  await s.change({ message: { title: " Eid\nMubarak ", text: "Double coins all weekend!", days: 2 }, extra_coins: { factor: 2, days: 2 } });
  const got = ann.ws.last("LIVE_SETTINGS").settings;
  assert.equal(got.message.title, "Eid Mubarak");
  assert.equal(got.extra_coins.factor, 2);
  assert.equal(got.now, START / 1000);
  assert.equal(got.audit, undefined, "who changed what stays on the server");
  s.time.now += 2 * 86_400_000;
  const later = await s.client("Late", false);
  assert.equal(later.ws.last("WELCOME").live_settings.message, null, "it ends by itself");
  assert.equal(later.ws.last("WELCOME").live_settings.extra_coins, null);
});

test("wrong values change nothing", async () => {
  const s = await setup();
  const week = weekOf(START);
  const event = { title: "Week", stat: "wins", target: 3, coins: 300 };
  for (const changes of [
    {}, null, [], { unknown: 1 }, { __proto__: null, constructor: 1 }, { mission_factor: 4 }, { mission_factor: "2" }, { daily: [1, 2, 3] }, { daily: [50, 75, 100, 125, 150, 200, 999999] },
    { off: ["everything"] }, { extra_coins: { factor: 10, days: 1 } }, { extra_coins: { factor: 2, days: 400 } }, { message: { title: "", text: "x", days: 1 } },
    { message: { title: "x", text: "y".repeat(141), days: 1 } }, { event: { week: week + 60, event } }, { event: { week, event: { ...event, stat: "coins" } } },
    { event: { week, event: { ...event, coins: 1e9 } } }, { mission_factor: 2, daily: [0] }, { newest_build: -1 },
  ]) {
    assert.equal(await s.change(changes), undefined, JSON.stringify(changes));
    assert.equal(s.admin.error(), "INVALID_SETTING", JSON.stringify(changes));
  }
  assert.equal(s.game().liveSettings().version, 0);
});

test("weekly challenges, daily bonus and the rest are kept after a restart", async () => {
  const s = await setup();
  const week = weekOf(START);
  await s.change({ event: { week, event: { title: "Win Week", stat: "wins_online", target: 4, coins: 500 } } });
  await s.change({ event: { week: week + 1, event: { title: "Next", stat: "games", target: 9, coins: 200 } } });
  await s.change({ daily: [60, 80, 100, 130, 160, 220, 400], newest_build: 1510, mission_factor: 2 });
  const again = s.make().liveSettings();
  assert.equal(again.events[week].title, "Win Week");
  assert.equal(again.events[week + 1].target, 9);
  assert.equal(again.daily[6], 400);
  assert.equal(again.newest_build, 1510);
  const back = await s.change({ daily: null, event: { week, event: null }, mission_factor: 1 });
  assert.equal(back.daily, null);
  assert.deepEqual(Object.keys(back.events), [String(week + 1)]);
});

test("a feature that is off is refused, and comes back", async () => {
  const s = await setup();
  const ann = await s.client("Ann");
  await s.change({ off: ["voice", "chat", "coin_tables", "cups", "snakes_online", "six_players"] });
  assert.deepEqual(ann.ws.last("LIVE_SETTINGS").coin_entries, []);
  const refused = async (msg) => { ann.ws.inbox.length = 0; await ann.send(msg); assert.equal(ann.error(), "FEATURE_OFF", JSON.stringify(msg)); };
  await refused({ type: "QUICK_MATCH", player_count: 2, entry: 100 });
  await refused({ type: "QUICK_MATCH", player_count: 6 });
  await refused({ type: "CREATE_ROOM", player_count: 2, snakes_game: true });
  await refused({ type: "TOURNAMENT_REGISTER", tournament_id: "x" });
  await ann.send({ type: "CREATE_ROOM", player_count: 2 });
  assert.ok(ann.ws.last("ROOM_CREATED"), "everything else still works");
  await refused({ type: "CHAT_SEND", text: "hi" });
  await refused({ type: "EMOTE", emote: "laugh" });
  await refused({ type: "VOICE_STATE", listening: true, mic: true });
  await s.change({ off: [] });
  ann.ws.inbox.length = 0;
  await ann.send({ type: "CHAT_SEND", text: "hi" });
  assert.equal(ann.ws.last("CHAT").message.text, "hi");
});

test("extra coins count for online matches", async () => {
  const s = await setup();
  await s.change({ extra_coins: { factor: 2, days: 1 } });
  const ann = await s.client("Ann"), bob = await s.client("Bob");
  await ann.send({ type: "QUICK_MATCH", player_count: 2 });
  await bob.send({ type: "QUICK_MATCH", player_count: 2 });
  await bob.send({ type: "FORFEIT", action_id: crypto.randomUUID() });
  const result = ann.ws.last("MATCH_COMPLETED").result;
  assert.equal(result.players.find((p) => p.place === 1).coins, 200);
  assert.equal(result.players.find((p) => p.place === 2).coins, 0, "leaving still earns nothing");
  await ann.send({ type: "ACCOUNT" });
  assert.equal(ann.ws.last("ACCOUNT").account.stats.coins_won, 200, "and on the leaderboard");
});

test("apps that are not connected read them over HTTP", async () => {
  const s = await setup();
  await s.change({ mission_factor: 2 });
  const handle = createRoutes(s.game(), { signInTemplate: "" });
  const get = () => handle({ method: "GET", url: new URL("https://x.test/settings"), ip: "1.2.3.4", readBody: async () => "" });
  const res = await get();
  assert.equal(res.status, 200);
  assert.equal(res.headers["access-control-allow-origin"], "*");
  assert.equal(JSON.parse(res.body).mission_factor, 2);
  for (let i = 0; i < 60; i++) await get();
  assert.equal((await get()).status, 429);
});

test("they are kept by the file store too", async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-live-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const s = await setup(new JsonStore(dir));
  assert.equal((await s.change({ mission_factor: 2 })).mission_factor, 2);
  assert.equal(s.make().liveSettings().mission_factor, 2);
});
