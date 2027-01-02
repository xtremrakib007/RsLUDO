"use strict";
// How the server is doing: counts per quarter of an hour, and the warnings that follow from
// them. Only counts are kept, for a week: nothing here says who played, wrote or rolled.
// What each warning means and what to do about it: docs/RUNBOOK.md, under the same id.
const { LIMITS_MS, percentile } = require("./latency");

const SLOT = 15 * 60_000, HOUR = 60 * 60_000, DAY = 24 * HOUR;
/** Quarters of an hour are put together into hours after this long, and forgotten after a week. */
const FINE_MS = 2 * HOUR, KEEP_MS = 7 * DAY;
const SAVE_MS = 10 * 60_000, CHECK_MS = 60_000;
/** A warning stays visible this long after its cause is gone, for whoever looks now and then. */
const SHOW_MS = HOUR;
/** The server's clock ticks once a second while someone is connected; later than this it was busy. */
const LATE_MS = 2_000;
/** Cloudflare keeps (and bills) the server about this long after the last thing it did. */
const LINGER_S = 10;
const REGIONS = new Set(["AF", "AN", "AS", "EU", "NA", "OC", "SA"]);

/** A day on Cloudflare's free plan, shared by everything in the account. Past one of them the game stops until 00:00 UTC. */
const FREE_PLAN = { requests: 100_000, rows: 100_000, gb_s: 13_000 };
const MEMORY_GB = 0.128;
/** Measured up to 100,000 (docs/CAPACITY.md#accounts): time to measure again before there are more. */
const MANY_ACCOUNTS = 90_000;

/**
 * Starting values: with real players they should be set again from what is normal.
 * `w`: the last 15 to 30 minutes. `w.n(name)`: that count.
 */
const RULES = {
  slow_rolls: (w) => slow(w.rolls) && "Rolls are slow: 95 of 100 answered within " + w.rolls.p95_ms + " ms (should be 500).",
  slow_rolls_own: (w) => slow(w.own_rolls) && "Rolls in separate matches are slow: 95 of 100 answered within " + w.own_rolls.p95_ms + " ms (should be 500).",
  server_busy: (w) => w.n("late_ticks") >= 10 && "The server could not keep up: its clock came late " + w.n("late_ticks") + " times.",
  errors: (w) => w.n("errors") >= 5 && w.n("errors") + " requests failed because of a mistake in the server.",
  not_saved: (w) => w.n("save_failed") >= 1 && "Saving failed " + w.n("save_failed") + " times. Coins or matches could be lost.",
  dropouts: (w) => w.n("dropped") >= 10 && w.n("dropped") > w.peak_players / 2 && w.n("dropped") + " connections were lost in the middle of a match.",
  restarts: (w) => (w.n("restarts_in_match") >= 3 && "The server restarted " + w.n("restarts_in_match") + " times during matches.")
    // A new version restarts each separate match once.
    || (w.n("own_restarts") >= 10 && w.n("own_restarts") > 2 * w.n("own_finished") && "Separate matches restarted " + w.n("own_restarts") + " times while being played."),
  unfinished: (w) => w.n("finished") >= 10 && w.n("abandoned") > w.n("finished") / 2 && "Someone gave up or dropped out in " + w.n("abandoned") + " of " + w.n("finished") + " matches.",
  flood: (w) => w.n("limited") >= 1000 && w.n("limited") + " messages were refused because someone sent too many.",
  separate_matches: (w) => (w.n("own_failed") >= 3 || w.n("own_lost") >= 1) && "Separate matches have problems: " + w.n("own_failed") + " did not open, " + w.n("own_lost") + " disappeared.",
};
/** 50 rolls say enough about the slowest 5 of 100; for the slowest 1 of 100 it takes more. */
function slow(rolls) { return !!rolls && ((rolls.rolls >= 50 && rolls.p95_ms > 500) || (rolls.rolls >= 300 && rolls.p99_ms > 1000)); }

const addCounts = (into, from) => { for (const [k, n] of Object.entries(from || {})) into[k] = (into[k] || 0) + n; return into; };
const addSteps = (into, from) => { (from || []).forEach((n, i) => { into[i] = (into[i] || 0) + (n || 0); }); return into; };
/** Adds the counts of `b` to `a`. */
function merge(a, b) {
  addCounts(a.n, b.n);
  addSteps(a.rolls, b.rolls);
  addSteps(a.own_rolls, b.own_rolls);
  for (const [region, steps] of Object.entries(b.regions || {})) a.regions[region] = addSteps(a.regions[region] || [], steps);
  for (const k of ["peak_players", "peak_matches", "max_late_ms", "max_wait_s"]) a[k] = Math.max(a[k] || 0, b[k] || 0);
  return a;
}
const bucket = (at, build) => ({ at, build, n: {}, rolls: [], own_rolls: [], regions: {}, peak_players: 0, peak_matches: 0, max_late_ms: 0, max_wait_s: 0 });
function rollsOf(steps) {
  const rolls = steps.reduce((sum, n) => sum + (n || 0), 0);
  return rolls ? { rolls, p50_ms: percentile(steps, 0.5), p95_ms: percentile(steps, 0.95), p99_ms: percentile(steps, 0.99) } : null;
}

