"use strict";
// Friends list, blocking, reports and the admin's answers to them.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  count(type) { return this.inbox.filter((m) => m.type === type).length; }
}
const DAY = 24 * 60 * 60_000;
const google = { boss: { sub: "g1", email: "boss@example.com", email_verified: true, name: "Boss", firebase: { sign_in_provider: "google.com" } } };

function setup(store = new MemoryStore()) {
  let now = Date.UTC(2027, 0, 1, 12, 0, 0);
  const game = createGameServer({
    store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0,
    autoTournaments: false, rollDie: () => 6, botFillMs: false, adminEmails: ["boss@example.com"],
    social: { providers: ["google"], webConfig: {}, startUrl: (state) => "https://x/?state=" + state, verify: async (t) => google[t] },
  });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    c.player_id = ws.last("WELCOME").player_id;
    c.reconnect_token = ws.last("WELCOME").reconnect_token;
    c.error = async (msg) => { const n = ws.count("ERROR"); await c.send(msg); return ws.count("ERROR") > n ? ws.last("ERROR").reason : null; };
    c.friends = async () => { await c.send({ type: "FRIENDS" }); return ws.last("FRIENDS"); };
    return c;
  };
  const signedIn = async (name) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.account_id = c.ws.last("AUTH_OK").account.account_id;
    c.session_token = c.ws.last("AUTH_OK").session_token;
    return c;
  };
  const admin = async () => {
    const c = await client("Boss");
    await c.send({ type: "SOCIAL_SIGN_IN_START" });
    const started = c.ws.last("SOCIAL_SIGN_IN_URL");
    await game.socialAuth.complete(started.state, "boss");
    await c.send({ type: "SOCIAL_SIGN_IN_POLL", state: started.state, poll_secret: started.poll_secret });
    assert.equal(c.ws.last("AUTH_OK").account.is_admin, true);
    return c;
  };
  return { game, store, client, signedIn, admin, advance: (ms) => { now += ms; game.tick(); } };
}
async function befriend(a, b) {
  await a.send({ type: "FRIEND_REQUEST", player_id: b.player_id });
  await b.send({ type: "FRIEND_ACCEPT", account_id: a.account_id });
}
async function together(a, b) {
  await a.send({ type: "CREATE_ROOM", player_count: 2 });
  await b.send({ type: "JOIN_ROOM", code: a.ws.last("ROOM_CREATED").room.code });
}
async function startMatch(a, b) {
  await together(a, b);
  for (const c of [a, b]) await c.send({ type: "SET_READY", ready: true });
  await a.send({ type: "START_MATCH" });
  assert.ok(b.ws.last("MATCH_STARTED"));
}
const names = (rows) => rows.map((r) => r.display_name);

test("ask, accept, see who is online, remove", async () => {
  const { signedIn, client } = setup();
  const [ann, bob] = [await signedIn("Ann"), await signedIn("Bob")];
  await ann.send({ type: "FRIEND_REQUEST", player_id: bob.player_id });
  assert.equal(ann.ws.last("FRIEND_REQUEST_SENT").display_name, "Bob");
  assert.equal(bob.ws.last("FRIEND_REQUESTED").display_name, "Ann");
  assert.deepEqual(names(bob.ws.last("FRIENDS").requests), ["Ann"]);
  assert.deepEqual((await ann.friends()).friends, [], "not friends before Bob says yes");
  // Asking twice does not send it twice.
  await ann.send({ type: "FRIEND_REQUEST", player_id: bob.player_id });
  assert.equal((await bob.friends()).requests.length, 1);
  await bob.send({ type: "FRIEND_ACCEPT", account_id: ann.account_id });
  const row = ann.ws.last("FRIENDS").friends[0];
  assert.deepEqual([row.display_name, row.status, row.player_id], ["Bob", "online", bob.player_id]);
  assert.equal(ann.ws.last("FRIEND_ADDED").display_name, "Bob");
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: bob.player_id }), "ALREADY_FRIENDS");
  await bob.send({ type: "CREATE_ROOM", player_count: 2 });
  assert.equal((await ann.friends()).friends[0].status, "in_room");
  bob.conn.close();
  const off = (await ann.friends()).friends[0];
  assert.deepEqual([off.status, off.player_id], ["offline", null]);
  // Emails never reach friends.
  assert.ok(!JSON.stringify(ann.ws.last("FRIENDS")).includes("bob@"));
  const bob2 = await client("Bob", { session_token: bob.session_token });
  await ann.send({ type: "FRIEND_REMOVE", account_id: bob.account_id });
  assert.deepEqual((await ann.friends()).friends, []);
  assert.deepEqual((await bob2.friends()).friends, []);
});

