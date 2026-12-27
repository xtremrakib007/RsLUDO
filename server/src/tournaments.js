"use strict";
// Single-elimination tournaments. Pure bracket logic: no sockets, no rooms, no coins.
// The game server opens a room for a match once both players have pressed READY.
//
// Real cups: an admin sets when sign-ups close (starts_at), the start time of every round
// (round_times) and the coin prizes, and approves each player's request to join. At a round's time each of its matches opens for
// check-in: both players have a few minutes to press READY. A player who does not
// come loses by walkover and the one who came wins; if neither comes, both are out
// and their next opponent goes through. Cups without round times (the free Quick Cup)
// open each match as soon as both players are known.
const crypto = require("node:crypto");

const CAPACITIES = [4, 8, 16];
const MAX_NAME = 40;
const MAX_PRIZE_COINS = 100_000;
/** Cup points: per match won (walkovers too), for reaching the final, for winning the cup. */
const POINTS = { match_win: 10, finalist: 20, champion: 50 };
const PRIZE_PLACES = ["champion", "runner_up", "semi_finalist"];

function cleanName(value, fallback) {
  const name = String(value || "").replace(/[\x00-\x1f\x7f]/g, "").trim().slice(0, MAX_NAME);
  return name || fallback;
}

function parseTime(value) {
  if (value === null || value === undefined || value === "") return null;
  const ms = typeof value === "number" ? value : Date.parse(value);
  return Number.isFinite(ms) ? ms : NaN;
}

/** In-game coin prizes the admin set: champion, runner-up and each losing semi-finalist. */
function cleanPrizes(value) {
  const prizes = {};
  for (const place of PRIZE_PLACES) {
    const amount = Number((value && value[place]) || 0);
    if (!Number.isInteger(amount) || amount < 0 || amount > MAX_PRIZE_COINS) throw Error("INVALID_PRIZE");
    prizes[place] = amount;
  }
  return prizes;
}

function createTournament({ name, capacity = 4, starts_at = null, round_times = null, prize_coins = null, created_by = "system", auto = false, approval = false }, now) {
  capacity = Number(capacity);
  if (!CAPACITIES.includes(capacity)) throw Error("INVALID_CAPACITY");
  const startsAt = parseTime(starts_at);
  if (Number.isNaN(startsAt) || (startsAt !== null && startsAt <= now)) throw Error("INVALID_START_TIME");
  const prizeCoins = cleanPrizes(prize_coins);
  let roundTimes = [];
  if (Array.isArray(round_times) && round_times.length > 0) {
    if (startsAt === null) throw Error("INVALID_ROUND_TIMES");
    if (round_times.length !== Math.log2(capacity)) throw Error("INVALID_ROUND_TIMES");
    roundTimes = round_times.map(parseTime);
    let previous = startsAt - 1;
    for (const at of roundTimes) {
      if (!Number.isFinite(at) || at < startsAt || at <= previous) throw Error("INVALID_ROUND_TIMES");
      previous = at;
    }
  } else if (round_times !== null && round_times !== undefined && !Array.isArray(round_times)) {
    throw Error("INVALID_ROUND_TIMES");
  }
  return {
    id: crypto.randomUUID(),
    name: cleanName(name, "RsLUDO Cup"),
    mode: "classic",
    match_size: 2,
    capacity,
    status: "REGISTRATION",
    auto: !!auto,
    created_by,
    created_at: now,
    starts_at: startsAt,
    round_times: roundTimes,
    prize_coins: prizeCoins,
    // Join requests: players ask, the admin approves or declines each one.
    approval: !!approval,
    requests: [],
    // Messages between the admin and each player who asked to join or plays (in the game only).
    messages: [],
    started_at: null,
    completed_at: null,
    entrants: [],
    seed_order: [],
    rounds: [],
    champion: null,
    runner_up: null,
    points: {},
    prizes: {},
    cancel_reason: null,
    audit: [{ at: now, action: "CREATED", by: created_by }],
  };
}

/** Older saved cups (before check-in and fees) get the fields this module expects. */
function upgrade(t) {
  t.round_times = Array.isArray(t.round_times) ? t.round_times : [];
  t.prize_coins = t.prize_coins || { champion: 0, runner_up: 0, semi_finalist: 0 };
  delete t.entry_fee;
  delete t.fees;
  delete t.pool;
  t.points = t.points || {};
  t.prizes = t.prizes || {};
  t.approval = !!t.approval;
  t.requests = Array.isArray(t.requests) ? t.requests : [];
  t.messages = Array.isArray(t.messages) ? t.messages : [];
  for (const round of t.rounds || []) for (const m of round) {
    if (!Array.isArray(m.decided)) m.decided = m.players.map((p) => !!p || m.status === "COMPLETED");
    if (!Array.isArray(m.checked_in)) m.checked_in = m.status === "PLAYING" ? m.players.filter(Boolean) : [];
    if (!Array.isArray(m.no_show)) m.no_show = [];
    if (m.opens_at === undefined) m.opens_at = null;
    if (m.checkin_deadline === undefined) m.checkin_deadline = null;
  }
  return t;
}

