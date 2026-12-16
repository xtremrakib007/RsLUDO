"use strict";
// Authoritative Classic Ludo rules. Pure functions over a plain state object so
// they can be unit tested and persisted as JSON.

const SAFE_TRACK = [0, 8, 13, 21, 26, 34, 39, 47];
const HOME = 56;

const seatsFor = (n) => (n === 2 ? [0, 2] : n === 3 ? [0, 1, 2] : [0, 1, 2, 3]);
const phaseName = (n) => ["AWAITING_ROLL", "AWAITING_MOVE", "GAME_OVER"][n] || "AWAITING_ROLL";

function freshState(seats) {
  const progress = {};
  for (const seat of seats) progress[seat] = [-1, -1, -1, -1];
  return {
    schema_version: 2, seats: [...seats], progress, turn_index: 0, phase: 0, last_roll: 0,
    consecutive_sixes: 0, finish_order: [], forfeited: [], sequence: 0,
  };
}
function currentSeat(s) { return s.seats[s.turn_index]; }
function trackIndex(seat, p) { return p < 0 || p > 50 ? -1 : (seat * 13 + p) % 52; }
function isSafe(i) { return SAFE_TRACK.includes(i); }
function target(from, roll) {
  if (from === -1) return roll === 6 ? 0 : -2;
  if (from >= HOME) return -2;
  const to = from + roll;
  return to > HOME ? -2 : to;
}
function isOut(s, seat) {
  return s.finish_order.includes(seat) || (s.forfeited || []).includes(seat);
}
function activeSeats(s) { return s.seats.filter((seat) => !isOut(s, seat)); }
function legalMoves(s, roll) {
  const seat = currentSeat(s), out = [];
  for (let pawn = 0; pawn < 4; pawn++) {
    const from = s.progress[seat][pawn], to = target(from, roll);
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
function finished(s, seat) { return s.progress[seat].filter((p) => p === HOME).length === 4; }
function score(s, seat) { return s.progress[seat].reduce((x, p) => x + p + 1, 0); }
/** Finishers first, then players still racing (by progress), then forfeits (latest forfeit ranks higher). */
function ranking(s) {
  const forfeited = s.forfeited || [];
  const result = [...s.finish_order];
  const racing = s.seats.filter((seat) => !result.includes(seat) && !forfeited.includes(seat))
    .sort((a, b) => score(s, b) - score(s, a));
  return result.concat(racing, [...forfeited].reverse());
}
function gameOverIfDecided(s, events) {
  if (activeSeats(s).length > 1) return false;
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
  if (legalMoves(s, roll).length === 0) { nextTurn(s); return [rolled, { type: "NO_MOVES", seat }]; }
  s.phase = 1;
  return [rolled];
}
function applyMove(s, pawn) {
  if (s.phase !== 1) throw Error("MOVE_NOT_ALLOWED");
  const move = legalMoves(s, s.last_roll).find((m) => m.pawn === pawn);
  if (!move) throw Error("ILLEGAL_MOVE");
  const events = [{ type: "PAWN_MOVED", ...move }];
  s.progress[move.seat][pawn] = move.to;
  const track = trackIndex(move.seat, move.to);
  let captured = false;
  if (track >= 0 && !isSafe(track)) {
    for (const seat of s.seats) if (seat !== move.seat) {
      for (let p = 0; p < 4; p++) if (trackIndex(seat, s.progress[seat][p]) === track) {
        const from = s.progress[seat][p]; s.progress[seat][p] = -1;
        events.push({ type: "PAWN_CAPTURED", seat: move.seat, pawn, victim_seat: seat, victim_pawn: p, track_index: track, from });
        captured = true;
      }
    }
  }
  let extra = s.last_roll === 6 || captured;
  if (move.to === HOME) { events.push({ type: "PAWN_FINISHED", seat: move.seat, pawn }); extra = true; }
  if (move.to === HOME && finished(s, move.seat)) {
    s.finish_order.push(move.seat);
    events.push({ type: "PLAYER_FINISHED", seat: move.seat, place: s.finish_order.length });
    if (gameOverIfDecided(s, events)) return events;
    extra = false;
  }
  if (extra) s.phase = 0; else nextTurn(s);
  return events;
}
/** Removes a seat from the race (left, disconnected too long, or idle). */
function forfeit(s, seat) {
  if (s.phase === 2) throw Error("MATCH_OVER");
  if (!s.seats.includes(seat) || isOut(s, seat)) throw Error("CANNOT_FORFEIT");
  if (!s.forfeited) s.forfeited = [];
  const wasCurrent = currentSeat(s) === seat;
  s.forfeited.push(seat);
  s.progress[seat] = [-1, -1, -1, -1];
  const events = [{ type: "PLAYER_FORFEITED", seat }];
  if (gameOverIfDecided(s, events)) return events;
  if (wasCurrent) nextTurn(s);
  return events;
}
/** Plays the current turn for an idle player: roll, or move the most advanced legal pawn. */
function autoAction(s, rollDie) {
  if (s.phase === 0) return applyRoll(s, rollDie());
  if (s.phase === 1) {
    const moves = legalMoves(s, s.last_roll).sort((a, b) => b.to - a.to);
    return applyMove(s, moves[0].pawn);
  }
  throw Error("MATCH_OVER");
}

module.exports = {
  seatsFor, phaseName, freshState, currentSeat, legalMoves, applyRoll, applyMove, forfeit,
  autoAction, ranking, activeSeats, trackIndex, isSafe,
};
