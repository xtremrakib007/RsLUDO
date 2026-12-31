"use strict";
// Plays made-up matches on the TEST Worker (server/cloudflare/match_lab) and checks them.
//
//   LAB_KEY=... node server/tools/match_lab.js https://rsludo-match-lab.<account>.workers.dev [matches] [seconds]
//
// 1. Matches on their own: is every step seen once and in order by everyone, and how long does
//    a roll take?
// 2. One of them is restarted without a warning: do its players get the same state back, and do
//    the others notice?
// 3. One of them is kept busy: do the others get slower?
// 4. Nobody plays in another one: does it sleep in between, and play the turns on time all the same?
// 5. The rest is left: is every result handed over once?
// Never point this at the live server; it refuses.
const crypto = require("node:crypto");
const { WebSocket } = require("ws");
const rules = require("../src/rules");

const base = String(process.argv[2] || "http://127.0.0.1:8798").replace(/\/$/, "");
const COUNT = Number(process.argv[3] || 6), SECONDS = Number(process.argv[4] || 12);
if (/rsludo-online|rsludo\.com/.test(base)) { console.error("That is the live server. Use the test Worker."); process.exit(2); }
const headers = { Authorization: "Bearer " + process.env.LAB_KEY };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const api = async (path, body) => {
  const r = await fetch(base + path, { headers, ...(body ? { method: "POST", body: JSON.stringify(body) } : {}) });
  if (!r.ok) throw Error(path + ": " + r.status + " " + (await r.text()).slice(0, 200));
  return r.json();
};
const problems = [];
const check = (ok, text) => { if (!ok) { problems.push(text); console.log("  FAIL", text); } return ok; };

class Player {
  constructor(match, seat) { Object.assign(this, { match, id: seat.id, ticket: seat.ticket, last: 0, room: null, seen: [], gone: false, result: null }); }
  connect() {
    return new Promise((resolve, reject) => {
      const ws = this.ws = new WebSocket(base.replace(/^http/, "ws") + "/match/" + this.match.id);
      ws.on("open", () => ws.send(JSON.stringify({ type: "HELLO", reconnect_token: this.ticket })));
      ws.on("error", reject);
      ws.on("close", () => { if (ws === this.ws) { this.gone = true; if (this.asked) this.asked.cut(); } });
      ws.on("message", (data) => {
        const m = JSON.parse(data);
        if (m.room) this.room = m.room;
        if (m.type === "WELCOME") this.welcome = m;
        if (m.type === "RESYNC") { this.gone = false; this.last = m.room.state.sequence; this.resync = m.room; resolve(this); }
        if (m.type === "MATCH_EVENT" && !m.duplicate) {
          check(m.sequence === this.last + 1, `step ${m.sequence} after ${this.last}`);
          this.last = m.sequence;
        }
        if (m.type === "MATCH_COMPLETED") this.result = m.result;
        if (m.action_id && this.asked && m.action_id === this.asked.id) { this.asked.done(m); this.asked = null; }
        if (m.type === "ERROR") check(false, "server says " + m.reason);
      });
    });
  }
  act() {
    const { state } = this.room, id = crypto.randomBytes(16).toString("hex");
    const msg = state.phase === 0 ? { type: "ROLL_REQUEST" } : { type: "MOVE_REQUEST", pawn_index: rules.legalMoves(state, state.last_roll)[0].pawn };
    const started = performance.now();
    return new Promise((resolve) => {
      const timer = setTimeout(() => { this.asked = null; resolve(null); }, 8000);
      // Cut off while waiting: the state after coming back says whether it counted.
      this.asked = { id, cut: () => { clearTimeout(timer); this.asked = null; resolve("cut"); }, done: () => { clearTimeout(timer); resolve(performance.now() - started); } };
      this.ws.send(JSON.stringify({ ...msg, action_id: id, sequence: state.sequence }));
    });
  }
}
class Match {
  constructor({ match_id, seats }) { this.id = match_id; this.players = seats.map((s) => new Player(this, s)); this.times = []; }
  get newest() { return this.players.map((p) => p.room).filter(Boolean).sort((a, b) => b.state.sequence - a.state.sequence)[0]; }
  /** Everyone takes their turns, `pause` ms apart, until `stop()`. */
  async play(stop, pause) {
    while (!stop()) {
      const room = this.newest;
      if (room.status !== "PLAYING" || room.state.phase === 2) return;
      const seat = room.state.seats[room.state.turn_index];
      const who = this.players.find((p) => p.id === room.players.find((x) => x.seat === seat).player_id);
      if (who.gone || who.last < room.state.sequence) { await wait(5); continue; }
      const ms = await who.act();
      if (ms === null) { if (!stop() && !who.gone) check(false, "no answer to a roll or move"); } else if (ms !== "cut") this.times.push({ at: Date.now(), ms });
      await wait(pause);
    }
  }
}
const show = (list) => { const s = list.map((t) => t.ms).sort((a, b) => a - b), q = (p) => Math.round(s[Math.min(s.length - 1, Math.floor(s.length * p))] * 10) / 10; return s.length ? `${s.length} rolls and moves: p50 ${q(0.5)} ms, p95 ${q(0.95)} ms, slowest ${q(1)} ms` : "none"; };
const between = (matches, from, to) => matches.flatMap((m) => m.times).filter((t) => t.at >= from && t.at < to);

