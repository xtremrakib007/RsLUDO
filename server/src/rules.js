"use strict";
// Authoritative Classic Ludo rules. Pure functions over a plain state object so
// they can be unit tested and persisted as JSON. Snakes & Ladders shares the turns,
// places and forfeits here; its board and moves are in snakes.js.
const snakes = require("./snakes");

// The board has one arm per colour: four arms for 2 to 4 players, six for 5 and 6.
// Every arm adds 13 track squares. Squares 0 and 8 of each arm are safe.
const ARM = 13;
const PLAYER_COUNTS = [2, 3, 4, 5, 6];
/** The home square on the four-armed board. */
const HOME = 56;

const armsFor = (count) => (count > 4 ? 6 : 4);
/** Steps from a pawn's start square to home: once round (less one square) and up the home column. */
const homeFor = (arms) => arms * ARM + 4;
const homeOf = (s) => homeFor(armsFor(s.seats.length));

const seatsFor = (n) => (n === 2 ? [0, 2] : Array.from({ length: n }, (_, seat) => seat));
const phaseName = (n) => ["AWAITING_ROLL", "AWAITING_MOVE", "GAME_OVER"][n] || "AWAITING_ROLL";

/** Quick mode: how many pawns each player races (the others sit out, counted as home). */
const QUICK_PAWNS = 2;

/**
 * A new match. `options.team` (4 players only) plays Team Up: partners sit opposite
 * (seats 0+2 against 1+3), never capture each other, a partner whose pawns are all home
 * keeps rolling to move the other partner's pawns, and the team wins when both are home.
 * `options.quick` (not with Team Up) plays Quick mode: each player races two pawns that
 * start on their start square (pawns 2 and 3 sit out, stored as already home), and the
 * match ends as soon as one player brings both home; everyone else is placed by how far
 * they got. A captured pawn goes back to base and needs a 6 as usual.
 * `options.kill` (not with Team Up or Quick) plays 1 Kill Win: four pawns each, one already
 * on its start square, and the first capture wins the match on the spot. A player who
 * brings all four home without a capture wins too.
 * `options.snakes` (up to 4 players, not with the others) plays Snakes & Ladders on that board
 * (one of snakes.BOARDS): one pawn each, a roll moves it at once.
 */
function freshState(seats, options = {}) {
  const quick = !!options.quick && !(options.team && seats.length === 4);
  const kill = !!options.kill && !quick && !(options.team && seats.length === 4);
  const progress = {};
  const home = homeFor(armsFor(seats.length));
  for (const seat of seats) progress[seat] = quick ? [0, 0, home, home] : kill ? [0, -1, -1, -1] : [-1, -1, -1, -1];
  const state = {
    schema_version: 2, seats: [...seats], progress, turn_index: 0, phase: 0, last_roll: 0,
    consecutive_sixes: 0, finish_order: [], forfeited: [], sequence: 0,
  };
  if (options.team && seats.length === 4) {
    state.team = true;
    state.teams = {};
    for (const seat of seats) state.teams[seat] = seat % 2;
  }
  if (quick) { state.quick_game = true; state.pawns_in_play = QUICK_PAWNS; }
  if (kill) state.kill_game = true;
  if (options.snakes) snakes.setUp(state, options.snakes);
  return state;
}
function teamOf(s, seat) { return s.team ? s.teams[seat] : -1 - seat; }
function sameTeam(s, a, b) { return !!s.team && a !== b && teamOf(s, a) === teamOf(s, b); }
function partnerOf(s, seat) {
  if (!s.team) return -1;
  const partner = s.seats.find((other) => sameTeam(s, seat, other));
  return partner === undefined ? -1 : partner;
}
/** Whose pawns `seat` moves on its turn: its own, or in Team Up its partner's once its own are all home. */
function movingSeat(s, seat) {
  if (s.team && s.finish_order.includes(seat) && !(s.forfeited || []).includes(seat)) {
    const partner = partnerOf(s, seat);
    if (partner >= 0 && !s.finish_order.includes(partner) && !(s.forfeited || []).includes(partner)) return partner;
  }
  return seat;
}
function currentSeat(s) { return s.seats[s.turn_index]; }
function trackIndex(seat, p, arms = 4) { return p < 0 || p > arms * ARM - 2 ? -1 : (seat * ARM + p) % (arms * ARM); }
function isSafe(i) { return i % ARM === 0 || i % ARM === 8; }
function target(from, roll, home = HOME) {
  if (from === -1) return roll === 6 ? 0 : -2;
  if (from >= home) return -2;
  const to = from + roll;
  return to > home ? -2 : to;
}
/** True once a seat takes no more turns: forfeited, or finished with no partner left to help. */
function isOut(s, seat) {
  if ((s.forfeited || []).includes(seat)) return true;
  if (!s.finish_order.includes(seat)) return false;
  return movingSeat(s, seat) === seat;
}
function activeSeats(s) { return s.seats.filter((seat) => !isOut(s, seat)); }
function legalMoves(s, roll) {
  const seat = movingSeat(s, currentSeat(s)), home = homeOf(s), out = [];
  for (let pawn = 0; pawn < 4; pawn++) {
    const from = s.progress[seat][pawn], to = target(from, roll, home);
    if (to >= 0) out.push({ seat, pawn, from, to });
  }
  return out;
}
function nextTurn(s) {
  s.consecutive_sixes = 0;
  s.phase = 0;
  for (let i = 0; i < s.seats.length; i++) {
    s.turn_index = (s.turn_index + 1) % s.seats.length;
    if (!isOut(s, currentSeat(s))) break;
  }
}
function finished(s, seat) { return s.progress[seat].filter((p) => p === homeOf(s)).length === 4; }
function score(s, seat) { return s.snakes_game ? s.positions[seat] : s.progress[seat].reduce((x, p) => x + p + 1, 0); }
/**
 * Team Up: the team whose partners both brought all pawns home; or, when a partner who
 * had not finished left the match, the other team. -9 while undecided (or not Team Up).
 */