test("two people asking each other become friends; declining is quiet", async () => {
  const { signedIn } = setup();
  const [ann, bob, cat] = [await signedIn("Ann"), await signedIn("Bob"), await signedIn("Cat")];
  await ann.send({ type: "FRIEND_REQUEST", player_id: bob.player_id });
  await bob.send({ type: "FRIEND_REQUEST", player_id: ann.player_id });
  assert.deepEqual(names((await ann.friends()).friends), ["Bob"]);
  await ann.send({ type: "FRIEND_REQUEST", player_id: cat.player_id });
  ann.ws.inbox = [];
  await cat.send({ type: "FRIEND_DECLINE", account_id: ann.account_id });
  assert.deepEqual(cat.ws.last("FRIENDS").requests, []);
  assert.equal(ann.ws.inbox.length, 0);
  assert.equal(await cat.error({ type: "FRIEND_ACCEPT", account_id: ann.account_id }), "REQUEST_GONE");
});

test("friends need accounts, and strangers' account ids are refused", async () => {
  const { signedIn, client } = setup();
  const [ann, bob, guest] = [await signedIn("Ann"), await signedIn("Bob"), await client("Guesty")];
  assert.equal(await guest.error({ type: "FRIEND_REQUEST", player_id: ann.player_id }), "FRIENDS_NEED_ACCOUNT");
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: guest.player_id }), "PLAYER_IS_GUEST");
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: ann.player_id }), "THAT_IS_YOU");
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: "nobody" }), "PLAYER_NOT_FOUND");
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", account_id: bob.account_id }), "PLAYER_NOT_FOUND");
  assert.equal((await guest.friends()).signed_in, false);
});

test("people you played with can be added later, even when offline", async () => {
  const { signedIn } = setup();
  const [ann, bob] = [await signedIn("Ann"), await signedIn("Bob")];
  await startMatch(ann, bob);
  await bob.send({ type: "LEAVE_ROOM" });
  bob.conn.close();
  assert.deepEqual(names((await ann.friends()).recent), ["Bob"]);
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", account_id: bob.account_id }), null);
  assert.ok(ann.ws.last("FRIEND_REQUEST_SENT"));
});

