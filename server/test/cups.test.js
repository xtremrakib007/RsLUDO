"use strict";
// Real cups: entry fees in cup coins, admin-set round times, READY check-in,
// walkovers for no-shows, cup points and prizes, and live watching for everyone.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const T = require("../src/tournaments");
const wallet = require("../src/wallet");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  all(type) { return this.inbox.filter((m) => m.type === type); }
}

const MIN = 60_000;

function setup(extra = {}) {
  let now = Date.UTC(2027, 0, 1, 12, 0, 0);
  const store = extra.store || new MemoryStore();
  const game = createGameServer({
    store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0,
    autoTournaments: false, rollDie: () => 6, checkinMs: 5 * MIN, ...extra,
  });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, conn, name, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  const signedIn = async (name, coinsWon = 0) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.account_id = c.ws.last("AUTH_OK").account.account_id;
    game._internals.accounts.get(c.account_id).stats.coins_won = coinsWon;
    return c;
  };
  return { game, store, client, signedIn, advance: (ms) => { now += ms; game.tick(); }, now: () => now };
}

const iso = (ms) => new Date(ms).toISOString();
const coinsOf = (game, c) => wallet.balance(game._internals.accounts.get(c.account_id));

test("cup coins: entry fee is taken on joining, refunded on withdrawing, refused when short", async () => {
  const { game, signedIn, now } = setup();
  const cup = game.admin.createTournament({ approval: false, name: "Friday Cup", capacity: 4, entry_fee: 100, starts_at: now() + 60 * MIN, round_times: [now() + 70 * MIN, now() + 90 * MIN] });
  const rich = await signedIn("Rich", 250);
  const poor = await signedIn("Poor", 40);
  await rich.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(coinsOf(game, rich), 150);
  assert.equal(rich.ws.last("ACCOUNT").account.cup_coins, 150, "the app sees the new balance");
  await poor.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(poor.ws.last("ERROR").reason, "NOT_ENOUGH_COINS");
  assert.equal(coinsOf(game, poor), 40, "a refused entry takes nothing");
  const t = game._internals.tournaments.get(cup.tournament_id);
  assert.equal(t.pool, 100);
  await rich.send({ type: "TOURNAMENT_WITHDRAW", tournament_id: cup.tournament_id });
  assert.equal(coinsOf(game, rich), 250, "withdrawing gives the fee back");
  assert.equal(t.pool, 0);
});

test("cup times: sign-ups close, each round opens at its time, and READY starts the match", async () => {
  const { game, signedIn, advance, now } = setup();
  const start = now();
  const cup = game.admin.createTournament({ approval: false, name: "Evening Cup", capacity: 4, entry_fee: 0, starts_at: start + 60 * MIN, round_times: [start + 70 * MIN, start + 100 * MIN] });
  const ps = [];
  for (const n of ["Ann", "Ben", "Cat", "Dan"]) ps.push(await signedIn(n));
  for (const p of ps) await p.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  const t = game._internals.tournaments.get(cup.tournament_id);
  assert.equal(t.status, "REGISTRATION", "a full cup with a set time waits for its time");
  // Casual games are fine while waiting for your round.
  await ps[0].send({ type: "CREATE_ROOM", player_count: 2 });
  assert.ok(ps[0].ws.last("ROOM_CREATED"));
  advance(61 * MIN);
  assert.equal(t.status, "IN_PROGRESS");
  assert.ok(t.rounds[0].every((m) => m.status === "PENDING"), "round 1 waits for its start time");
  await ps[0].send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assert.equal(ps[0].ws.last("ERROR").reason, "NO_MATCH_OPEN");
  const update = ps[1].ws.last("TOURNAMENT_UPDATE").tournament;
  assert.equal(update.my_match.opens_at, iso(start + 70 * MIN), "players see when their match opens");
  assert.equal(update.round_times.length, 2);

  advance(10 * MIN);
  assert.ok(t.rounds[0].every((m) => m.status === "CHECKIN"));
  const call = ps[0].ws.last("TOURNAMENT_CALL");
  assert.ok(call && call.opponent_name && call.checkin_ms_left === 5 * MIN, "both players are called with 5 minutes to press READY");
  const m0 = t.rounds[0][0];
  const [x, y] = m0.players.map((id) => ps.find((p) => p.account_id === id));
  await x.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assert.equal(m0.status, "CHECKIN", "one ready player waits for the other");
  assert.equal(y.ws.last("TOURNAMENT_UPDATE").tournament.my_match.opponent_ready, true);
  await y.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  assert.equal(m0.status, "PLAYING");
  assert.ok(x.ws.last("MATCH_STARTED") && y.ws.last("MATCH_STARTED"));
  assert.equal(x.ws.last("MATCH_STARTED").room.tournament_rounds, 2);
});

