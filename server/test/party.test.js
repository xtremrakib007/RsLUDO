"use strict";
// Team Up with a friend: two partners join by code, then search together and play on the
// same team (opposite seats) against random players or another pair.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const rules = require("../src/rules");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
}

function setup(extra = {}) {
  let now = 1_000_000;
  const store = extra.store || new MemoryStore();
  const game = createGameServer({ store, clock: () => now, rateLimits: false, turnTimeoutMs: 30_000, animationGrace: false, presenceDelayMs: 0, autoTournaments: false, ...extra });
  const client = async (name, hello = {}) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = {
      ws, conn, name,
      send: (msg) => conn.message(JSON.stringify(msg)),
      get id() { return ws.last("WELCOME").player_id; },
      room: () => (ws.last("MATCH_STARTED") || ws.last("RESYNC") || ws.last("ROOM_SNAPSHOT") || {}).room,
    };
    await c.send({ type: "HELLO", display_name: name, ...hello });
    return c;
  };
  return { game, store, client, advance: (ms) => { now += ms; game.tick(); } };
}

const seatOf = (room, c) => room.players.find((p) => p && p.player_id === c.id).seat;
const teamOf = (room, c) => seatOf(room, c) % 2;

/** Leader makes a party and the friend joins it by code. */
async function party(client, a = "Ana", b = "Ben") {
  const leader = await client(a);
  const friend = await client(b);
  await leader.send({ type: "CREATE_PARTY" });
  const code = leader.ws.last("ROOM_CREATED").room.code;
  await friend.send({ type: "JOIN_ROOM", code });
  return { leader, friend, code };
}

test("party: a friend joins by code and sits opposite, on the same team", async () => {
  const { client } = setup();
  const { leader, friend } = await party(client);
  const room = friend.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(room.party_lobby, true);
  assert.equal(room.team, true);
  assert.equal(room.quick, false);
  assert.equal(seatOf(room, leader), 0);
  assert.equal(seatOf(room, friend), 2, "partners sit opposite (Red and Yellow)");
  assert.ok(room.players.filter(Boolean).every((p) => p.party));
  assert.equal(room.host_id, leader.id);
  // A party takes one partner only.
  const third = await client("Cal");
  await third.send({ type: "JOIN_ROOM", code: room.code });
  assert.equal(third.ws.last("ERROR").reason, "ROOM_UNAVAILABLE");
});

test("party: searching needs the partner, and random players fill the other team", async () => {
  const { client } = setup();
  const leader = await client("Ana");
  await leader.send({ type: "CREATE_PARTY" });
  await leader.send({ type: "PARTY_SEARCH" });
  assert.equal(leader.ws.last("ERROR").reason, "PARTNER_NOT_HERE");
  const friend = await client("Ben");
  await friend.send({ type: "JOIN_ROOM", code: leader.ws.last("ROOM_CREATED").room.code });
  await friend.send({ type: "PARTY_SEARCH" }); // either partner can start the search
  const searching = leader.ws.last("MATCHMAKING_STATUS");
  assert.equal(searching.status, "SEARCHING", "both partners hear that the search started");
  assert.equal(searching.room.quick, true);
  assert.equal(searching.room.party_lobby, false);
  const x = await client("Xia");
  const y = await client("Yul");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  assert.equal(x.ws.last("MATCHMAKING_STATUS").room.room_id, searching.room.room_id, "a random player joins the pair's search");
  await y.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  const room = leader.ws.last("MATCH_STARTED").room;
  assert.ok(room, "the match starts when the other team is full");
  assert.equal(room.state.team, true);
  assert.equal(teamOf(room, leader), teamOf(room, friend), "the friends are partners");
  assert.equal(teamOf(room, x), teamOf(room, y), "the random players are the other team");
  assert.notEqual(teamOf(room, leader), teamOf(room, x));
  for (const c of [friend, x, y]) assert.ok(c.ws.last("MATCH_STARTED"));
});

