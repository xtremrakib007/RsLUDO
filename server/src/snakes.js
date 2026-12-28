"use strict";
// Authoritative Snakes & Ladders. The state has the same turn fields as Ludo's
// (seats, turn_index, phase, finish_order, forfeited...), so rules.js runs turns,
// places and players who leave for both games; here is only what differs.

const LAST_SQUARE = 100;
/** The boards of scripts/core/snakes_ladders/snl_boards.gd (a test compares them). */
const BOARDS = [
  { id: "easy", title: "Easy Climb", ladders: { 3: 22, 8: 30, 20: 41, 28: 55, 36: 57, 51: 72, 63: 84, 71: 92 }, snakes: { 25: 5, 47: 26, 62: 43, 87: 66, 95: 75 } },
  { id: "classic", title: "Classic", ladders: { 4: 25, 13: 46, 33: 49, 42: 63, 50: 69, 62: 81, 74: 92 }, snakes: { 27: 5, 40: 3, 43: 18, 54: 31, 66: 45, 76: 58, 89: 53, 99: 41 } },
  { id: "long_snakes", title: "Long Snakes", ladders: { 6: 27, 15: 37, 32: 53, 47: 68, 58: 78, 70: 91 }, snakes: { 34: 12, 48: 9, 65: 24, 79: 39, 82: 38, 88: 52, 94: 56, 97: 61 } },
  { id: "ladders", title: "Ladder Party", ladders: { 2: 19, 5: 35, 11: 29, 16: 45, 24: 44, 31: 52, 39: 60, 48: 67, 56: 77, 61: 83, 72: 93, 80: 98 }, snakes: { 37: 17, 59: 41, 69: 50, 86: 64, 96: 74 } },
  { id: "tricky", title: "Tricky Finish", ladders: { 3: 39, 10: 32, 26: 47, 44: 64, 57: 76, 67: 85 }, snakes: { 21: 4, 30: 8, 46: 25, 52: 29, 62: 37, 74: 53, 87: 68, 91: 70, 93: 72, 98: 78, 99: 80 } },
];

/** Everyone waits at START (0). The state carries its board, so apps draw exactly what is played. */
function setUp(state, board) {
  state.snakes_game = true;
  state.board = structuredClone(board);
  state.positions = {};
  for (const seat of state.seats) state.positions[seat] = 0;
  delete state.progress;
}
/**
 * Moves the pawn for a roll; there is never a choice. Only the square it stops on counts.
 * 100 needs an exact roll. Returns the events and whether this player reached 100.
 */
function move(state, seat, roll) {
  const from = state.positions[seat], to = from + roll;
  if (to > LAST_SQUARE) return { events: [{ type: "NO_MOVES", seat }], finished: false };
  const events = [{ type: "PAWN_MOVED", seat, pawn: 0, from, to }];
  const { ladders, snakes } = state.board;
  const landed = ladders[to] ?? snakes[to] ?? to;
  if (landed !== to) events.push({ type: landed > to ? "LADDER_CLIMB" : "SNAKE_SLIDE", seat, from: to, to: landed });
  state.positions[seat] = landed;
  return { events, finished: landed === LAST_SQUARE };
}

module.exports = { BOARDS, LAST_SQUARE, setUp, move };