test("walkover: the player who came wins and gets the points; nobody came means both are out", async () => {
  const { game, signedIn, advance, now } = setup();
  const start = now();
  const cup = game.admin.createTournament({ approval: false, name: "Cup", capacity: 4, entry_fee: 100, starts_at: start + 10 * MIN, round_times: [start + 20 * MIN, start + 40 * MIN] });
  const ps = [];
  for (const n of ["Ann", "Ben", "Cat", "Dan"]) ps.push(await signedIn(n, 100));
  for (const p of ps) await p.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  advance(20 * MIN);
  const t = game._internals.tournaments.get(cup.tournament_id);
  const byId = (id) => ps.find((p) => p.account_id === id);
  const [m0, m1] = t.rounds[0];
  // Match 1: only one player comes. Match 2: nobody comes.
  const comer = byId(m0.players[0]);
  await comer.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  advance(5 * MIN);
  assert.equal(m0.status, "COMPLETED");
  assert.equal(m0.result, "walkover");
  assert.equal(m0.winner, comer.account_id);
  assert.deepEqual(m0.no_show, [m0.players[1]]);
  assert.equal(m1.result, "no_contest");
  assert.equal(m1.winner, null);
  // Their next opponent goes through: the final is settled without play and the cup ends.
  assert.equal(t.status, "COMPLETED");
  assert.equal(t.champion, comer.account_id);
  assert.equal(t.runner_up, null, "nobody played the final, so there is no runner-up");
  assert.deepEqual(t.points, { [comer.account_id]: 10 + 20 + 50 });
  assert.equal(game._internals.accounts.get(comer.account_id).stats.cup_points, 80);
  // The whole pool (4 x 100) goes to the champion: nobody else earned a share.
  assert.equal(coinsOf(game, comer), 400);
  const detail = comer.ws.last("TOURNAMENT_UPDATE").tournament;
  assert.equal(detail.rounds[0][0].result, "walkover");
  assert.deepEqual(detail.rounds[0][0].no_show_names.length, 1);
  assert.equal(detail.my_prize, 400);
  assert.equal(detail.points[0].points, 80);
});

test("prizes: 60% champion, 30% runner-up, 5% each losing semi-finalist; points table ranks players", async () => {
  const { game, signedIn } = setup();
  const cup = game.admin.createTournament({ approval: false, name: "Quick paid", capacity: 4, entry_fee: 100 });
  const ps = [];
  for (const n of ["Ann", "Ben", "Cat", "Dan"]) ps.push(await signedIn(n, 100));
  for (const p of ps) await p.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  const t = game._internals.tournaments.get(cup.tournament_id);
  assert.equal(t.status, "IN_PROGRESS", "a cup with no set time starts when full");
  const byId = (id) => ps.find((p) => p.account_id === id);
  for (let guard = 0; guard < 6 && t.status === "IN_PROGRESS"; guard++) {
    for (const p of ps) await p.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
    for (const m of t.rounds.flat().filter((x) => x.status === "PLAYING")) await byId(m.players[1]).send({ type: "FORFEIT" });
  }
  assert.equal(t.status, "COMPLETED");
  const prizes = Object.values(t.prizes).sort((a, b) => b - a);
  assert.deepEqual(prizes, [240, 120, 20, 20]);
  assert.equal(t.prizes[t.champion], 240);
  assert.equal(t.prizes[t.runner_up], 120);
  await ps[0].send({ type: "TOURNAMENT_POINTS" });
  const table = ps[0].ws.last("TOURNAMENT_POINTS");
  assert.equal(table.entries[0].display_name, byId(t.champion).name);
  assert.equal(table.entries[0].points, 10 + 10 + 20 + 50);
  assert.equal(table.entries[1].points, 10 + 20, "the runner-up won a semi-final and reached the final");
  assert.ok(!JSON.stringify(table).includes("@"), "no emails in the points table");
});