test("party: a pair joins a search that already has random players and keeps its team", async () => {
  const { client } = setup();
  const x = await client("Xia");
  const y = await client("Yul");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await y.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  // The two random players sit Red and Green (different teams) until the pair arrives.
  const { leader, friend } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  const room = leader.ws.last("MATCH_STARTED").room;
  assert.ok(room, "pair + two waiting players = a full match");
  assert.equal(leader.ws.last("MATCHMAKING_STATUS").status, "MATCH_FOUND");
  assert.equal(teamOf(room, leader), teamOf(room, friend));
  assert.equal(teamOf(room, x), teamOf(room, y));
  assert.notEqual(teamOf(room, leader), teamOf(room, x));
  assert.deepEqual(room.players.map((p) => p.seat), [0, 1, 2, 3], "every colour is used once");
});

test("party: a pair never joins a search where it cannot sit together", async () => {
  const { client } = setup();
  const solos = [await client("S1"), await client("S2"), await client("S3")];
  for (const s of solos) await s.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  const { leader } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  const status = leader.ws.last("MATCHMAKING_STATUS");
  assert.equal(status.status, "SEARCHING", "three solo players leave no whole team free");
  assert.notEqual(status.room.room_id, solos[0].ws.last("MATCHMAKING_STATUS").room.room_id);
});

test("party: two pairs are matched against each other", async () => {
  const { client } = setup();
  const one = await party(client, "Ana", "Ben");
  const two = await party(client, "Cat", "Dov");
  await one.leader.send({ type: "PARTY_SEARCH" });
  await two.friend.send({ type: "PARTY_SEARCH" });
  const room = one.leader.ws.last("MATCH_STARTED").room;
  assert.ok(room);
  assert.equal(teamOf(room, one.leader), teamOf(room, one.friend));
  assert.equal(teamOf(room, two.leader), teamOf(room, two.friend));
  assert.notEqual(teamOf(room, one.leader), teamOf(room, two.leader));
});

test("party: a solo Team Up search does not pick up a pair still waiting in its party", async () => {
  const { client } = setup();
  const { leader } = await party(client);
  const solo = await client("Sol");
  await solo.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  assert.notEqual(solo.ws.last("MATCHMAKING_STATUS").room.room_id, leader.ws.last("ROOM_CREATED").room.room_id);
});

test("party: stopping the search puts both partners back in their party", async () => {
  const { client } = setup();
  const { leader, friend } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  const x = await client("Xia");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await friend.send({ type: "PARTY_CANCEL" });
  const update = leader.ws.last("PARTY_UPDATE");
  assert.equal(update.reason, "SEARCH_STOPPED");
  assert.equal(update.room.party_lobby, true);
  assert.equal(update.room.quick, false);
  assert.deepEqual(update.room.players.filter(Boolean).map((p) => p.display_name).sort(), ["Ana", "Ben"]);
  // The random player keeps searching on their own.
  const xRoom = x.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(xRoom.quick, true);
  assert.deepEqual(xRoom.players.filter(Boolean).map((p) => p.display_name), ["Xia"]);
  // The pair can search again.
  await leader.send({ type: "PARTY_SEARCH" });
  assert.equal(leader.ws.last("MATCHMAKING_STATUS").status, "SEARCHING");
});

test("party: if a partner leaves during the search, the other stops searching and waits for a partner", async () => {
  const { client } = setup();
  const { leader, friend } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  const x = await client("Xia");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await leader.send({ type: "LEAVE_ROOM" });
  const update = friend.ws.last("PARTY_UPDATE");
  assert.equal(update.reason, "PARTNER_LEFT");
  assert.equal(update.room.party_lobby, true);
  assert.equal(update.room.host_id, friend.id, "the one left leads the party now");
  assert.deepEqual(update.room.players.filter(Boolean).map((p) => p.display_name), ["Ben"]);
  // Someone new can join the party with its code, and they team up.
  const newFriend = await client("Neo");
  await newFriend.send({ type: "JOIN_ROOM", code: update.room.code });
  const room = newFriend.ws.last("ROOM_SNAPSHOT").room;
  assert.equal(teamOf(room, newFriend), teamOf(room, friend));
  // Nobody was matched with only half of the pair.
  const y = await client("Yul");
  const z = await client("Zed");
  await y.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await z.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  assert.equal(friend.ws.last("MATCH_STARTED"), null);
});

test("party: a partner who goes offline during the search is dropped after the grace time and the pair stops searching", async () => {
  const { client, advance } = setup();
  const { leader, friend } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  friend.conn.close();
  // Random players never fill a search while one partner is away.
  const x = await client("Xia");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  assert.notEqual(x.ws.last("MATCHMAKING_STATUS").room.room_id, leader.ws.last("MATCHMAKING_STATUS").room.room_id);
  advance(21_000);
  const update = leader.ws.last("PARTY_UPDATE");
  assert.equal(update.reason, "PARTNER_LEFT");
  assert.equal(update.room.party_lobby, true);
});