test("blocking stops chat, reactions, voice, invites, requests and random matches, without telling", async () => {
  const { game, signedIn } = setup();
  const [ann, bob, cat] = [await signedIn("Ann"), await signedIn("Bob"), await signedIn("Cat")];
  await befriend(ann, bob);
  await startMatch(ann, bob);
  for (const c of [ann, bob]) await c.send({ type: "VOICE_STATE", listening: true, mic: true });
  await bob.send({ type: "CHAT_SEND", text: "before" });
  await ann.send({ type: "BLOCK_PLAYER", player_id: bob.player_id });
  assert.equal(ann.ws.last("PLAYER_BLOCKED").display_name, "Bob");
  assert.deepEqual(names(ann.ws.last("FRIENDS").blocked), ["Bob"]);
  assert.deepEqual((await bob.friends()).friends, [], "no longer friends");
  assert.deepEqual((await bob.friends()).blocked, []);
  for (const [from, to] of [[bob, ann], [ann, bob]]) {
    to.ws.inbox = []; from.ws.inbox = [];
    await from.send({ type: "CHAT_SEND", text: "psst" });
    await from.send({ type: "EMOTE", emote: "angry" });
    await from.send({ type: "VOICE_DATA", seq: 1, data: "AAAA" });
    assert.deepEqual(to.ws.inbox, [], "nothing arrives");
    assert.equal(from.ws.last("CHAT").message.text, "psst", "the sender still sees their own line");
  }
  await ann.send({ type: "CHAT_HISTORY" });
  assert.deepEqual(names(ann.ws.last("CHAT_HISTORY").messages), ["Ann"]);
  await ann.send({ type: "LEAVE_ROOM" });
  await bob.send({ type: "LEAVE_ROOM" });
  ann.ws.inbox = [];
  await bob.send({ type: "CREATE_ROOM", player_count: 2 });
  game._internals.history().push({ match_id: "m0", completed_at: "2027-01-01T00:00:00Z", status: "COMPLETED", players: [ann, bob].map((c, i) => ({ player_id: c.player_id, account_id: null, display_name: "", place: i + 1 })) });
  assert.equal(await bob.error({ type: "INVITE_PLAYER", player_id: ann.player_id }), null);
  assert.equal(await bob.error({ type: "FRIEND_REQUEST", player_id: ann.player_id }), null);
  assert.ok(bob.ws.last("INVITE_SENT") && bob.ws.last("FRIEND_REQUEST_SENT"));
  assert.equal(ann.ws.last("INVITE"), null);
  assert.deepEqual((await ann.friends()).requests, []);
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: bob.player_id }), "UNBLOCK_FIRST");
  // Random matches: Ann's search never joins Bob's; Cat's does.
  await bob.send({ type: "LEAVE_ROOM" });
  await bob.send({ type: "QUICK_MATCH", player_count: 2 });
  await ann.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(ann.ws.last("MATCHMAKING_STATUS").status, "SEARCHING");
  await cat.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.equal(cat.ws.last("MATCHMAKING_STATUS").status, "MATCH_FOUND");
  assert.ok(cat.ws.last("MATCHMAKING_STATUS").room.players.some((p) => p.player_id === bob.player_id));
  await ann.send({ type: "UNBLOCK_PLAYER", account_id: bob.account_id });
  assert.deepEqual(ann.ws.last("FRIENDS").blocked, []);
  assert.equal(await ann.error({ type: "FRIEND_REQUEST", player_id: bob.player_id }), null);
});

test("guests can block and be blocked, and it survives a server restart", async () => {
  const first = setup();
  const [ann, guest] = [await first.signedIn("Ann"), await first.client("Guesty")];
  await together(ann, guest);
  await guest.send({ type: "BLOCK_PLAYER", player_id: ann.player_id });
  assert.deepEqual(names(guest.ws.last("FRIENDS").blocked), ["Ann"]);
  first.game.flush();
  const again = setup(first.store);
  const ann2 = await again.client("Ann", { session_token: ann.session_token });
  const guest2 = await again.client("Guesty", { reconnect_token: guest.reconnect_token });
  assert.equal(guest2.player_id, guest.player_id);
  await ann2.send({ type: "CHAT_SEND", text: "hello?" });
  assert.equal(guest2.ws.last("CHAT"), null);
  await guest2.send({ type: "UNBLOCK_PLAYER", player_id: ann.player_id });
  await ann2.send({ type: "CHAT_SEND", text: "hello again" });
  assert.equal(guest2.ws.last("CHAT").message.text, "hello again");
});

