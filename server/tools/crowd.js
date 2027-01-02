"use strict";
// Made-up players for load tests (docs/CAPACITY.md). Each keeps the connections the app keeps
// and does what people do: search, play at a human speed, chat, talk, leave, lose the
// connection and come back. Every answer is checked. Runs in Node and inside a Worker.
const crypto = require("node:crypto");
const rules = require("../src/rules");

/** What people do, as shares and averages. All of it can be changed per run. */
const MIX = {
  lobby: 0.2, // share that only looks around in the menus
  fours: 0.6, // share of the searches for four players; the others are for two
  think: [800, 3200], // ms before a tap
  between: [3000, 12_000], // ms between two matches
  matchSeconds: 420, // someone gives up after about this long, so that matches also end
  chatEverySeconds: 60, emoteEverySeconds: 40, lookEverySeconds: 30,
  cutEverySeconds: 900, // one player's connection breaks about this often
  voice: 0, // share of the people in matches whose microphone is open
};
/** Answers to chat or an emote that was sent just as the match ended. */
const AFTER_THE_END = new Set(["ROOM_NOT_FOUND", "MATCH_NOT_ACTIVE"]);
const PING_MS = 20_000, RETRY_MS = 3000, GIVE_UP_MS = 9000;
const VOICE_PIECE = "A".repeat(872); // 80 ms of speech

/** Times in steps of about 5%, so that many players' numbers can be added up. */
class Times {
  constructor(buckets = {}) { this.buckets = buckets; }
  add(ms) { const k = Math.round(Math.log(Math.max(0.1, ms)) / Math.log(1.05)); this.buckets[k] = (this.buckets[k] || 0) + 1; }
  merge(other) { for (const [k, n] of Object.entries(other)) this.buckets[k] = (this.buckets[k] || 0) + n; return this; }
  get count() { return Object.values(this.buckets).reduce((a, b) => a + b, 0); }
  at(q) {
    let left = this.count * q;
    for (const k of Object.keys(this.buckets).map(Number).sort((a, b) => a - b)) if ((left -= this.buckets[k]) <= 0) return Math.round(1.05 ** k * 10) / 10;
    return null;
  }
}
const KINDS = ["step", "back", "start", "connect"];
/** Adds up what several crowds, or one crowd at several moments, report. */
function total(reports) {
  const out = { counts: {}, problems: {}, times: Object.fromEntries(KINDS.map((k) => [k, {}])) };
  for (const r of reports) {
    for (const part of ["counts", "problems"]) for (const [k, n] of Object.entries(r[part])) out[part][k] = (out[part][k] || 0) + n;
    for (const k of KINDS) new Times(out.times[k]).merge(r.times[k]);
  }
  return out;
}

/**
 * `connect(path, address)`: resolves to an open WebSocket with addEventListener.
 * `address(i)`: the made-up network address of player i.
 */