test("a cancelled cup gives every entry fee back", async () => {
  const { game, signedIn, now } = setup();
  const cup = game.admin.createTournament({ approval: false, name: "Cup", capacity: 8, entry_fee: 50, starts_at: now() + 60 * MIN });
  const a = await signedIn("Ann", 80);
  const b = await signedIn("Ben", 80);
  for (const p of [a, b]) await p.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(coinsOf(game, a), 30);
  game.admin.cancelTournament(cup.tournament_id, "Weather");
  assert.equal(coinsOf(game, a), 80);
  assert.equal(coinsOf(game, b), 80);
  assert.equal(a.ws.last("ACCOUNT").account.cup_coins, 80);
});

test("a cup with too few players at closing time is cancelled and refunded", async () => {
  const { game, signedIn, advance, now } = setup();
  const cup = game.admin.createTournament({ approval: false, name: "Lonely Cup", capacity: 4, entry_fee: 30, starts_at: now() + 5 * MIN });
  const a = await signedIn("Ann", 30);
  await a.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(coinsOf(game, a), 0);
  advance(6 * MIN);
  assert.equal(game._internals.tournaments.get(cup.tournament_id).status, "CANCELLED");
  assert.equal(coinsOf(game, a), 30);
});

test("admin: create, start and cancel from the app", async () => {
  const store = new MemoryStore();
  // First server: make the account. Second server (same store): it is the admin.
  const first = setup({ store });
  const boss0 = await first.signedIn("Boss");
  const { game, client, signedIn, now } = setup({ store, adminAccounts: [boss0.account_id] });
  const token = boss0.ws.last("AUTH_OK").session_token;
  const boss = await client("Boss", { session_token: token });
  assert.equal(boss.ws.last("WELCOME").account.is_admin, true);
  const ann = await signedIn("Ann", 0);
  assert.equal(ann.ws.last("AUTH_OK").account.is_admin, false);
  const start = now();
  const body = { type: "ADMIN_CREATE_TOURNAMENT", name: "Grand Cup", capacity: 8, entry_fee: 25, starts_at: iso(start + 60 * MIN), round_times: [iso(start + 70 * MIN), iso(start + 90 * MIN), iso(start + 110 * MIN)] };
  await ann.send(body);
  assert.equal(ann.ws.last("ERROR").reason, "ADMIN_ONLY");
  await boss.send({ ...body, round_times: [iso(start + 70 * MIN), iso(start + 65 * MIN), iso(start + 110 * MIN)] });
  assert.equal(boss.ws.last("ERROR").reason, "INVALID_ROUND_TIMES", "round times must be in order");
  await boss.send({ ...body, round_times: [iso(start + 70 * MIN)] });
  assert.equal(boss.ws.last("ERROR").reason, "INVALID_ROUND_TIMES", "every round needs a time");
  await boss.send(body);
  const created = boss.ws.last("ADMIN_TOURNAMENT_CREATED").tournament;
  assert.equal(created.entry_fee, 25);
  assert.equal(created.round_times[2], iso(start + 110 * MIN));
  await ann.send({ type: "TOURNAMENT_LIST" });
  assert.equal(ann.ws.last("TOURNAMENT_LIST").is_admin, false);
  assert.ok(ann.ws.last("TOURNAMENT_LIST").tournaments.some((x) => x.name === "Grand Cup" && x.entry_fee === 25));
  await boss.send({ type: "ADMIN_START_TOURNAMENT", tournament_id: created.tournament_id });
  assert.equal(boss.ws.last("ERROR").reason, "NOT_ENOUGH_PLAYERS");
  await boss.send({ type: "ADMIN_CANCEL_TOURNAMENT", tournament_id: created.tournament_id });
  assert.equal(game._internals.tournaments.get(created.tournament_id).status, "CANCELLED");
});