function isEntrant(t, accountId) { return t.entrants.some((e) => e.account_id === accountId); }

function register(t, entrant, now) {
  if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
  if (isEntrant(t, entrant.account_id)) throw Error("ALREADY_REGISTERED");
  if (t.entrants.length >= t.capacity) throw Error("TOURNAMENT_FULL");
  t.entrants.push({ account_id: entrant.account_id, display_name: entrant.display_name, registered_at: now });
  t.audit.push({ at: now, action: "REGISTERED", account_id: entrant.account_id });
}

/** A player asks to join a cup that needs the admin's approval. */
function requestJoin(t, entrant, now) {
  if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
  if (isEntrant(t, entrant.account_id)) throw Error("ALREADY_REGISTERED");
  if (t.entrants.length >= t.capacity) throw Error("TOURNAMENT_FULL");
  const existing = t.requests.find((r) => r.account_id === entrant.account_id);
  if (existing && existing.status === "PENDING") throw Error("ALREADY_REQUESTED");
  if (existing && existing.status === "DECLINED") throw Error("REQUEST_DECLINED");
  t.requests.push({ account_id: entrant.account_id, display_name: entrant.display_name, requested_at: now, status: "PENDING", decided_at: null });
  t.audit.push({ at: now, action: "JOIN_REQUESTED", account_id: entrant.account_id });
}

function pendingRequest(t, accountId) {
  const request = t.requests.find((r) => r.account_id === accountId && r.status === "PENDING");
  if (!request) throw Error("REQUEST_NOT_FOUND");
  return request;
}

/** The admin approves a request: the player joins the cup. */
function approve(t, accountId, by, now) {
  const request = pendingRequest(t, accountId);
  register(t, { account_id: request.account_id, display_name: request.display_name }, now);
  t.requests = t.requests.filter((r) => r !== request);
  t.audit.push({ at: now, action: "JOIN_APPROVED", account_id: accountId, by });
}

/** The admin declines a request. The player can see it was declined and cannot ask again. */
function decline(t, accountId, by, now) {
  const request = pendingRequest(t, accountId);
  request.status = "DECLINED";
  request.decided_at = now;
  t.audit.push({ at: now, action: "JOIN_DECLINED", account_id: accountId, by });
}

/** The player takes back a request that is still waiting. */
function cancelRequest(t, accountId, now) {
  const request = pendingRequest(t, accountId);
  t.requests = t.requests.filter((r) => r !== request);
  t.audit.push({ at: now, action: "JOIN_REQUEST_CANCELLED", account_id: accountId });
}

/** "pending", "approved", "declined" or null for this player. */
function requestStatus(t, accountId) {
  if (!accountId) return null;
  if (isEntrant(t, accountId)) return "approved";
  const request = (t.requests || []).find((r) => r.account_id === accountId);
  return request ? request.status.toLowerCase() : null;
}

function withdraw(t, accountId, now) {
  if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
  const index = t.entrants.findIndex((e) => e.account_id === accountId);
  if (index < 0) throw Error("NOT_REGISTERED");
  t.entrants.splice(index, 1);
  t.audit.push({ at: now, action: "WITHDREW", account_id: accountId });
}

/**
 * Takes a deleted account out of a cup and returns the cleaned cup. Before the start the player
 * leaves the cup. Afterwards the bracket needs the place, so it stays under a random id and
 * `name`; nobody can press READY for it, so its opponent wins by walkover.
 */
function removeAccount(t, accountId, ghostId, name) {
  const mine = (row) => row.account_id === accountId;
  t.requests = (t.requests || []).filter((r) => !mine(r));
  t.messages = (t.messages || []).filter((m) => !mine(m));
  if (t.status === "REGISTRATION") t.entrants = t.entrants.filter((e) => !mine(e));
  for (const e of t.entrants) if (mine(e)) e.display_name = name;
  for (const round of t.rounds || []) for (const m of round) {
    if (m.status === "CHECKIN") m.checked_in = m.checked_in.filter((p) => p !== accountId);
  }
  // The id is also in the bracket, seeds, points, prizes and audit list.
  return JSON.parse(JSON.stringify(t).replaceAll(accountId, ghostId));
}

