"use strict";
// Coins won in online matches, and the leaderboard built from them. Coins are
// worked out here on the server from each match result, so a player's rank
// cannot be raised by editing the app. Coins only buy things inside the game and
// are never paid out. The app gives the same amounts to the player's coin purse
// (scripts/core/rewards.gd MATCH_COINS); coins bought through Google Play are
// counted apart, in wallet.js.

/** Coins for a finished online match: by place, or by team in Team Up. */
const MATCH_COINS = { win: 100, second: 40, third: 20, played: 10, team_win: 100, team_loss: 10 };

/**
 * Coins one player earns from a match result row ({ place, forfeited, won }).
 * A player who left the match before finishing earns nothing; a match with bots
 * in it pays half.
 */
function coinsForResult(row, team = false, withBots = false) {
  if (!row || row.forfeited || row.bot) return 0;
  let amount = MATCH_COINS.played;
  if (team) amount = row.won ? MATCH_COINS.team_win : MATCH_COINS.team_loss;
  else if (row.place === 1) amount = MATCH_COINS.win;
  else if (row.place === 2) amount = MATCH_COINS.second;
  else if (row.place === 3) amount = MATCH_COINS.third;
  return withBots ? Math.floor(amount / 2) : amount;
}

/** Best first: most coins won, then most wins, then fewest games for them. */
function compareRanked(a, b) {
  const sa = a.stats || {}, sb = b.stats || {};
  return (sb.coins_won || 0) - (sa.coins_won || 0)
    || (sb.wins || 0) - (sa.wins || 0)
    || (sb.tournament_wins || 0) - (sa.tournament_wins || 0)
    || (sa.games_played || 0) - (sb.games_played || 0);
}

/** Accounts that appear on the leaderboard: they finished at least one online match or cup. */
function isRanked(account) {
  const s = account.stats || {};
  return (s.games_played || 0) > 0 || (s.tournament_wins || 0) > 0;
}

function entry(account, rank) {
  const s = account.stats || {};
  return {
    rank, player_id: account.id, display_name: account.display_name,
    coins_won: s.coins_won || 0, wins: s.wins || 0, games_played: s.games_played || 0,
    tournament_wins: s.tournament_wins || 0, tournaments_played: s.tournaments_played || 0,
  };
}

/**
 * The leaderboard for `accounts` (already filtered to the scope), best first.
 * Returns the top `limit` entries and, for `meId`, that player's own entry
 * (its rank counted in the same list), or null when they are not on it.
 */
function buildLeaderboard(accounts, meId = null, limit = 20) {
  const ranked = accounts.filter(isRanked).sort(compareRanked);
  const entries = ranked.slice(0, limit).map((a, i) => entry(a, i + 1));
  const myIndex = meId ? ranked.findIndex((a) => a.id === meId) : -1;
  return { entries, me: myIndex >= 0 ? entry(ranked[myIndex], myIndex + 1) : null, total: ranked.length };
}

/** Account ids of everyone `accountId` has shared a finished online match with. */
function playedWith(history, accountId) {
  const out = new Set();
  for (const row of history) {
    const ids = (row.players || []).map((p) => p.account_id).filter(Boolean);
    if (!ids.includes(accountId)) continue;
    for (const other of ids) if (other !== accountId) out.add(other);
  }
  return out;
}

/** Coins each account won in `history`, for accounts made before coins were counted. */
function coinsFromHistory(history) {
  const totals = new Map();
  for (const row of history) for (const p of row.players || []) {
    if (!p.account_id) continue;
    totals.set(p.account_id, (totals.get(p.account_id) || 0) + coinsForResult(p, !!row.team, !!row.bots));
  }
  return totals;
}

// --- coin tables ------------------------------------------------------------
// A quick match can have an entry: everyone puts in the same coins when it starts, and
// they come back out as prizes. Nothing is added or kept: prizes always add up to the pot.
// These coins never count on the leaderboard, so nobody can buy a rank with a big entry.

/** Entries players can pick; RSLUDO_COIN_ENTRIES changes them, and an empty value turns coin tables off. */
const COIN_ENTRIES = [100, 500, 1000];

/** "100, 500" -> [100, 500]; undefined -> the usual entries; "" or "0" -> none. */
function parseEntries(text) {
  if (text === undefined || text === null) return [...COIN_ENTRIES];
  const values = String(text).split(",").map((x) => Number(x.trim())).filter((n) => Number.isInteger(n) && n > 0 && n <= 1_000_000);
  return [...new Set(values)].sort((a, b) => a - b).slice(0, 5);
}

/** What first and second place get. With 3 or 4 players second place gets its entry back. */
function entryPrizes(entry, playerCount) {
  const second = playerCount >= 3 ? entry : 0;
  return { first: entry * playerCount - second, second };
}

/** Each result row's prize. A second place who left the match gets nothing: it goes to the winner. */
function prizeForRow(row, rows, entry) {
  if (!entry) return 0;
  const { first, second } = entryPrizes(entry, rows.length);
  const runnerUp = rows.find((r) => r.place === 2);
  const secondPaid = second && runnerUp && !runnerUp.forfeited;
  if (row.place === 1) return first + (secondPaid ? 0 : second);
  return row.place === 2 && secondPaid ? second : 0;
}

module.exports = { COIN_ENTRIES, parseEntries, entryPrizes, prizeForRow, MATCH_COINS, coinsForResult, compareRanked, buildLeaderboard, playedWith, coinsFromHistory };