test("a report keeps only the reported player's words, and only the admin sees it", async () => {
  const { signedIn, client, admin, store } = setup();
  const [ann, guest, boss] = [await signedIn("Ann"), await client("Rude"), await admin()];
  await together(ann, guest);
  await ann.send({ type: "CHAT_SEND", text: "please stop" });
  await guest.send({ type: "CHAT_SEND", text: "you are awful" });
  assert.equal(await ann.error({ type: "REPORT_PLAYER", player_id: guest.player_id, reason: "nonsense" }), "PICK_A_REASON");
  assert.equal(await ann.error({ type: "REPORT_PLAYER", player_id: ann.player_id, reason: "chat" }), "THAT_IS_YOU");
  guest.ws.inbox = [];
  await ann.send({ type: "REPORT_PLAYER", player_id: guest.player_id, reason: "chat", note: "keeps  insulting" });
  assert.equal(ann.ws.last("REPORT_SENT").display_name, "Rude");
  assert.deepEqual(guest.ws.inbox, [], "the reported player is not told");
  assert.equal(boss.ws.last("REPORT_RECEIVED").display_name, "Rude");
  // Reporting the same player again in the same room updates the report.
  await ann.send({ type: "REPORT_PLAYER", player_id: guest.player_id, reason: "voice", note: "" });
  assert.equal(store.data.reports.length, 1);
  assert.equal(boss.ws.count("REPORT_RECEIVED"), 1);
  await boss.send({ type: "ADMIN_REPORTS" });
  const list = boss.ws.last("ADMIN_REPORTS");
  assert.equal(list.open_count, 1);
  const r = list.reports[0];
  assert.deepEqual([r.target_name, r.reporter_name, r.reason, r.times_reported], ["Rude", "Ann", "voice", 1]);
  assert.deepEqual(r.messages.map((m) => m.text), ["you are awful"]);
  assert.equal(await ann.error({ type: "ADMIN_REPORTS" }), "ADMIN_ONLY");
  assert.equal(await ann.error({ type: "ADMIN_REPORT_ACTION", report_id: r.report_id, action: "mute_1" }), "ADMIN_ONLY");
});

test("the admin can pause a player's chat, undo it, and reset a bad name", async () => {
  const { signedIn, admin, advance, store } = setup();
  const [ann, bob, boss] = [await signedIn("Ann"), await signedIn("Bob"), await admin()];
  await together(ann, bob);
  await bob.send({ type: "VOICE_STATE", listening: true, mic: true });
  await ann.send({ type: "VOICE_STATE", listening: true, mic: false });
  await ann.send({ type: "REPORT_PLAYER", player_id: bob.player_id, reason: "chat" });
  await boss.send({ type: "REPORT_PLAYER", player_id: bob.player_id, reason: "name" });
  await boss.send({ type: "ADMIN_REPORTS" });
  const id = boss.ws.last("ADMIN_REPORTS").reports[0].report_id;
  const act = (action) => boss.send({ type: "ADMIN_REPORT_ACTION", report_id: id, action });
  assert.equal(await boss.error({ type: "ADMIN_REPORT_ACTION", report_id: id, action: "toString" }), "UNKNOWN_ACTION");
  await act("mute_1");
  assert.equal(boss.ws.last("ADMIN_REPORTS").open_count, 0, "a mute answers every open report about them");
  assert.ok(boss.ws.last("ADMIN_REPORTS").reports[0].muted_until);
  assert.equal(bob.ws.last("CHAT_MUTED").days, 1);
  assert.equal(await bob.error({ type: "CHAT_SEND", text: "hi" }), "CHAT_MUTED");
  assert.equal(await bob.error({ type: "EMOTE", emote: "love" }), "CHAT_MUTED");
  assert.equal(await bob.error({ type: "VOICE_STATE", listening: true, mic: true }), "CHAT_MUTED");
  assert.equal(await bob.error({ type: "VOICE_STATE", listening: true, mic: false }), null, "they can still listen");
  await bob.send({ type: "VOICE_DATA", seq: 1, data: "AAAA" });
  assert.equal(ann.ws.last("VOICE_DATA"), null);
  await act("unmute");
  assert.equal(await bob.error({ type: "CHAT_SEND", text: "hi" }), null);
  await act("mute_1");
  advance(DAY + 1000);
  assert.equal(boss.ws.last("ERROR") && boss.ws.last("ERROR").reason, "UNKNOWN_ACTION");
  const bobRoom = await bob.error({ type: "CHAT_SEND", text: "back" });
  assert.notEqual(bobRoom, "CHAT_MUTED", "it ends by itself");
  await act("reset_name");
  assert.match(bob.ws.last("PROFILE_UPDATED").display_name, /^Player \d{4}$/);
  assert.match(bob.ws.last("PROFILE_UPDATED").account.display_name, /^Player \d{4}$/);
  const { audit } = store.data.reports.find((r) => r.id === id);
  assert.ok(audit.length >= 2 && audit.every((x) => x.by === boss.ws.last("AUTH_OK").account.account_id && x.at && x.action), "who decided what is kept");
  assert.equal(JSON.stringify(boss.ws.last("ADMIN_REPORTS")).includes('"audit"'), false);
});