function cancel(t, reason, by, now) {
  if (t.status === "COMPLETED" || t.status === "CANCELLED") throw Error("TOURNAMENT_CLOSED");
  t.status = "CANCELLED";
  t.cancel_reason = reason;
  t.completed_at = now;
  t.audit.push({ at: now, action: "CANCELLED", reason, by });
}

function shuffled(items, randomInt) {
  const out = [...items];
  for (let i = out.length - 1; i > 0; i--) {
    const j = randomInt(i + 1);
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

function newMatch(round, index) {
  return {
    round, index, players: [null, null], decided: [false, false], status: "WAITING", winner: null, result: null,
    room_id: null, match_id: null, opens_at: null, checkin_deadline: null, checked_in: [], no_show: [],
  };
}

/** Seeds randomly and builds the bracket. Returns the matches whose players are known. */
function start(t, now, randomInt = (n) => crypto.randomInt(n)) {
  if (t.status !== "REGISTRATION") throw Error("ALREADY_STARTED");
  if (t.entrants.length < 2) throw Error("NOT_ENOUGH_PLAYERS");
  const seeds = shuffled(t.entrants.map((e) => e.account_id), randomInt);
  let size = 2;
  while (size < seeds.length) size *= 2;
  const roundCount = Math.log2(size);
  t.seed_order = seeds;
  t.rounds = [];
  for (let r = 0; r < roundCount; r++) {
    const matches = [];
    for (let m = 0; m < size / 2 ** (r + 1); m++) matches.push(newMatch(r, m));
    t.rounds.push(matches);
  }
  // Byes go to the first seeds so no match is bye-versus-bye.
  const byes = size - seeds.length;
  const first = t.rounds[0];
  let next = 0;
  for (let m = 0; m < first.length; m++) {
    first[m].players[0] = seeds[next++];
    first[m].players[1] = m < byes ? null : seeds[next++];
    first[m].decided = [true, true];
  }
  t.status = "IN_PROGRESS";
  t.started_at = now;
  t.audit.push({ at: now, action: "STARTED", seed_order: seeds });
  for (const match of first) settle(t, match, now);
  return pendingMatches(t);
}

/** A match whose two slots are decided either waits to be played, or is settled without play. */
function settle(t, match, now) {
  if (match.status !== "WAITING" || !match.decided.every(Boolean)) return;
  const present = match.players.filter(Boolean);
  if (present.length === 2) { match.status = "PENDING"; return; }
  match.status = "COMPLETED";
  match.winner = present[0] || null;
  match.result = present.length ? "bye" : "no_contest";
  advance(t, match, now);
}

function advance(t, match, now) {
  if (t.status !== "IN_PROGRESS") return;
  const nextRound = t.rounds[match.round + 1];
  if (!nextRound) {
    t.status = "COMPLETED";
    t.completed_at = now;
    t.champion = match.winner;
    // A finalist who never came is not the runner-up.
    const played = ["completed", "forfeit"].includes(match.result);
    t.runner_up = played ? match.players.find((p) => p && p !== match.winner) || null : null;
    t.audit.push({ at: now, action: "COMPLETED", champion: t.champion });
    return;
  }
  const next = nextRound[Math.floor(match.index / 2)];
  const slot = match.index % 2;
  next.players[slot] = match.winner;
  next.decided[slot] = true;
  settle(t, next, now);
}

function findMatch(t, round, index) {
  const match = t.rounds[round] && t.rounds[round][index];
  if (!match) throw Error("MATCH_NOT_FOUND");
  return match;
}

/** Records a verified result once and advances the winner. Returns matches waiting to be played. */
function recordResult(t, round, index, winnerId, result, now) {
  if (t.status !== "IN_PROGRESS") throw Error("TOURNAMENT_NOT_ACTIVE");
  const match = findMatch(t, round, index);
  if (match.status === "COMPLETED") return [];
  if (!match.players.includes(winnerId)) throw Error("WINNER_NOT_IN_MATCH");
  match.status = "COMPLETED";
  match.winner = winnerId;
  match.result = result;
  t.audit.push({ at: now, action: "MATCH_RESULT", round, index, winner: winnerId, result });
  advance(t, match, now);
  return pendingMatches(t);
}

function pendingMatches(t) {
  if (t.status !== "IN_PROGRESS") return [];
  const out = [];
  for (const round of t.rounds) for (const match of round) if (match.status === "PENDING") out.push(match);
  return out;
}

/** The start time the admin set for this round, or null (open as soon as the players are known). */
function roundTime(t, round) {
  const times = t.round_times || [];
  if (!times.length || !t.rounds.length) return null;
  // Fewer players than places: the bracket has fewer rounds, and the last times are used.
  const at = times[times.length - t.rounds.length + round];
  return Number.isFinite(at) ? at : null;
}

/** Opens check-in for every waiting match whose round time has come. Returns the opened matches. */
function openDue(t, now, checkinMs) {
  const opened = [];
  for (const match of pendingMatches(t)) {
    const at = roundTime(t, match.round);
    if (at !== null && now < at) continue;
    match.status = "CHECKIN";
    match.opens_at = now;
    match.checkin_deadline = now + checkinMs;
    match.checked_in = [];
    t.audit.push({ at: now, action: "CHECKIN_OPEN", round: match.round, index: match.index });
    opened.push(match);
  }
  return opened;
}

/** The player's match that is open for check-in, or null. */
function openMatchFor(t, accountId) {
  if (t.status !== "IN_PROGRESS") return null;
  for (const round of t.rounds) for (const m of round) if (m.status === "CHECKIN" && m.players.includes(accountId)) return m;
  return null;
}

/** READY: the player is here for their match. Returns the match. */
function checkIn(t, accountId, now) {
  const match = openMatchFor(t, accountId);
  if (!match) throw Error("NO_MATCH_OPEN");
  if (!match.checked_in.includes(accountId)) {
    match.checked_in.push(accountId);
    t.audit.push({ at: now, action: "CHECKED_IN", round: match.round, index: match.index, account_id: accountId });
  }
  return match;
}

function bothCheckedIn(match) { return match.players.every((p) => p && match.checked_in.includes(p)); }

/** Check-in matches whose time ran out before both players were ready. */
function expiredCheckins(t, now) {
  if (t.status !== "IN_PROGRESS") return [];
  const out = [];
  for (const round of t.rounds) for (const m of round) {
    if (m.status === "CHECKIN" && m.checkin_deadline !== null && now >= m.checkin_deadline && !bothCheckedIn(m)) out.push(m);
  }
  return out;
}

/** Walkover for the player who came, or no contest when neither came. */
function resolveNoShow(t, match, now) {
  const came = match.players.filter((p) => p && match.checked_in.includes(p));
  match.no_show = match.players.filter((p) => p && !came.includes(p));
  if (came.length === 1) return recordResult(t, match.round, match.index, came[0], "walkover", now);
  match.status = "COMPLETED";
  match.winner = null;
  match.result = "no_contest";
  t.audit.push({ at: now, action: "MATCH_RESULT", round: match.round, index: match.index, winner: null, result: "no_contest" });
  advance(t, match, now);
  return pendingMatches(t);
}

/** True while the player still has tournament games to play (or is waiting to start). */
function isActiveFor(t, accountId) {
  if (!isEntrant(t, accountId)) return false;
  if (t.status === "REGISTRATION") return true;
  if (t.status !== "IN_PROGRESS") return false;
  for (const round of t.rounds) for (const match of round) {
    if (match.status === "COMPLETED" && match.players.includes(accountId) && match.winner !== accountId) return false;
  }
  return true;
}

/** True while the player has pressed READY and waits, or is playing a match of this cup. */
function isBusyFor(t, accountId) {
  if (t.status !== "IN_PROGRESS") return false;
  for (const round of t.rounds) for (const m of round) {
    if (m.status === "PLAYING" && m.players.includes(accountId)) return true;
    if (m.status === "CHECKIN" && m.checked_in.includes(accountId)) return true;
  }
  return false;
}

/** The player's next unfinished match, or null. */
function nextMatchFor(t, accountId) {
  if (t.status !== "IN_PROGRESS" || !isActiveFor(t, accountId)) return null;
  for (const round of t.rounds) for (const m of round) {
    if (m.status !== "COMPLETED" && m.players.includes(accountId)) return m;
  }
  return null;
}

/** Cup points for each player: match wins (walkovers too), the final and the cup. */
function computePoints(t) {
  const points = {};
  const add = (id, n) => { if (id) points[id] = (points[id] || 0) + n; };
  for (const round of t.rounds) for (const m of round) {
    if (m.status === "COMPLETED" && m.winner && ["completed", "forfeit", "walkover"].includes(m.result)) add(m.winner, POINTS.match_win);
  }
  if (t.status === "COMPLETED" && t.rounds.length) {
    const final = t.rounds[t.rounds.length - 1][0];
    for (const p of final.players) if (p && !final.no_show.includes(p)) add(p, POINTS.finalist);
    add(t.champion, POINTS.champion);
  }
  return points;
}

/**
 * In-game coin prizes the admin set for this cup: the champion, the runner-up, and each
 * semi-finalist who lost a played match. A player who did not come gets nothing.
 */
function computePrizes(t) {
  const prizes = {};
  if (t.status !== "COMPLETED") return prizes;
  const coins = t.prize_coins || {};
  const give = (id, amount) => { if (id && amount > 0) prizes[id] = (prizes[id] || 0) + amount; };
  give(t.champion, coins.champion || 0);
  give(t.runner_up, coins.runner_up || 0);
  if (t.rounds.length >= 2) {
    for (const m of t.rounds[t.rounds.length - 2]) {
      if (m.status !== "COMPLETED" || !["completed", "forfeit"].includes(m.result)) continue;
      give(m.players.find((p) => p && p !== m.winner), coins.semi_finalist || 0);
    }
  }
  return prizes;
}

function nameOf(t, accountId) {
  const entrant = t.entrants.find((e) => e.account_id === accountId);
  return entrant ? entrant.display_name : null;
}

const iso = (ms) => (ms === null || ms === undefined ? null : new Date(ms).toISOString());

function summary(t, accountId) {
  const firstRound = t.round_times && t.round_times.length ? t.round_times[0] : null;
  return {
    tournament_id: t.id, name: t.name, mode: t.mode, status: t.status, capacity: t.capacity,
    entrant_count: t.entrants.length, auto: t.auto,
    starts_at: iso(t.starts_at),
    first_round_at: iso(firstRound),
    prize_coins: { ...(t.prize_coins || {}) },
    registered: !!accountId && isEntrant(t, accountId),
    needs_approval: !!t.approval,
    request_status: t.approval ? requestStatus(t, accountId) : null,
    champion_name: t.champion ? nameOf(t, t.champion) : null,
    cancel_reason: t.cancel_reason,
  };
}

/** Public view: display names only, never emails or tokens. `viewers` maps room id -> people watching. */
function detail(t, accountId, viewers = new Map()) {
  const player = (id) => (id ? { player_id: id, display_name: nameOf(t, id) } : null);
  const mine = accountId ? nextMatchFor(t, accountId) : null;
  const points = t.status === "COMPLETED" ? t.points : computePoints(t);
  return {
    ...summary(t, accountId),
    round_times: (t.round_times || []).map(iso),
    entrants: t.entrants.map((e) => ({ player_id: e.account_id, display_name: e.display_name })),
    seed_order: t.seed_order.map((id) => nameOf(t, id)),
    rounds: t.rounds.map((round) => round.map((m) => ({
      round: m.round, index: m.index, status: m.status, result: m.result,
      players: m.players.map(player),
      winner_name: m.winner ? nameOf(t, m.winner) : null,
      opens_at: iso(m.opens_at ?? roundTime(t, m.round)),
      checkin_deadline: iso(m.checkin_deadline),
      ready_count: m.checked_in.length,
      no_show_names: m.no_show.map((id) => nameOf(t, id)),
      // Anyone can watch a match while it is being played.
      room_id: m.status === "PLAYING" ? m.room_id : null,
      viewers: m.status === "PLAYING" && m.room_id ? viewers.get(m.room_id) || 0 : 0,
    }))),
    runner_up_name: t.runner_up ? nameOf(t, t.runner_up) : null,
    points: Object.entries(points).map(([id, n]) => ({ display_name: nameOf(t, id), points: n, prize: (t.prizes || {})[id] || 0 }))
      .sort((a, b) => b.points - a.points || b.prize - a.prize),
    my_match: mine ? {
      round: mine.round, status: mine.status,
      opponent_name: nameOf(t, mine.players.find((p) => p && p !== accountId)) || null,
      opens_at: iso(mine.opens_at ?? roundTime(t, mine.round)),
      checkin_deadline: iso(mine.checkin_deadline),
      ready: mine.checked_in.includes(accountId),
      opponent_ready: mine.checked_in.some((p) => p !== accountId),
      room_id: mine.status === "PLAYING" ? mine.room_id : null,
    } : null,
    my_points: accountId ? points[accountId] || 0 : 0,
    my_prize: accountId ? (t.prizes || {})[accountId] || 0 : 0,
  };
}

module.exports = {
  CAPACITIES, POINTS, PRIZE_PLACES, createTournament, upgrade, register, requestJoin, approve, decline, cancelRequest, requestStatus, withdraw, removeAccount, cancel, start, recordResult, pendingMatches,
  roundTime, openDue, openMatchFor, checkIn, bothCheckedIn, expiredCheckins, resolveNoShow,
  isEntrant, isActiveFor, isBusyFor, nextMatchFor, computePoints, computePrizes, summary, detail, nameOf,
};
