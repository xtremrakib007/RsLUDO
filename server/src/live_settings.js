"use strict";
// Live settings: what the admin can change for every player without an app update.
// A message on Home, extra coins for a while, weekly challenges, the daily bonus,
// mission coins, features switched off, and the newest app build. The app keeps its
// built-in values wherever a setting is not set (scripts/autoload/live_settings.gd).

const DAY_S = 86_400;
/** Counters a weekly challenge can use: the app's Rewards.match_stats(). */
const EVENT_STATS = [
  "games", "wins", "games_classic", "wins_classic", "games_snakes_ladders", "wins_snakes_ladders",
  "games_team", "wins_team", "games_online", "wins_online",
];
/** Features that can be switched off while a problem is fixed. */
const FEATURES = ["voice", "chat", "coin_tables", "cups", "snakes_online", "six_players", "league", "instant_dice"];
const LIMITS = { title: 32, text: 140, days: 31, target: 50, coins: 5000, daily: 2000, factor: 3 };

const EMPTY = { version: 0, message: null, extra_coins: null, events: {}, daily: null, mission_factor: 1, off: [], newest_build: 0, match_rooms: 0 };

/** Weeks start on Monday, numbered like the app's Rewards.week_of(). */
const weekOf = (ms) => Math.floor((Math.floor(ms / 86_400_000) + 3) / 7);

function whole(value, min, max) {
  if (typeof value !== "number" || !Number.isInteger(value) || value < min || value > max) throw Error("INVALID_SETTING");
  return value;
}
function line(value, max) {
  const text = String(value ?? "").replace(/[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, " ").replace(/\s+/g, " ").trim();
  if (!text || text.length > max) throw Error("INVALID_SETTING");
  return text;
}
function plain(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw Error("INVALID_SETTING");
  return value;
}

/** One checker per setting: (value, now ms, current value) => the value to keep. null puts the app's own back. */
const CHECKS = {
  message(value, now) {
    if (value === null) return null;
    const v = plain(value);
    return { title: line(v.title, LIMITS.title), text: line(v.text, LIMITS.text), until: Math.floor(now / 1000) + whole(v.days, 1, LIMITS.days) * DAY_S };
  },
  extra_coins(value, now) {
    if (value === null) return null;
    const v = plain(value);
    return { factor: whole(v.factor, 2, LIMITS.factor), until: Math.floor(now / 1000) + whole(v.days, 1, LIMITS.days) * DAY_S };
  },
  /** { week, event: { title, stat, target, coins } } sets one week's challenge; event null removes it. */
  event(value, now, events) {
    const v = plain(value);
    // The admin's phone may already be in the next week, or still in the last one.
    const week = whole(v.week, weekOf(now) - 1, weekOf(now) + 8);
    const kept = Object.fromEntries(Object.entries(events).filter(([w]) => Number(w) >= weekOf(now) - 1 && Number(w) !== week));
    if (v.event === null) return kept;
    const e = plain(v.event);
    if (!EVENT_STATS.includes(e.stat)) throw Error("INVALID_SETTING");
    kept[week] = { title: line(e.title, LIMITS.title), stat: e.stat, target: whole(e.target, 1, LIMITS.target), coins: whole(e.coins, 1, LIMITS.coins) };
    return kept;
  },
  daily(value) {
    if (value === null) return null;
    if (!Array.isArray(value) || value.length !== 7) throw Error("INVALID_SETTING");
    return value.map((n) => whole(n, 1, LIMITS.daily));
  },
  mission_factor(value) { return whole(value, 1, LIMITS.factor); },
  off(value) {
    if (!Array.isArray(value) || value.some((f) => !FEATURES.includes(f))) throw Error("INVALID_SETTING");
    return [...new Set(value)];
  },
  newest_build(value) { return whole(value, 0, 10_000_000); },
  /** Of 100 new matches, how many are played on their own (docs/MATCH_ROOMS.md). Matches being played stay where they are. */
  match_rooms(value) { return whole(value, 0, 100); },
};

function createLiveSettings({ store, clock }) {
  const saved = store.load("live_settings", null) || {};
  let settings = { ...EMPTY, ...(saved.settings || {}) };
  let audit = Array.isArray(saved.audit) ? saved.audit : [];

  /** Applies the admin's changes; nothing changes when one of them is not valid. */
  function change(changes, by) {
    const keys = Object.keys(plain(changes));
    if (keys.length === 0) throw Error("INVALID_SETTING");
    const next = { ...settings };
    for (const key of keys) {
      if (!Object.hasOwn(CHECKS, key)) throw Error("INVALID_SETTING");
      if (key === "event") next.events = CHECKS.event(changes.event, clock(), settings.events);
      else next[key] = CHECKS[key](changes[key], clock());
    }
    next.version = settings.version + 1;
    const log = [...audit, { at: clock(), by, changed: keys }].slice(-100);
    // Kept first: when that fails, nothing changes for anyone.
    store.save("live_settings", { settings: next, audit: log });
    settings = next;
    audit = log;
    return view();
  }

  const running = (x) => (x && x.until * 1000 > clock() ? x : null);
  /** What the apps get. `now` lets a phone with a wrong clock still end things on time. */
  function view() {
    return { ...settings, message: running(settings.message), extra_coins: running(settings.extra_coins), now: Math.floor(clock() / 1000) };
  }
  const coinFactor = () => (running(settings.extra_coins) || { factor: 1 }).factor;
  const isOff = (feature) => settings.off.includes(feature);
  function requireOn(feature) { if (isOff(feature)) throw Error("FEATURE_OFF"); }

  /** In a match on its own: what the hub's admin changed. */
  function replace(next) { settings = { ...EMPTY, ...next }; }

  return { change, replace, view, coinFactor, isOff, requireOn, audit: () => audit };
}

module.exports = { createLiveSettings, EVENT_STATS, FEATURES, weekOf };