test("reports are deleted after 90 days", async () => {
  const { signedIn, store, advance } = setup();
  const [ann, bob] = [await signedIn("Ann"), await signedIn("Bob")];
  await ann.send({ type: "REPORT_PLAYER", player_id: bob.player_id, reason: "other", note: "hm" });
  advance(89 * DAY);
  assert.equal(store.data.reports.length, 1);
  advance(2 * DAY);
  assert.equal(store.data.reports.length, 0);
});

test("a deleted account leaves every friends list, block list and report", async () => {
  const { signedIn, client, store } = setup();
  const [zelda, bob, cat, guest] = [await signedIn("Zelda"), await signedIn("Bob"), await signedIn("Cat"), await client("Guesty")];
  await befriend(zelda, bob);
  await zelda.send({ type: "FRIEND_REQUEST", player_id: cat.player_id });
  await guest.send({ type: "BLOCK_PLAYER", player_id: zelda.player_id });
  await bob.send({ type: "REPORT_PLAYER", player_id: zelda.player_id, reason: "chat" });
  await zelda.send({ type: "REPORT_PLAYER", player_id: cat.player_id, reason: "chat" });
  await zelda.send({ type: "DELETE_ACCOUNT", password: "password123" });
  for (const [name, value] of Object.entries(store.data)) {
    const text = JSON.stringify(value).toLowerCase();
    for (const word of [zelda.account_id, "zelda"]) assert.ok(!text.includes(word), `${word} is still in "${name}"`);
  }
  assert.equal(store.data.reports.length, 1, "the report they made stays, without them");
  assert.ok(!JSON.stringify(store.data.reports).includes(zelda.player_id));
  assert.deepEqual((await bob.friends()).friends, []);
  assert.deepEqual((await cat.friends()).requests, []);
});