test("admin by email needs a Google-verified account, never a typed password email", async () => {
  const { signedIn, game } = setup({ adminEmails: ["boss@example.com"] });
  const fake = await signedIn("Boss");
  assert.equal(fake.ws.last("AUTH_OK").account.is_admin, false, "an email typed with a password is not trusted");
  game._internals.accounts.get(fake.account_id).firebase_uid = "uid-1";
  await fake.send({ type: "ACCOUNT" });
  assert.equal(fake.ws.last("ACCOUNT").account.is_admin, true, "the same email verified by Google is");
});

test("live watching: anyone can watch a cup match, sees every move, and the players see the viewer count", async () => {
  const { game, client, signedIn } = setup();
  const cup = game.admin.createTournament({ approval: false, name: "Cup", capacity: 4 });
  const a = await signedIn("Ann");
  const b = await signedIn("Ben");
  for (const p of [a, b]) await p.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  game.admin.startTournament(cup.tournament_id);
  for (const p of [a, b]) await p.send({ type: "TOURNAMENT_READY", tournament_id: cup.tournament_id });
  const guest = await client("Guest");
  await guest.send({ type: "TOURNAMENT_LIST" });
  const live = guest.ws.last("TOURNAMENT_LIST").live;
  assert.equal(live.length, 1, "the live match is listed for everyone");
  assert.deepEqual(live[0].players.sort(), ["Ann", "Ben"]);
  await guest.send({ type: "TOURNAMENT_DETAIL", tournament_id: cup.tournament_id });
  assert.equal(guest.ws.last("TOURNAMENT_UPDATE").tournament.rounds[0][0].room_id, live[0].room_id, "the bracket line has a WATCH link");

  await guest.send({ type: "SPECTATE", room_id: live[0].room_id });
  const watching = guest.ws.last("SPECTATING");
  assert.equal(watching.room.status, "PLAYING");
  assert.equal(watching.spectator, true);
  assert.equal(a.ws.last("ROOM_SNAPSHOT").room.viewers, 1, "players see one person watching");
  const room = a.ws.last("MATCH_STARTED").room;
  const turnSeat = room.state.seats[room.state.turn_index];
  const turnPlayer = room.players.find((x) => x && x.seat === turnSeat).player_id;
  const mover = [a, b].find((p) => p.ws.last("AUTH_OK").player_id === turnPlayer);
  await mover.send({ type: "ROLL_REQUEST", action_id: "a1a1a1a1a1a1a1a1" });
  const seen = guest.ws.last("MATCH_EVENT");
  assert.ok(seen && seen.spectator, "the watcher sees the roll");
  // Watchers cannot play or chat.
  await guest.send({ type: "ROLL_REQUEST", action_id: "a2a2a2a2a2a2a2a2" });
  assert.equal(guest.ws.last("ERROR").reason, "MATCH_NOT_ACTIVE");
  await guest.send({ type: "CHAT", text: "hi" });
  assert.ok(guest.ws.last("ERROR"), "watchers cannot chat");
  await guest.send({ type: "RESYNC_REQUEST" });
  assert.equal(guest.ws.last("RESYNC").spectator, true);
  // The match ends: the watcher sees the result too.
  const loser = mover === a ? b : a;
  await loser.send({ type: "FORFEIT" });
  assert.ok(guest.ws.last("MATCH_COMPLETED").spectator);
  await guest.send({ type: "STOP_SPECTATING" });
  assert.ok(guest.ws.last("STOPPED_SPECTATING"));
});

test("only cup matches can be watched", async () => {
  const { client } = setup();
  const a = await client("A");
  const b = await client("B");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  const roomId = a.ws.last("MATCH_STARTED").room.room_id;
  const c = await client("C");
  await c.send({ type: "SPECTATE", room_id: roomId });
  assert.equal(c.ws.last("ERROR").reason, "NOT_WATCHABLE");
});

