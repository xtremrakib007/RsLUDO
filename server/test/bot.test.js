"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const rules = require("../src/rules");
const bot = require("../src/bot");

function position(p) {
  const s = rules.freshState(p.seats, { team: p.mode === "team", quick: p.mode === "quick", kill: p.mode === "kill" });
  p.seats.forEach((seat, i) => { s.progress[seat] = [...p.progress[i]]; });
  return Object.assign(s, { turn_index: p.turn_index, last_roll: p.last_roll, consecutive_sixes: p.consecutive_sixes, finish_order: [...p.finish_order], phase: 1 });
}
const chosen = (p) => { const s = position(p); const pawn = bot.chooseMove(s); return rules.legalMoves(s, s.last_roll).find((m) => m.pawn === pawn); };
const two = (mine, theirs, roll, mode = "classic") => ({ mode, seats: [0, 2], progress: [mine, theirs], turn_index: 0, last_roll: roll, consecutive_sixes: 0, finish_order: [] });

test("bot: chooses the same as the app's offline bots (shared positions)", () => {
  // Made with this file's chooseMove; tests/unit/test_bot_choices.gd reads the same file.
  const positions = JSON.parse(fs.readFileSync(path.join(__dirname, "../../tests/fixtures/bot_positions.json"), "utf8"));
  assert.ok(positions.length >= 250);
  for (const p of positions) assert.equal(chosen(p).to, p.to, JSON.stringify(p));
});

test("bot: captures, runs from danger and does not walk into it", () => {
  // Seat 2 starts on square 26, so its pawn 4 steps out stands on square 30.
  assert.equal(chosen(two([27, 10, -1, -1], [4, -1, -1, -1], 3)).to, 30, "captures the pawn three ahead");
  assert.equal(chosen(two([28, 17, -1, -1], [2, -1, -1, -1], 3)).to, 20, "stays behind instead of passing just in front");
  assert.equal(chosen(two([12, 40, -1, -1], [-1, -1, -1, -1], 6, "kill")).from, -1, "1 Kill Win: a six brings a pawn out");
});

test("bot: clearly beats the simple choice of the turn timer", () => {
  let seed = 99;
  const random = () => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  let wins = 0;
  const games = 600;
  for (let g = 0; g < games; g++) {
    const s = rules.freshState([0, 2]), hero = (g % 2) * 2;
    s.turn_index = (g >> 1) % 2;
    while (s.phase !== 2) {
      if (s.phase === 0) rules.applyRoll(s, 1 + Math.floor(random() * 6));
      else rules.applyMove(s, rules.currentSeat(s) === hero ? bot.chooseMove(s) : rules.autoMovePawn(s));
    }
    if (rules.ranking(s)[0] === hero) wins++;
  }
  assert.ok(wins > games * 0.56, `won ${wins} of ${games}`);
});
