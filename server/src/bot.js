"use strict";
// How bots choose a pawn. The app's offline bots (scripts/ai/ludo_bot.gd) think the same
// way with the same numbers: change both together (test/bot.test.js and
// tests/unit/test_bot_choices.gd check them against the same positions).
//
// A bot tries every legal move and keeps the one that leaves the best position. It knows
// only what a person at the board sees, and the dice are rolled the same way for everyone.
const rules = require("./rules");

/** What a position is worth, in steps along the track. Found by playing thousands of matches. */
const WEIGHTS = {
  out: 28, // a pawn on the board instead of in base, where it waits for a six
  safe: 4.6, // standing where nobody can capture it
  column: 4.6, // in the home column: safe for good
  home: 17, // a pawn home
  pair: 1, // two together: one pawn alone cannot capture them
  risk: 0.65, // fear of losing a pawn before the next turn
  hunt: 0.46, // chance to capture somebody next turn
  chased: 0.23, // an opponent a little further behind
  rivals: 1, // how much the opponents' positions count
  leader: 0.6, // extra for the opponent closest to winning
  again: 14, // rolling again
};
/** 1 Kill Win: the first capture wins, so only being caught and catching count. */
const KILL_WEIGHTS = { out: 24, safe: 6, column: 5.5, home: 16, pair: 2, risk: 7, hunt: 12, chased: 1, rivals: 0.5, leader: 0.5, again: 8 };

const IN_BASE = -1;

/** The board as the bot sees it: everything `evaluate` needs, worked out once per choice. */
function look(s) {
  const arms = s.seats.length > 4 ? 6 : 4;
  const out = s.forfeited || [];
  return { s, arms, lap: arms * 13, lastTrack: arms * 13 - 2, home: rules.homeOf(s), racing: s.seats.filter((seat) => !out.includes(seat)) };
}
const square = (b, seat, p) => (p < 0 || p > b.lastTrack ? -1 : (seat * 13 + p) % b.lap);

/**
 * The chance that `hunter` lands on `track` in one turn: with one roll, or with a six and
 * then another roll (the six may move any pawn, or bring one out of base).
 */
function hitChance(b, progress, hunter, track) {
  let first = 0, second = 0; // one bit for each roll that hits
  for (const p of progress[hunter]) {
    if (p === IN_BASE) {
      const d = (track - hunter * 13 + b.lap) % b.lap;
      if (d >= 1 && d <= 6) second |= 1 << d;
      continue;
    }
    if (p > b.lastTrack) continue;
    const d = (track - square(b, hunter, p) + b.lap) % b.lap;
    if (d < 1 || d > 12 || p + d > b.lastTrack) continue;
    if (d <= 6) { first |= 1 << d; second |= 1 << d; } else second |= 1 << (d - 6);
  }
  const count = (bits) => { let n = 0; for (let r = 1; r <= 6; r++) n += (bits >> r) & 1; return n; };
  if (first & (1 << 6)) return count(first) / 6;
  return (count(first) + count(second) / 6) / 6;
}

/** An opponent 7 to 18 squares behind will be close soon. */
function chasers(b, progress, hunter, track) {
  let n = 0;
  for (const p of progress[hunter]) {
    if (p < 0 || p > b.lastTrack) continue;
    const d = (track - square(b, hunter, p) + b.lap) % b.lap;
    if (d >= 7 && d <= 18 && p + d <= b.lastTrack) n++;
  }
  return n;
}

/** How far one player has got, in steps, with what each kind of place is worth. */
function standing(b, progress, seat, w) {
  let v = 0;
  for (let i = 0; i < 4; i++) {
    const p = progress[seat][i];
    if (p === IN_BASE) continue;
    v += w.out + p;
    if (p === b.home) v += w.home;
    else if (p > b.lastTrack) v += w.column;
    else {
      const at = square(b, seat, p);
      if (rules.isSafe(at)) v += w.safe;
      else for (let j = 0; j < 4; j++) if (j !== i && progress[seat][j] === p) { v += w.pair; break; }
    }
  }
  return v;
}

/** How good the position is for `seat`, whose turn has just ended. */
function evaluate(b, progress, seat, w) {
  const { s } = b;
  const mine = b.racing.filter((o) => o === seat || rules.sameTeam(s, seat, o));
  const rivals = b.racing.filter((o) => !mine.includes(o));
  let v = 0;
  for (const own of mine) {
    v += standing(b, progress, own, w);
    for (let i = 0; i < 4; i++) {
      const p = progress[own][i], at = square(b, own, p);
      if (at < 0 || rules.isSafe(at) || progress[own].some((q, j) => j !== i && q === p)) continue;
      let spared = 1, near = 0;
      for (const o of rivals) {
        spared *= 1 - hitChance(b, progress, o, at);
        near += chasers(b, progress, o, at);
      }
      const loss = w.out + p;
      v -= w.risk * (1 - spared) * (loss + w.again) + w.chased * near * loss / 36;
    }
  }
  let best = -Infinity, sum = 0;
  for (const o of rivals) {
    const worth = standing(b, progress, o, w);
    sum += worth;
    best = Math.max(best, worth);
    for (let i = 0; i < 4; i++) {
      const p = progress[o][i], at = square(b, o, p);
      if (at < 0 || rules.isSafe(at) || progress[o].some((q, j) => j !== i && q === p)) continue;
      v += w.hunt * hitChance(b, progress, seat, at) * (w.out + p);
    }
  }
  if (rivals.length) v -= w.rivals * sum / rivals.length + w.leader * best;
  return v;
}

/**
 * The value of one legal move for the player on turn. When the move rolls again and `deep`,
 * it is the average of the best that each next roll can do.
 */
function scoreMove(b, move, w, deep = true) {
  const { s } = b;
  const progress = {};
  for (const seat of s.seats) progress[seat] = [...s.progress[seat]];
  progress[move.seat][move.pawn] = move.to;
  const at = square(b, move.seat, move.to);
  const attackers = at < 0 ? 0 : progress[move.seat].filter((p) => p === move.to).length;
  const victims = rules.captureVictims(s, move.seat, at, attackers);
  for (const v of victims) progress[v.seat][v.pawn] = IN_BASE;
  if (victims.length && s.kill_game) return 1e6;
  if (move.to === b.home && progress[move.seat].every((p) => p === b.home)) return 1e5;
  const value = evaluate(b, progress, move.seat, w);
  if (s.last_roll !== 6 && !victims.length && move.to !== b.home) return value;
  if (!deep) return value + w.again;
  let sum = 0;
  for (let roll = 1; roll <= 6; roll++) {
    // A third six in a row ends the turn.
    if (roll === 6 && s.last_roll === 6 && s.consecutive_sixes >= 2) { sum += value; continue; }
    const after = { ...s, progress, last_roll: roll };
    const b2 = { ...b, s: after };
    let top = -Infinity;
    for (const next of rules.legalMoves(after, roll)) top = Math.max(top, scoreMove(b2, next, w, false));
    sum += top === -Infinity ? value : top;
  }
  return sum / 6;
}

/** The pawn to move for the roll in `s`, or -1 when none can. */
function chooseMove(s) {
  const moves = rules.legalMoves(s, s.last_roll);
  if (moves.length < 2) return moves.length ? moves[0].pawn : -1;
  const b = look(s), w = s.kill_game ? KILL_WEIGHTS : WEIGHTS;
  let best = -1, top = -Infinity;
  for (const move of moves) {
    const value = scoreMove(b, move, w);
    if (value > top + 1e-6) { top = value; best = move.pawn; }
  }
  return best;
}

module.exports = { chooseMove };