function winningTeam(s) {
  if (!s.team) return -9;
  for (const seat of s.finish_order) {
    const partner = partnerOf(s, seat);
    if (partner < 0 || s.finish_order.includes(partner)) return teamOf(s, seat);
  }
  for (const seat of s.forfeited || []) {
    if (!s.finish_order.includes(seat)) return 1 - teamOf(s, seat);
  }
  return -9;
}
/**
 * Finishers first, then players still racing (by progress), then forfeits (latest forfeit
 * ranks higher). In Team Up both partners of the winning team come first.
 */
function ranking(s) {
  const forfeited = s.forfeited || [];
  const winners = winningTeam(s);
  if (winners !== -9) {
    const team = (t) => s.seats.filter((seat) => teamOf(s, seat) === t)
      .sort((a, b) => rankKey(s, a) - rankKey(s, b) || score(s, b) - score(s, a));
    return team(winners).concat(team(1 - winners));
  }
  const result = [...s.finish_order];
  const racing = s.seats.filter((seat) => !result.includes(seat) && !forfeited.includes(seat))
    .sort((a, b) => score(s, b) - score(s, a));
  return result.concat(racing, [...forfeited].reverse());
}
/** Sort key inside a team: finishers in finishing order, then racers, then forfeits. */
function rankKey(s, seat) {
  const done = s.finish_order.indexOf(seat);
  if (done >= 0) return done;
  return (s.forfeited || []).includes(seat) ? 100 : 50;
}
function gameOverIfDecided(s, events) {
  // Quick mode and 1 Kill Win end with their first winner; otherwise play on until the places are decided.
  const decided = s.team ? winningTeam(s) !== -9 : activeSeats(s).length <= 1 || ((!!s.quick_game || !!s.kill_game) && s.finish_order.length > 0);
  if (!decided) return false;
  s.phase = 2;
  const order = ranking(s);
  events.push({ type: "GAME_OVER", winner: order[0], ranking: order });
  return true;
}
function applyRoll(s, roll) {
  if (s.phase !== 0) throw Error("ROLL_NOT_ALLOWED");
  const seat = currentSeat(s);
  s.last_roll = roll;
  if (roll === 6) s.consecutive_sixes++; else s.consecutive_sixes = 0;
  const rolled = { type: "ROLLED", seat, value: roll };
  if (roll === 6 && s.consecutive_sixes >= 3) { nextTurn(s); return [rolled, { type: "THREE_SIXES", seat }]; }
  if (s.snakes_game) return [rolled, ...snakesMove(s, seat, roll)];
  if (legalMoves(s, roll).length === 0) { nextTurn(s); return [rolled, { type: "NO_MOVES", seat }]; }
  s.phase = 1;
  return [rolled];
}
/** Snakes & Ladders: the pawn walks at once. A six rolls again, except after reaching 100. */
function snakesMove(s, seat, roll) {
  const { events, finished: done } = snakes.move(s, seat, roll);
  if (done) {
    s.finish_order.push(seat);
    events.push({ type: "PLAYER_FINISHED", seat, place: s.finish_order.length });
    if (gameOverIfDecided(s, events)) return events;
  }
  if (done || roll !== 6) nextTurn(s);
  return events;
}
/** Pawns (indexes) of `seat` standing on main-track square `track`. */
function pawnsAt(s, seat, track) {
  const out = [];
  if (track < 0) return out;
  const arms = armsFor(s.seats.length);
  for (let p = 0; p < 4; p++) if (trackIndex(seat, s.progress[seat][p], arms) === track) out.push(p);
  return out;
}
/**
 * Opponent pawns that `seat` captures on `track` with `attackers` of its own pawns there
 * (the pawn that just landed included). A colour is captured only when the attacker has at
 * least as many pawns on the square: 1 vs 1 captures, one pawn landing on a pair cannot (it
 * just shares the square), and a second pawn joining it captures the pair (2 vs 2).
 */