test("bracket: a no-contest slot lets the next opponent through", () => {
  const t = T.createTournament({ name: "Cup", capacity: 8 }, 0);
  for (const id of ["a", "b", "c", "d", "e", "f", "g", "h"]) T.register(t, { account_id: id, display_name: id }, 0);
  T.start(t, 1, () => 0);
  const opened = T.openDue(t, 2, 1000);
  assert.equal(opened.length, 4);
  // Match 0: nobody came. Match 1: played normally.
  T.resolveNoShow(t, t.rounds[0][0], 2000);
  const m1 = t.rounds[0][1];
  T.checkIn(t, m1.players[0], 3);
  T.checkIn(t, m1.players[1], 3);
  T.recordResult(t, 0, 1, m1.players[0], "completed", 4);
  const semi = t.rounds[1][0];
  assert.equal(semi.status, "COMPLETED", "the winner of match 1 goes through without a semi-final");
  assert.equal(semi.result, "bye");
  assert.equal(semi.winner, m1.players[0]);
  assert.equal(t.rounds[2][0].players[0], m1.players[0]);
});

test("join requests: the admin approves or declines; the fee is taken only on approval", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const boss0 = await first.signedIn("Boss");
  const { game, client, signedIn, now } = setup({ store, adminAccounts: [boss0.account_id] });
  const boss = await client("Boss", { session_token: boss0.ws.last("AUTH_OK").session_token });
  const cup = game.admin.createTournament({ name: "Invite Cup", capacity: 4, entry_fee: 50, starts_at: now() + 60 * MIN });
  const ann = await signedIn("Ann", 80);
  const ben = await signedIn("Ben", 80);
  await ann.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  await ben.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(coinsOf(game, ann), 80, "asking to join takes nothing");
  assert.equal(ann.ws.last("TOURNAMENT_UPDATE").tournament.request_status, "pending");
  await ann.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(ann.ws.last("ERROR").reason, "ALREADY_REQUESTED");
  const list = boss.ws.last("ADMIN_TOURNAMENTS").tournaments.find((t) => t.tournament_id === cup.tournament_id);
  assert.deepEqual(list.requests.map((r) => r.display_name).sort(), ["Ann", "Ben"], "the admin sees both requests as they come in");
  assert.equal(list.requests[0].cup_coins, 80);

  await ann.send({ type: "ADMIN_APPROVE_REQUEST", tournament_id: cup.tournament_id, account_id: ann.account_id });
  assert.equal(ann.ws.last("ERROR").reason, "ADMIN_ONLY");
  await boss.send({ type: "ADMIN_APPROVE_REQUEST", tournament_id: cup.tournament_id, account_id: ann.account_id });
  assert.equal(coinsOf(game, ann), 30, "the fee is taken on approval");
  assert.equal(ann.ws.last("TOURNAMENT_REQUEST_ANSWERED").approved, true);
  await boss.send({ type: "ADMIN_DECLINE_REQUEST", tournament_id: cup.tournament_id, account_id: ben.account_id });
  assert.equal(ben.ws.last("TOURNAMENT_REQUEST_ANSWERED").approved, false);
  assert.equal(coinsOf(game, ben), 80);
  await ben.send({ type: "TOURNAMENT_LIST" });
  assert.equal(ben.ws.last("TOURNAMENT_LIST").tournaments.find((t) => t.tournament_id === cup.tournament_id).request_status, "declined");
  await ben.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  assert.equal(ben.ws.last("ERROR").reason, "REQUEST_DECLINED");
  const t = game._internals.tournaments.get(cup.tournament_id);
  assert.deepEqual(t.entrants.map((e) => e.display_name), ["Ann"]);
  assert.equal(boss.ws.last("ADMIN_TOURNAMENTS").tournaments.find((x) => x.tournament_id === cup.tournament_id).requests.length, 0);

  // A request can be taken back while it waits; approving someone short of coins is refused.
  const cat = await signedIn("Cat", 60);
  await cat.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  await cat.send({ type: "TOURNAMENT_WITHDRAW", tournament_id: cup.tournament_id });
  assert.equal(cat.ws.last("TOURNAMENT_UPDATE").tournament.request_status, null);
  await cat.send({ type: "TOURNAMENT_REGISTER", tournament_id: cup.tournament_id });
  game._internals.accounts.get(cat.account_id).stats.coins_won = 10;
  await boss.send({ type: "ADMIN_APPROVE_REQUEST", tournament_id: cup.tournament_id, account_id: cat.account_id });
  assert.equal(boss.ws.last("ERROR").reason, "NOT_ENOUGH_COINS");
  assert.equal(t.requests.find((r) => r.account_id === cat.account_id).status, "PENDING", "the request still waits");
});