(async () => {
  const opened = performance.now();
  const matches = (await api("/lab/matches", { count: COUNT + 1, players: 4 })).matches.map((m) => new Match(m));
  console.log(`${COUNT + 1} matches opened in ${Math.round(performance.now() - opened)} ms`);
  await Promise.all(matches.flatMap((m) => m.players.map((p) => p.connect())));
  const asleep = matches.pop();
  const [hit, ...others] = matches;
  const quietFrom = Date.now();
  let stop = false;
  const playing = matches.map((m) => m.play(() => stop, 250));
  const third = (SECONDS * 1000) / 3;
  const t0 = Date.now();
  await wait(third);

  const seen = hit.newest;
  const t1 = Date.now();
  await api("/lab/crash", { match_id: hit.id });
  for (let i = 0; i < 100 && !hit.players.every((p) => p.gone); i++) await wait(20);
  check(hit.players.every((p) => p.gone), "the restart cut its players off");
  const lastSeen = Math.max(seen.state.sequence, ...hit.players.map((p) => p.last));
  const state = JSON.stringify(hit.newest.state);
  const back = performance.now();
  await Promise.all(hit.players.map((p) => p.connect()));
  console.log(`restarted at step ${lastSeen}; all four back after ${Math.round(performance.now() - back)} ms at step ${hit.players[0].resync.state.sequence}`);
  check(hit.players.every((p) => p.resync.state.sequence >= lastSeen), "no step was lost");
  if (hit.players[0].resync.state.sequence === lastSeen) check(JSON.stringify(hit.players[0].resync.state) === state, "the very same state");
  check(hit.players.every((p) => p.welcome.restarted), "told about the restart");
  await wait(Math.max(0, t1 + third - Date.now()));

  const t2 = Date.now();
  let burns = 0;
  await Promise.all([1, 2, 3].map(async () => { while (Date.now() < t2 + third) { await api("/lab/burn", { match_id: hit.id, ms: 60 }); burns++; } }));
  const t3 = Date.now();
  stop = true;
  await Promise.all(playing);
  console.log("others, quiet:          ", show(between(others, t0, t1)));
  console.log("others, one restarting: ", show(between(others, t1, t2)));
  console.log("others, one kept busy:  ", show(between(others, t2, t3)));
  console.log(`the busy one (${burns}x):    `, show(between([hit], t2, t3)));

  const slept = Date.now() - quietFrom, { starts } = await api("/lab/starts", { match_id: asleep.id });
  console.log(`nobody played in one for ${Math.round(slept / 1000)} s: ${asleep.players[0].last} steps by themselves, started ${starts} times, connections ${asleep.players.some((p) => p.gone) ? "LOST" : "kept"}`);
  check(!asleep.players.some((p) => p.gone), "sleeping keeps the connections");
  check(asleep.players[0].last >= Math.floor(slept / 16_000), "turns played themselves while it slept");
  check(asleep.players.every((p) => p.last === asleep.players[0].last), "all four saw the same steps");
  matches.push(asleep);

  for (const m of matches) for (const p of m.players.slice(1)) p.ws.send(JSON.stringify({ type: "FORFEIT" }));
  for (let i = 0; i < 100 && !matches.every((m) => m.players[0].result); i++) await wait(50);
  check(matches.every((m) => m.players[0].result), "every match ended");
  await wait(1000);
  const results = await api("/lab/results");
  const mine = matches.map((m) => results.find((r) => r.match_id === m.id));
  check(mine.every(Boolean), "every result was handed over");
  check(mine.every((r) => !r || r.again === 0), "and once");
  for (const m of matches) for (const p of m.players) p.ws.close();
  console.log(problems.length ? `${problems.length} PROBLEMS` : "ALL GOOD");
  process.exit(problems.length ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