function createCrowd({ connect, address, mix = {}, prefix = "Load" }) {
  const m = { ...MIX, ...mix };
  const people = [];
  let report = total([]), stopped = false;
  const count = (k, n = 1) => { report.counts[k] = (report.counts[k] || 0) + n; };
  const problem = (k) => { report.problems[k] = (report.problems[k] || 0) + 1; };
  const time = (k, ms) => new Times(report.times[k]).add(ms);
  const between = ([a, b]) => a + Math.random() * (b - a);
  /** A moment that comes on average every `seconds`, without memory, as real ones do. */
  const sometime = (seconds) => -Math.log(1 - Math.random()) * seconds * 1000;

  class Line {
    constructor(person, path, hello) { Object.assign(this, { person, path, hello, ws: null, open: false, tries: 0, downAt: 0 }); this.dial(); }
    async dial() {
      const asked = performance.now();
      let ws;
      try { ws = await connect(this.path, this.person.address); } catch (_) { count("connects_failed"); this.again(); return; }
      if (this.closed || stopped) { ws.close(); return; }
      this.ws = ws;
      const greeted = setTimeout(() => { if (ws === this.ws && !this.open) { problem("no welcome in 25 s"); this.drop(); } }, 25_000);
      ws.addEventListener("message", ({ data }) => {
        if (ws !== this.ws) return;
        count("received");
        count("received_kb", data.length / 1024);
        const msg = JSON.parse(data);
        if (msg.type === "WELCOME") { clearTimeout(greeted); this.open = true; this.openAt = performance.now(); this.tries = 0; time("connect", performance.now() - asked); }
        this.person.heard(this, msg);
      });
      ws.addEventListener("close", () => { clearTimeout(greeted); if (ws === this.ws) this.lost(); });
      ws.addEventListener("error", () => {});
      ws.send(JSON.stringify({ type: "HELLO", six_arms: true, snakes_ladders: true, match_rooms: true, ...this.hello() }));
      count("sent");
    }
    lost() { this.ws = null; this.open = false; if (this.closed || stopped) return; if (!this.cut) count("cut_by_server"); this.cut = false; this.downAt ||= performance.now(); this.again(); }
    again() { if (this.closed || stopped) return; setTimeout(() => this.dial(), 300 + Math.random() * 700 + Math.min(15_000, 1000 * 2 ** this.tries++) * (this.tries > 1)); }
    drop() { const ws = this.ws; this.cut = true; if (ws) { this.lost(); try { ws.close(); } catch (_) { /* gone */ } } }
    send(msg) { if (!this.open) return false; count("sent"); try { this.ws.send(JSON.stringify(msg)); return true; } catch (_) { return false; } }
    close() { this.closed = true; const ws = this.ws; this.ws = null; try { if (ws) ws.close(); } catch (_) { /* gone */ } }
  }

  class Person {
    constructor(i) {
      this.i = i; this.address = address(i); this.timers = [];
      this.plays = (i * 0.618034) % 1 >= m.lobby; // spread evenly, however small the crowd
      this.token = null; this.room = null; this.match = null; this.asked = null;
      this.hub = new Line(this, "/", () => ({ display_name: prefix + " " + i, ...(this.token ? { reconnect_token: this.token } : {}) }));
      this.every(() => PING_MS, () => { this.hub.send({ type: "PING" }); if (this.match) this.match.send({ type: "PING" }); });
      this.every(() => sometime(m.lookEverySeconds), () => { if (!this.room) this.hub.send({ type: ["ONLINE_PLAYERS", "LEAGUE", "TOURNAMENT_LIST", "LEADERBOARD"][Math.floor(Math.random() * 4)] }); });
      this.every(() => sometime(m.chatEverySeconds), () => { if (this.playing) this.game.send({ type: "CHAT_SEND", text: "Good luck " + i }); });
      this.every(() => sometime(m.emoteEverySeconds), () => { if (this.playing) this.game.send({ type: "EMOTE", emote: "love" }); });
      this.every(() => sometime(m.cutEverySeconds), () => { const line = this.match && Math.random() < 0.5 ? this.match : this.hub; if (line.open) { count("cuts"); line.drop(); } });
      if (this.plays) this.every(() => sometime(m.matchSeconds * 2), () => { if (this.playing) { count("gave_up"); this.leave(); } });
    }
    every(delay, job) { const n = this.timers.length, next = () => { this.timers[n] = setTimeout(() => { job(); if (!this.left) next(); }, delay()); }; next(); }
    get game() { return this.match || this.hub; }
    get playing() { return !!this.room && this.room.status === "PLAYING"; }
    search() {
      if (stopped || this.left || this.room || this.searching) return;
      if (this.leaving || !this.hub.open) { this.later(); return; }
      this.searching = true;
      this.searchedAt = performance.now();
      count("searches");
      this.hub.send({ type: "QUICK_MATCH", player_count: (this.i * 0.7548777) % 1 < m.fours ? 4 : 2 });
    }
    later() { if (this.plays) setTimeout(() => this.search(), between(m.between)); }
    /** Until the server confirms it, this player is still in the room. */
    leave() { this.leaving = true; this.hub.send({ type: "LEAVE_ROOM" }); this.free(); }
    free() {
      if (this.room) this.before = this.room.room_id; // word of it may still be on its way
      this.room = null; this.searching = false; this.ownId = null; this.seen = -1;
      clearTimeout(this.tap); clearTimeout(this.retry); this.asked = null; this.stopTalking();
      if (this.match) { this.match.close(); this.match = null; }
      this.later();
    }
    enter(own) {
      if (this.ownId === own.match_id) return;
      if (this.match) this.match.close();
      this.ownId = own.match_id;
      count("matches_of_their_own");
      this.match = new Line(this, "/match/" + own.match_id, () => ({ reconnect_token: own.ticket }));
    }
    talk() {
      this.stopTalking();
      if (Math.random() >= m.voice) return;
      this.game.send({ type: "VOICE_STATE", listening: true, mic: true });
      let seq = 0;
      this.talking = setInterval(() => this.game.send({ type: "VOICE_DATA", seq: seq++, data: VOICE_PIECE }), 80);
    }
    stopTalking() { clearInterval(this.talking); }
    heard(line, msg) {
      if (line === this.hub && msg.type === "WELCOME") {
        if (this.token && msg.reconnect_token !== this.token) problem("came back as someone else");
        this.token = msg.reconnect_token; this.id = msg.player_id;
        if (this.leaving) { if (msg.in_room) this.hub.send({ type: "LEAVE_ROOM" }); else this.leaving = false; }
        // It had confirmed that they left, and forgot it: only when it was killed before it was saved.
        else if (msg.in_room && !this.room && !this.searching && this.greeted) { count("back_where_they_left"); this.leave(); }
        if (!msg.in_room) { if (this.room || this.searching) { count("lost_their_room"); this.free(); } else if (!this.greeted) this.later(); }
        this.greeted = true;
      }
      if (line.downAt && (msg.type === "RESYNC" || (msg.type === "WELCOME" && !msg.in_room))) { time("back", performance.now() - line.downAt); line.downAt = 0; count("came_back"); }
      if (msg.type === "LEFT_ROOM" && line === this.hub) this.leaving = false;
      if (msg.own && !this.leaving) this.enter(msg.own);
      if (msg.type === "MATCH_STARTED") { time("start", performance.now() - this.searchedAt); count("seats_started"); this.searching = false; this.seen = msg.sequence || 0; this.talk(); }
      if ((line === this.game || !this.match) && !(msg.room && msg.room.room_id === this.before)) this.follow(line, msg);
      if (msg.type === "ROOM_CLOSED" && this.room) { count("room_closed_" + msg.reason); this.free(); }
      if (msg.type === "MATCH_COMPLETED" && this.room) { count("seats_finished"); this.leave(); }
      if (msg.type === "ERROR") {
        if (msg.reason === "RATE_LIMITED") problem("refused: too many " + (msg.request || "messages"));
        else if (this.asked && msg.action_id === this.asked.id) { count("taps_too_late"); this.answered(false); }
        else if (AFTER_THE_END.has(msg.reason)) count("error_" + msg.reason); else problem("refused: " + msg.reason);
        if (this.searching && !this.room) { this.searching = false; this.later(); }
      }
    }
    /** The match as this player sees it. Steps must come one by one and in order. */
    follow(line, msg) {
      if (msg.type === "MATCH_EVENT" && !msg.duplicate) {
        count("steps_seen");
        if (this.seen >= 0 && msg.sequence !== this.seen + 1) problem(msg.sequence <= this.seen ? "a step came twice" : "a step is missing");
        this.seen = msg.sequence;
      }
      if (msg.room && msg.room.state) {
        if (msg.type === "RESYNC") { if (this.seen > msg.room.state.sequence) problem("a step seen was taken back"); this.seen = msg.room.state.sequence; }
        this.room = msg.room;
      } else if (msg.type === "RESYNC" && msg.room) this.room = null;
      if (this.asked && msg.action_id === this.asked.id && msg.type === "MATCH_EVENT") this.answered(true);
      if (msg.type === "MATCH_EVENT" || msg.type === "RESYNC" || msg.type === "MATCH_STARTED") this.plan();
    }
    answered(good) {
      clearTimeout(this.retry);
      if (good) { time("step", performance.now() - this.asked.at); count("steps"); }
      this.asked = null;
    }
    plan() {
      clearTimeout(this.tap);
      const room = this.room;
      if (!this.playing || !room.state || room.state.phase === 2 || this.asked) return;
      const mine = room.players.find((p) => p && p.player_id === this.id);
      if (!mine || room.state.seats[room.state.turn_index] !== mine.seat) return;
      this.tap = setTimeout(() => this.act(), between(m.think));
    }
    act() {
      if (stopped || !this.playing || !this.game.open) return;
      const { state } = this.room, move = state.phase === 1 ? rules.legalMoves(state, state.last_roll)[0] : null;
      if (state.phase === 1 && !move) return;
      const msg = { ...(move ? { type: "MOVE_REQUEST", pawn_index: move.pawn } : { type: "ROLL_REQUEST" }), action_id: crypto.randomUUID(), sequence: state.sequence };
      this.asked = { id: msg.action_id, at: performance.now() };
      const again = () => {
        this.retry = setTimeout(() => {
          if (!this.asked || this.asked.id !== msg.action_id) return;
          if (this.game.open && performance.now() - Math.max(this.asked.at, this.game.openAt) > GIVE_UP_MS) { problem("no answer in 9 s"); this.asked = null; this.game.send({ type: "RESYNC_REQUEST" }); return; }
          count("sent_again"); this.game.send(msg); again();
        }, RETRY_MS);
      };
      this.game.send(msg);
      again();
    }
    quit() { this.left = true; this.timers.forEach((t) => clearTimeout(t)); clearTimeout(this.tap); clearTimeout(this.retry); this.stopTalking(); this.hub.close(); if (this.match) this.match.close(); }
  }

  return {
    /** Makes the crowd `size` people big, `perSecond` of them a second. */
    async grow(size, perSecond) {
      const from = people.length, start = performance.now();
      while (people.length < size && !stopped) {
        people.push(new Person(people.length));
        const ahead = ((people.length - from) / perSecond) * 1000 - (performance.now() - start);
        if (ahead > 20) await new Promise((r) => setTimeout(r, ahead));
      }
    },
    /** What happened since the last time this was asked. */
    take() {
      const r = report;
      report = total([]);
      return { ...r, now: { people: people.length, connected: people.filter((p) => p.hub.open).length, playing: people.filter((p) => p.playing).length, searching: people.filter((p) => p.searching && !p.room).length } };
    },
    /** Everyone's network breaks at the same moment. */
    cutAll() { for (const p of people) { p.hub.drop(); if (p.match) p.match.drop(); } },
    stop() { stopped = true; for (const p of people) p.quit(); },
  };
}

module.exports = { createCrowd, total, Times, MIX };
