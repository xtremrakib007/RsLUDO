"use strict";
// How much work the game server does as more people play at once, on one CPU core and
// without any network. It fills real matches of four, plays them, and times each job.
//
//   node --expose-gc server/tools/load.js 100 1000 5000
//
// This finds what gets slow in the code. It is not proof that the live service can carry
// that many players: that needs real sockets, regions and Cloudflare's own limits
// (docs/ONLINE_SCALE_AUDIT.md).
const { performance } = require("node:perf_hooks");
const { createGameServer } = require("../src/game_server");
const rules = require("../src/rules");

/** Keeps the text of each save, as the live store does, without a disk. */
class CountingStore {
  constructor() { this.docs = new Map(); this.bytes = 0; }
  load(name, fallback) { return this.docs.has(name) ? JSON.parse(this.docs.get(name)) : fallback; }
  loadItems() { return []; }
  saveItems(kind, puts) { for (const [, text] of puts) this.bytes += text.length; }
  save(name, value) { const text = JSON.stringify(value); this.docs.set(name, text); this.bytes += text.length; }
}
class Socket {
  constructor(count) { this.readyState = 1; this.count = count; this.last = null; this.id = null; }
  send(text) {
    this.count.messages++;
    this.count.bytes += text.length;
    // Read later, outside the timed part.
    if (!this.id && text.includes('"WELCOME"')) this.id = JSON.parse(text).player_id;
    else if (text.includes('"room":{')) this.last = text;
  }
  get room() { return this.last ? JSON.parse(this.last).room : null; }
  close() { this.readyState = 3; }
}
const pick = (sorted, q) => sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * q))];

async function measure(playerCount, actions = 2000) {
  const store = new CountingStore();
  const count = { messages: 0, bytes: 0 };
  let now = 1_700_000_000_000;
  const game = createGameServer({ store, clock: () => now, rateLimits: false, presenceDelayMs: 3_600_000, autoTournaments: false, animationGrace: false, botFillMs: 0 });
  const people = [];
  const heap = () => { if (!global.gc) return NaN; global.gc(); return process.memoryUsage().heapUsed / 1048576; };
  const heapBefore = heap();
  const joinStart = performance.now();
  for (let i = 0; i < playerCount; i++) {
    const ws = new Socket(count);
    const conn = game.connect(ws, "10.0." + (i >> 8) + "." + (i & 255));
    const send = (msg) => conn.message(JSON.stringify(msg));
    await send({ type: "HELLO", display_name: "Load " + i });
    await send({ type: "QUICK_MATCH", player_count: 4 });
    people.push({ ws, send });
  }
  const joinMs = (performance.now() - joinStart) / playerCount;

  // Everyone's turn comes round, room after room.
  const matches = [];
  for (let i = 0; i + 3 < people.length; i += 4) matches.push(people.slice(i, i + 4));
  const times = [];
  count.messages = count.bytes = 0;
  let step = 0;
  for (let k = 0; times.length < actions && k < actions * 4; k++) {
    const table = matches[k % matches.length];
    const room = table[0].ws.room;
    if (!room || room.status !== "PLAYING" || !room.state || room.state.phase === 2) continue;
    const seat = room.state.seats[room.state.turn_index];
    const who = room.players.findIndex((p) => p && p.seat === seat);
    const player = table.find((p) => p.ws.id === room.players[who].player_id);
    const action_id = (++step).toString(16).padStart(32, "0");
    let pawn = 0;
    if (room.state.phase === 1) pawn = rules.legalMoves(room.state, room.state.last_roll)[0].pawn;
    const started = performance.now();
    await player.send(room.state.phase === 1 ? { type: "MOVE_REQUEST", action_id, pawn_index: pawn } : { type: "ROLL_REQUEST", action_id });
    times.push(performance.now() - started);
  }
  times.sort((a, b) => a - b);
  for (const p of people) p.ws.last = null;
  const heapMb = heap() - heapBefore;
  const perAction = { messages: count.messages / times.length, bytes: count.bytes / times.length };

  const ticks = [];
  store.bytes = 0;
  for (let i = 0; i < 10; i++) {
    now += 1;
    // Something changed since the last second, as in a real busy hour.
    // (about one roll or move every three seconds in each match).
    let n = 0;
    for (const room of game._internals.rooms.values()) if ((n++ + i) % 3 === 0) { room.created_at++; game._internals.saver.saveRoom(room); }
    const started = performance.now();
    game.tick();
    ticks.push(performance.now() - started);
  }
  ticks.sort((a, b) => a - b);

  count.messages = count.bytes = 0;
  const presenceStart = performance.now();
  game.broadcastPresence();
  const presenceMs = performance.now() - presenceStart;
  return {
    players: playerCount, matches: matches.length, "join ms": joinMs, "action p50 ms": pick(times, 0.5), "action p95 ms": pick(times, 0.95), "action p99 ms": pick(times, 0.99),
    "KB per action": perAction.bytes / 1024, "tick ms": pick(ticks, 0.5), "saved MB per tick": store.bytes / ticks.length / 1048576,
    "memory MB": heapMb, "presence ms": presenceMs, "presence MB": count.bytes / 1048576,
  };
}

async function main() {
  const sizes = process.argv.slice(2).map(Number).filter((n) => n >= 4);
  const rows = [];
  for (const n of sizes.length ? sizes : [100, 1000, 5000]) {
    const row = await measure(n);
    rows.push(Object.fromEntries(Object.entries(row).map(([k, v]) => [k, Number(v.toFixed(3))])));
  }
  console.table(rows);
  process.exit(0);
}
if (require.main === module) main();
module.exports = { measure };