test("online list: names only of friends and recent players; strangers are just a number", async () => {
  const { game, client, signedIn } = setup();
  const ann = await signedIn("Ann"), bob = await signedIn("Bob"), cat = await client("Cat"), dan = await client("Dan");
  const seen = async (c) => { await c.send({ type: "ONLINE_PLAYERS" }); return c.ws.last("PRESENCE").players.map((p) => p.display_name + " " + p.relation).sort(); };
  for (const c of [ann, bob, cat, dan]) assert.deepEqual(await seen(c), [], "strangers see no names");
  assert.equal(ann.ws.last("PRESENCE").online_count, 4, "but everyone is counted");
  await ann.send({ type: "CREATE_ROOM", player_count: 2 });
  assert.equal(await ann.error({ type: "INVITE_PLAYER", player_id: dan.player_id }), "INVITE_FRIENDS_ONLY");
  assert.equal(dan.ws.last("INVITE"), null);
  // Friends, without ever playing together.
  await ann.send({ type: "FRIEND_REQUEST", player_id: bob.player_id });
  await bob.send({ type: "FRIEND_ACCEPT", account_id: ann.account_id });
  assert.deepEqual(await seen(ann), ["Bob friend"]);
  assert.deepEqual(await seen(bob), ["Ann friend"]);
  assert.equal(await ann.error({ type: "INVITE_PLAYER", player_id: bob.player_id }), null);
  assert.equal(bob.ws.last("INVITE").from_name, "Ann");
  // A finished match makes an account and a guest known to each other.
  await ann.send({ type: "LEAVE_ROOM" });
  await ann.send({ type: "CREATE_ROOM", player_count: 2 });
  await cat.send({ type: "JOIN_ROOM", code: ann.ws.last("ROOM_CREATED").room.code });
  await cat.send({ type: "SET_READY", ready: true });
  await ann.send({ type: "START_MATCH" });
  assert.deepEqual(await seen(cat), [], "not before the match is over");
  await cat.send({ type: "LEAVE_ROOM" });
  assert.ok(ann.ws.last("MATCH_COMPLETED"));
  assert.deepEqual(await seen(cat), ["Ann recent"]);
  assert.deepEqual(await seen(ann), ["Bob friend", "Cat recent"]);
  // The automatic updates follow the same rule.
  for (const c of [ann, cat, dan]) c.ws.inbox = [];
  game.broadcastPresence();
  assert.deepEqual([ann, cat, dan].map((c) => c.ws.last("PRESENCE").players.length), [2, 1, 0]);
  // Blocking hides both from each other.
  await cat.send({ type: "BLOCK_PLAYER", player_id: ann.player_id });
  assert.deepEqual(await seen(cat), []);
  assert.deepEqual(await seen(ann), ["Bob friend"]);
});

test("online list: 1,000 players with 5,000 matches is quick to send", async () => {
  const { game } = setup();
  const people = [];
  for (let i = 0; i < 1000; i++) {
    const ws = new FakeSocket();
    await game.connect(ws, "127.0.0.1").message(JSON.stringify({ type: "HELLO", display_name: "P" + i }));
    people.push(ws.last("WELCOME").player_id);
  }
  for (let i = 0; i < 5000; i++) game._internals.history().push({ match_id: "m" + i, players: [0, 1, 2, 3].map((k) => ({ player_id: people[(i * 7 + k * 13) % 1000], account_id: null })) });
  const start = Date.now();
  game.broadcastPresence();
  const took = Date.now() - start;
  console.log("broadcast ms:", took);
  assert.ok(took < 1500, "took " + took + " ms");
});

test("with many people online, who is online is told in portions, and a newcomer at once", async () => {
  const { client, game } = setup();
  const crowd = [];
  for (let i = 0; i < 450; i++) crowd.push(await client("P" + i));
  const told = () => crowd.filter((c) => (c.ws.last("PRESENCE") || {}).online_count === 450).length;
  game.broadcastPresence();
  assert.equal(told(), 200, "the others wait, so that rolls fit in between");
  await new Promise((r) => setTimeout(r, 60));
  assert.equal(told(), 450);
  const late = await client("Late");
  assert.ok(late.ws.last("PRESENCE").online_count >= 450);
  assert.equal(late.ws.last("PRESENCE").players.length, 0);
});

test("a mistake while the online list is made does not end it for good", async () => {
  const { client, game } = setup();
  const a = await client("Ann");
  const wait = () => new Promise((r) => setTimeout(r, 20));
  await wait();
  const { players } = game._internals, values = players.values, quiet = console.error;
  let broke = 0;
  console.error = () => {};
  await client("Bob"); // the next list is on its way
  players.values = () => { broke++; throw Error("broken"); };
  await wait();
  players.values = values;
  console.error = quiet;
  assert.equal(broke, 1);
  const before = a.ws.count("PRESENCE");
  await client("Cem");
  await wait();
  assert.ok(a.ws.count("PRESENCE") > before);
});