test("party: a partner who drops out briefly while waiting in the party keeps their place", async () => {
  const { client, advance } = setup();
  const { leader, friend } = await party(client);
  const token = friend.ws.last("WELCOME").reconnect_token;
  friend.conn.close();
  advance(30_000);
  const back = await client("Ben", { reconnect_token: token });
  assert.equal(back.ws.last("RESYNC").room.party_lobby, true);
  await leader.send({ type: "PARTY_SEARCH" });
  assert.equal(leader.ws.last("MATCHMAKING_STATUS").status, "SEARCHING");
});

test("party: invites go to one partner only, and say it is a Team Up party", async () => {
  const { game, client } = setup();
  const leader = await client("Ana");
  const friend = await client("Ben");
  game._internals.history().push({ match_id: "m0", completed_at: "2027-01-01T00:00:00Z", status: "COMPLETED", players: [leader, friend].map((c, i) => ({ player_id: c.id, account_id: null, display_name: "", place: i + 1 })) });
  const other = await client("Cal");
  await leader.send({ type: "CREATE_PARTY" });
  await leader.send({ type: "INVITE_PLAYER", player_id: friend.id });
  const invite = friend.ws.last("INVITE");
  assert.equal(invite.party, true);
  await friend.send({ type: "JOIN_ROOM", code: invite.room_code });
  await leader.send({ type: "INVITE_PLAYER", player_id: other.id });
  assert.equal(leader.ws.last("ERROR").reason, "ROOM_FULL");
});

test("party: a match against random players plays to the end; partners win or lose together", async () => {
  let seed = 11;
  const { client } = setup({ rollDie: () => { seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + (seed % 6); } });
  const { leader, friend } = await party(client);
  await leader.send({ type: "PARTY_SEARCH" });
  const x = await client("Xia");
  const y = await client("Yul");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await y.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  const clients = [leader, friend, x, y];
  const bySeat = new Map(clients.map((c) => [seatOf(c.ws.last("MATCH_STARTED").room, c), c]));
  let room = leader.ws.last("MATCH_STARTED").room;
  for (let step = 0; step < 20_000 && room.status === "PLAYING"; step++) {
    const s = room.state;
    const c = bySeat.get(rules.currentSeat(s));
    if (s.phase === 0) await c.send({ type: "ROLL_REQUEST", action_id: crypto.randomBytes(8).toString("hex") });
    else await c.send({ type: "MOVE_REQUEST", action_id: crypto.randomBytes(8).toString("hex"), pawn_index: rules.legalMoves(s, s.last_roll)[0].pawn });
    assert.equal(c.ws.last("ERROR"), null, JSON.stringify(c.ws.last("ERROR")));
    const done = c.ws.last("MATCH_COMPLETED");
    room = done ? done.room : c.ws.last("MATCH_EVENT").room;
  }
  assert.equal(room.status, "COMPLETED");
  const result = leader.ws.last("MATCH_COMPLETED").result;
  assert.equal(result.team, true);
  const won = (c) => result.players.find((p) => p.player_id === c.id).won;
  assert.equal(won(leader), won(friend));
  assert.equal(won(x), won(y));
  assert.notEqual(won(leader), won(x));
});

test("party: a match in progress keeps reconnect and the partners' team after a server restart", async () => {
  const store = new MemoryStore();
  const first = setup({ store });
  const { leader, friend } = await party(first.client);
  await leader.send({ type: "PARTY_SEARCH" });
  const x = await first.client("Xia");
  const y = await first.client("Yul");
  await x.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  await y.send({ type: "QUICK_MATCH", player_count: 4, team: true });
  first.game.flush();
  const token = friend.ws.last("WELCOME").reconnect_token;
  const second = setup({ store });
  const back = await second.client("Ben", { reconnect_token: token });
  const room = back.ws.last("RESYNC").room;
  assert.equal(room.status, "PLAYING");
  const leaderSeat = room.players.find((p) => p.display_name === "Ana").seat;
  assert.equal(room.state.teams[leaderSeat], room.state.teams[seatOf(room, back)]);
});
