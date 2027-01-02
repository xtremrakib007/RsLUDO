"use strict";
// Finding accounts without having them all in memory (src/accounts.js).
//
// "by" records answer "whose email, Google sign-in, phone or sign-ins are these?" and "who
// has this player in a list?". Their id is `<hash of the question>:<who>`, their text is
// empty. "rank" records hold the few numbers the leaderboards compare.
const crypto = require("node:crypto");

const PAGE = 500;
const question = (fact) => crypto.createHash("sha256").update(fact).digest("hex").slice(0, 32);
const byId = (fact, who) => question(fact) + ":" + who;

/** What an account can be found by. */
function factsOf(account) {
  const facts = new Set();
  if (account.email) facts.add("email:" + account.email);
  if (account.firebase_uid) facts.add("firebase:" + account.firebase_uid);
  for (const phone of Array.isArray(account.phones) ? account.phones : []) facts.add("phone:" + phone.token);
  for (const list of ["friends", "friend_requests", "blocked"]) for (const other of Array.isArray(account[list]) ? account[list] : []) facts.add("knows:" + other);
  return facts;
}

/** Every record of a kind, a page at a time, so a big collection is never in memory at once. */
function* eachItem(store, kind) {
  for (let after = ""; ;) {
    const page = store.itemsAfter(kind, after, PAGE);
    yield* page;
    if (page.length < PAGE) return;
    after = page[page.length - 1][0];
  }
}

/** Who a fact is true for. An older server may have left some behind: check what you find. */
const whoHas = (store, fact) => store.itemIds("by", question(fact) + ":").map((id) => id.slice(33));

// --- ranking ------------------------------------------------------------------
const FIELDS = ["coins_won", "wins", "tournament_wins", "games_played", "cup_points", "created"];
const COINS = 0, WINS = 1, CUPS = 2, GAMES = 3, POINTS = 4, CREATED = 5;
/** As in coins.js: most coins, then most wins, then cups, then fewest games; then who came first. */
const BY_COINS = [[COINS, -1], [WINS, -1], [CUPS, -1], [GAMES, 1], [CREATED, 1]];
const BY_POINTS = [[POINTS, -1], [CUPS, -1], [CREATED, 1]];

/** The text of an account's rank record; null for someone who is on no leaderboard. */
function rankOf(account) {
  const s = account.stats || {};
  if (!s.games_played && !s.tournament_wins && !s.cup_points) return null;
  return JSON.stringify(FIELDS.map((f) => (f === "created" ? Date.parse(account.created_at) || 0 : s[f] || 0)));
}

/** About 150 bytes of memory for each player on a leaderboard, read when somebody first looks at one. */
function createRanks(store) {
  let ids = null, rows = null, at = null, free = [];

  function load() {
    if (ids) return;
    ids = []; rows = FIELDS.map(() => new Float64Array(1024)); at = new Map(); free = [];
    for (const [id, text] of eachItem(store, "rank")) set(id, text);
  }
  /** Keeps the numbers up to date; the record itself is written by the account service. */
  function set(id, text) {
    if (!ids) return;
    let i = at.get(id);
    if (text === null) {
      if (i === undefined) return;
      at.delete(id); ids[i] = null; free.push(i);
      return;
    }
    if (i === undefined) {
      i = free.length ? free.pop() : ids.length;
      if (i >= rows[0].length) rows = rows.map((row) => { const more = new Float64Array(row.length * 2); more.set(row); return more; });
      ids[i] = id; at.set(id, i);
    }
    JSON.parse(text).forEach((value, f) => { rows[f][i] = value; });
  }
  function before(order, a, b) {
    for (const [f, sign] of order) { const d = rows[f][a] - rows[f][b]; if (d) return d * sign < 0; }
    return ids[a] < ids[b];
  }
  /** { top: [id], place (of `meId`, 0 when not on it), total }. One pass over everyone. */
  function board(order, on, meId, limit) {
    load();
    const top = [], meAt = meId ? at.get(meId) : undefined, me = meAt !== undefined && on(meAt) ? meAt : -1;
    let total = 0, ahead = 0;
    for (let i = 0; i < ids.length; i++) {
      if (ids[i] === null || !on(i)) continue;
      total++;
      if (me >= 0 && i !== me && before(order, i, me)) ahead++;
      if (top.length === limit && !before(order, i, top[limit - 1])) continue;
      let p = top.length;
      while (p > 0 && before(order, i, top[p - 1])) p--;
      top.splice(p, 0, i);
      if (top.length > limit) top.pop();
    }
    return { top: top.map((i) => ids[i]), place: me >= 0 ? ahead + 1 : 0, total };
  }
  return {
    set,
    byCoins: (meId, limit) => board(BY_COINS, (i) => rows[GAMES][i] > 0 || rows[CUPS][i] > 0, meId, limit),
    byPoints: (meId, limit) => board(BY_POINTS, (i) => rows[POINTS][i] > 0, meId, limit),
  };
}

module.exports = { factsOf, rankOf, byId, whoHas, eachItem, createRanks };