function captureVictims(s, seat, track, attackers) {
  const count = Array.isArray(attackers) ? attackers.length : attackers;
  const victims = [];
  if (track < 0 || isSafe(track)) return victims;
  // Team Up partners never capture each other.
  for (const other of s.seats) if (other !== seat && !sameTeam(s, seat, other)) {
    const group = pawnsAt(s, other, track);
    if (group.length > 0 && group.length <= count) for (const p of group) victims.push({ seat: other, pawn: p });
  }
  return victims;
}
function applyMove(s, pawn) {
  if (s.phase !== 1) throw Error("MOVE_NOT_ALLOWED");
  const move = legalMoves(s, s.last_roll).find((m) => m.pawn === pawn);
  if (!move) throw Error("ILLEGAL_MOVE");
  const events = [{ type: "PAWN_MOVED", ...move }];
  s.progress[move.seat][pawn] = move.to;
  const home = homeOf(s);
  const track = trackIndex(move.seat, move.to, armsFor(s.seats.length));
  let captured = false;
  for (const victim of captureVictims(s, move.seat, track, pawnsAt(s, move.seat, track))) {
    const from = s.progress[victim.seat][victim.pawn]; s.progress[victim.seat][victim.pawn] = -1;
    events.push({ type: "PAWN_CAPTURED", seat: move.seat, pawn, victim_seat: victim.seat, victim_pawn: victim.pawn, track_index: track, from });
    captured = true;
  }
  if (captured && s.kill_game) {
    // 1 Kill Win: the first capture decides the match.
    s.finish_order.push(move.seat);
    gameOverIfDecided(s, events);
    return events;
  }
  let extra = s.last_roll === 6 || captured;
  if (move.to === home) { events.push({ type: "PAWN_FINISHED", seat: move.seat, pawn }); extra = true; }
  if (move.to === home && finished(s, move.seat)) {
    s.finish_order.push(move.seat);
    events.push({ type: "PLAYER_FINISHED", seat: move.seat, place: s.finish_order.length });
    if (gameOverIfDecided(s, events)) return events;
    extra = false;
  }
  if (extra) s.phase = 0; else nextTurn(s);
  return events;
}
/**
 * Removes a seat from the race (left, disconnected too long, or idle). In Team Up a partner
 * who had not finished leaving loses the match for their team; a finished partner who was
 * only helping just stops helping (their pawns stay home).
 */
function forfeit(s, seat) {
  if (s.phase === 2) throw Error("MATCH_OVER");
  if (!s.seats.includes(seat) || isOut(s, seat)) throw Error("CANNOT_FORFEIT");
  if (!s.forfeited) s.forfeited = [];
  const wasCurrent = currentSeat(s) === seat;
  const helper = s.finish_order.includes(seat);
  s.forfeited.push(seat);
  if (s.snakes_game) s.positions[seat] = 0;
  else if (!helper) s.progress[seat] = [-1, -1, -1, -1];
  const events = [{ type: "PLAYER_FORFEITED", seat }];
  if (gameOverIfDecided(s, events)) return events;
  if (wasCurrent) nextTurn(s);
  return events;
}
/**
 * The pawn the server moves when a player's move timer runs out. In order of preference:
 * a move that captures an opponent, one that brings a pawn home, one that brings a pawn
 * out of base, one that lands on a safe square or in the home column, then the most
 * advanced pawn. Each move is tried on a copy of the state, so captures follow the
 * same rules as a real move.
 */
function autoMovePawn(s) {
  const scored = legalMoves(s, s.last_roll).map((m) => {
    const trial = structuredClone(s);
    const events = applyMove(trial, m.pawn);
    const track = trackIndex(m.seat, m.to, armsFor(s.seats.length));
    let rank = 0;
    if (events.some((e) => e.type === "PAWN_CAPTURED")) rank = 5;
    else if (m.to === homeOf(s)) rank = 4;
    else if (m.from === -1) rank = 3;
    else if (track < 0 || isSafe(track)) rank = 2;
    return { pawn: m.pawn, rank, to: m.to };
  });
  scored.sort((a, b) => b.rank - a.rank || b.to - a.to || a.pawn - b.pawn);
  return scored.length ? scored[0].pawn : -1;
}
/** Plays the current step for a player whose timer ran out: roll, or move a pawn (see autoMovePawn). */
function autoAction(s, rollDie) {
  if (s.phase === 0) return applyRoll(s, rollDie());
  if (s.phase === 1) return applyMove(s, autoMovePawn(s));
  throw Error("MATCH_OVER");
}

module.exports = {
  seatsFor, phaseName, freshState, currentSeat, legalMoves, applyRoll, applyMove, forfeit,
  autoAction, autoMovePawn, ranking, activeSeats, trackIndex, isSafe, captureVictims, pawnsAt,
  isOut, movingSeat, partnerOf, sameTeam, winningTeam, homeOf, PLAYER_COUNTS, QUICK_PAWNS, HOME,
};
