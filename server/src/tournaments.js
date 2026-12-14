"use strict";
// Free-entry single-elimination tournaments. Pure bracket logic: no sockets,
// no rooms. The game server creates a room for every match this returns.
const crypto = require("node:crypto");

const CAPACITIES = [4, 8, 16];
const MAX_NAME = 40;

function cleanName(value, fallback) {
  const name = String(value || "").replace(/[\x00-\x1f\x7f]/g, "").trim().slice(0, MAX_NAME);
  return name || fallback;
}

function createTournament({ name, capacity = 4, starts_at = null, created_by = "system", auto = false }, now) {
  capacity = Number(capacity);
  if (!CAPACITIES.includes(capacity)) throw Error("INVALID_CAPACITY");
  let startsAt = null;
  if (starts_at !== null && starts_at !== undefined && starts_at !== "") {
    startsAt = typeof starts_at === "number" ? starts_at : Date.parse(starts_at);
    if (!Number.isFinite(startsAt) || startsAt <= now) throw Error("INVALID_START_TIME");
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
    started_at: null,
    completed_at: null,
    entrants: [],
    seed_order: [],
    rounds: [],
    champion: null,
    runner_up: null,
    cancel_reason: null,
    audit: [{ at: now, action: "CREATED", by: created_by }],
  };
}

function isEntrant(t, accountId) { return t.entrants.some((e) => e.account_id === accountId); }

function register(t, entrant, now) {
  if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
  if (isEntrant(t, entrant.account_id)) throw Error("ALREADY_REGISTERED");
  if (t.entrants.length >= t.capacity) throw Error("TOURNAMENT_FULL");
  t.entrants.push({ account_id: entrant.account_id, display_name: entrant.display_name, registered_at: now });
  t.audit.push({ at: now, action: "REGISTERED", account_id: entrant.account_id });
}

function withdraw(t, accountId, now) {
  if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
  const index = t.entrants.findIndex((e) => e.account_id === accountId);
  if (index < 0) throw Error("NOT_REGISTERED");
  t.entrants.splice(index, 1);
  t.audit.push({ at: now, action: "WITHDREW", account_id: accountId });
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

/** Seeds randomly and builds the bracket. Returns the matches ready to play. */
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
    for (let m = 0; m < size / 2 ** (r + 1); m++) {
      matches.push({ round: r, index: m, players: [null, null], status: "WAITING", winner: null, result: null, room_id: null, match_id: null });
    }
    t.rounds.push(matches);
  }
  // Byes go to the first seeds so no match is bye-versus-bye.
  const byes = size - seeds.length;
  const first = t.rounds[0];
  let next = 0;
  for (let m = 0; m < first.length; m++) {
    first[m].players[0] = seeds[next++];
    first[m].players[1] = m < byes ? null : seeds[next++];
  }
  t.status = "IN_PROGRESS";
  t.started_at = now;
  t.audit.push({ at: now, action: "STARTED", seed_order: seeds });
  for (let m = 0; m < byes; m++) {
    const match = first[m];
    match.status = "COMPLETED";
    match.result = "bye";
    match.winner = match.players[0];
    advance(t, match, now);
  }
  for (const match of first) if (match.status === "WAITING" && match.players.every(Boolean)) match.status = "PENDING";
  return pendingMatches(t);
}

function advance(t, match, now) {
  const nextRound = t.rounds[match.round + 1];
  if (!nextRound) {
    t.status = "COMPLETED";
    t.completed_at = now;
    t.champion = match.winner;
    t.runner_up = match.players.find((p) => p && p !== match.winner) || null;
    t.audit.push({ at: now, action: "COMPLETED", champion: t.champion });
    return;
  }
  const next = nextRound[Math.floor(match.index / 2)];
  next.players[match.index % 2] = match.winner;
  if (next.players.every(Boolean) && next.status === "WAITING") next.status = "PENDING";
}

function findMatch(t, round, index) {
  const match = t.rounds[round] && t.rounds[round][index];
  if (!match) throw Error("MATCH_NOT_FOUND");
  return match;
}

/** Records a verified result once and advances the winner. Returns newly playable matches. */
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

function nameOf(t, accountId) {
  const entrant = t.entrants.find((e) => e.account_id === accountId);
  return entrant ? entrant.display_name : null;
}

function summary(t, accountId) {
  return {
    tournament_id: t.id, name: t.name, mode: t.mode, status: t.status, capacity: t.capacity,
    entrant_count: t.entrants.length, auto: t.auto,
    starts_at: t.starts_at ? new Date(t.starts_at).toISOString() : null,
    registered: !!accountId && isEntrant(t, accountId),
    champion_name: t.champion ? nameOf(t, t.champion) : null,
    cancel_reason: t.cancel_reason,
  };
}

/** Public view: display names only, never emails or tokens. */
function detail(t, accountId) {
  return {
    ...summary(t, accountId),
    entrants: t.entrants.map((e) => ({ player_id: e.account_id, display_name: e.display_name })),
    seed_order: t.seed_order.map((id) => nameOf(t, id)),
    rounds: t.rounds.map((round) => round.map((m) => ({
      round: m.round, index: m.index, status: m.status, result: m.result,
      players: m.players.map((id) => (id ? { player_id: id, display_name: nameOf(t, id) } : null)),
      winner_name: m.winner ? nameOf(t, m.winner) : null,
    }))),
    runner_up_name: t.runner_up ? nameOf(t, t.runner_up) : null,
  };
}

module.exports = {
  CAPACITIES, createTournament, register, withdraw, cancel, start, recordResult, pendingMatches,
  isEntrant, isActiveFor, summary, detail, nameOf,
};