/** `rows()`: rows the store has written since the start. `plan`: "free" warns before Cloudflare's daily limits. */
function createMonitor({ store, clock, build = null, plan = null, rows = () => 0, accounts = () => 0 }) {
  const saved = store.load("monitor", null) || {};
  let slots = Array.isArray(saved.slots) ? saved.slots : [];
  let alerts = saved.alerts || {}; // id -> { text, since, last }
  let savedAt = clock(), checkedAt = 0, tickedAt = null, rowsSeen = rows(), dirty = false;

  function current() {
    const at = Math.floor(clock() / SLOT) * SLOT;
    let now = slots[slots.length - 1];
    if (!now || now.at !== at || now.build !== build) { slots.push(now = bucket(at, build)); tidy(); }
    return now;
  }
  function tidy() {
    const fine = clock() - FINE_MS, out = [];
    for (const s of slots) {
      if (s.at < clock() - KEEP_MS) continue;
      const hour = Math.floor(s.at / HOUR) * HOUR, last = out[out.length - 1];
      if (hour + HOUR > fine) out.push(s);
      else if (last && last.at === hour && last.build === s.build) merge(last, s);
      else out.push(merge(bucket(hour, s.build), s));
    }
    slots = out;
  }
  function count(name, by = 1) { const n = current().n; n[name] = (n[name] || 0) + by; dirty = true; }
  function peak(name, value) { const now = current(); if (value > now[name]) now[name] = value; }

  /** An app's own time from tap to answer, with where in the world it connects from. */
  function roll(ms, region = null) {
    const i = step(ms);
    if (i < 0) return;
    const now = current();
    addSteps(now.rolls, oneAt(i));
    if (REGIONS.has(region)) now.regions[region] = addSteps(now.regions[region] || [], oneAt(i));
    dirty = true;
  }
  function ownRoll(ms) { const i = step(ms); if (i >= 0) { addSteps(current().own_rolls, oneAt(i)); dirty = true; } }
  const step = (ms) => (Number.isInteger(ms) && ms >= 0 && ms <= 60_000 ? LIMITS_MS.findIndex((limit) => ms <= limit) : -1);
  const oneAt = (i) => { const steps = Array(i + 1).fill(0); steps[i] = 1; return steps; };

  /** A quick search found its match after this long. */
  function waited(ms) {
    const s = Math.max(0, Math.round(ms / 1000));
    count("searches"); count("wait_s", s); peak("max_wait_s", s);
  }
  /**
   * A mistake in the server, not a player's. `about` may hold what was asked for and the ids
   * of the action and the match, so the log lines of one tap can be found together; never
   * names, messages, addresses or keys.
   */
  function error(where, e, about = {}) {
    count("errors");
    const stack = String((e && e.stack) || e).split("\n").slice(0, 4).map((line) => line.trim().slice(0, 160)).join(" < ");
    console.error(JSON.stringify({ event: "error", where, build, ...about, stack }));
  }

  /** Once a second while the server is awake. */
  function tick({ players, matches }) {
    const now = clock();
    if (players > 0) {
      const gap = tickedAt === null ? 0 : now - tickedAt;
      if (gap > LATE_MS) { count("late_ticks"); peak("max_late_ms", gap - 1000); }
      count("awake_s", Math.min(LINGER_S, gap / 1000));
      peak("peak_players", players);
      peak("peak_matches", matches);
      tickedAt = now;
    } else {
      // Nobody is connected: from here on it only wakes now and then, which is not "late".
      if (dirty) count("awake_s", LINGER_S);
      tickedAt = null;
    }
    if (now - checkedAt >= CHECK_MS) check();
    if (dirty && (players === 0 || now - savedAt >= SAVE_MS)) save();
  }

  function save() {
    const written = rows() - rowsSeen;
    if (written > 0) { rowsSeen += written; count("rows", written); }
    savedAt = clock(); // also when it fails: tried again after the usual time
    try { store.save("monitor", { slots, alerts }); dirty = false; } catch (e) {
      dirty = true;
      console.error(JSON.stringify({ event: "error", where: "monitor", stack: String(e) })); }
  }

  /** The last 15 to 30 minutes on this version of the server. */
  function recent() {
    const from = Math.floor(clock() / SLOT) * SLOT - SLOT;
    const sum = slots.filter((s) => s.at >= from && s.build === build).reduce(merge, bucket(from, build));
    return { ...view(sum), n: (name) => sum.n[name] || 0 };
  }
  /** What this day (UTC, as Cloudflare counts) has used, as far as the server can see. */
  function today() {
    const from = Math.floor(clock() / DAY) * DAY;
    const n = slots.filter((s) => s.at >= from).reduce(merge, bucket(from, null)).n;
    // Twenty messages over an open connection count as one request.
    const used = { requests: Math.round((n.connects || 0) + (n.http || 0) + (n.messages || 0) / 20), rows: (n.rows || 0) + Math.max(0, rows() - rowsSeen), gb_s: Math.round((n.awake_s || 0) * MEMORY_GB) };
    return plan === "free" ? { ...used, limits: FREE_PLAN } : used;
  }
  function check() {
    const now = clock();
    checkedAt = now;
    const w = recent(), found = {};
    for (const [id, rule] of Object.entries(RULES)) { const text = rule(w); if (text) found[id] = text; }
    const people = accounts();
    if (people >= MANY_ACCOUNTS) found.many_accounts = people + " accounts: soon more than the server was ever measured with.";
    const used = today();
    if (used.limits) {
      for (const [what, limit] of Object.entries(used.limits)) {
        const share = Math.floor((used[what] * 100) / limit);
        if (share >= 70) found.daily_limit = "At least " + share + "% of Cloudflare's free " + { requests: "requests", rows: "saves", gb_s: "running time" }[what] + " for today is used. At 100% the online game stops until 00:00 UTC.";
      }
    }
    for (const [id, text] of Object.entries(found)) {
      if (!alerts[id]) console.error(JSON.stringify({ event: "alert", id, build, text }));
      dirty = true; // so that a restart does not end it early
      alerts[id] = { since: now, ...alerts[id], text, last: now };
    }
    for (const id of Object.keys(alerts)) if (now - alerts[id].last >= SHOW_MS) { delete alerts[id]; dirty = true; }
  }
  /** [{ id, text, since, now }]: `now` is false once the cause is gone. */
  function warnings() {
    check();
    // Asked while nobody plays, there is no tick to save it.
    if (dirty && Object.keys(alerts).length && clock() - savedAt >= SAVE_MS) save();
    return Object.entries(alerts).map(([id, a]) => ({ id, text: a.text, since: new Date(a.since).toISOString(), now: a.last === checkedAt }));
  }

  function view(s) {
    const regions = Object.fromEntries(Object.entries(s.regions).map(([region, steps]) => [region, rollsOf(steps)]));
    const { at, peak_players, peak_matches, max_late_ms, max_wait_s } = s;
    return { at, build: s.build, counts: s.n, rolls: rollsOf(s.rolls), own_rolls: rollsOf(s.own_rolls), regions, peak_players, peak_matches, max_late_ms, max_wait_s, avg_wait_s: s.n.searches ? Math.round(s.n.wait_s / s.n.searches) : null };
  }
  /** For the admin: now, each of the last 24 hours, the week, and the last versions next to each other. */
  function report() {
    const now = clock(), hours = [], builds = new Map();
    for (const s of slots) {
      const at = Math.floor(s.at / HOUR) * HOUR;
      if (at > now - DAY) {
        if (!hours.length || hours[hours.length - 1].at !== at) hours.push(bucket(at, null));
        merge(hours[hours.length - 1], s);
      }
      if (!builds.has(s.build)) builds.set(s.build, bucket(s.at, s.build));
      merge(builds.get(s.build), s);
    }
    const { n, ...last } = recent();
    return { alerts: warnings(), recent: last, hours: hours.map(view), week: view(slots.reduce(merge, bucket(now - KEEP_MS, null))), builds: [...builds.values()].slice(-3).reverse().map(view), today: today(), build };
  }

  /** The store, counting every save that fails. The failure still reaches whoever saved. */
  function watched() {
    const counted = (name) => (...args) => { try { return store[name](...args); } catch (e) { count("save_failed"); throw e; } };
    const plain = (name) => (...args) => store[name](...args);
    const reads = Object.fromEntries(["load", "loadItems", "loadItem", "itemIds", "itemsAfter", "countItems"].map((name) => [name, plain(name)]));
    return { ...reads, save: counted("save"), saveItems: counted("saveItems") };
  }

  return { count, roll, ownRoll, waited, error, tick, save, warnings, report, watched };
}

module.exports = { createMonitor, RULES, FREE_PLAN };
