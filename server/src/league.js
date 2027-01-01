"use strict";
// The weekly league. Signed-in players who finish a quick match or cup match join a group
// of up to 20 players of their league for that week. Points are the coins won in those
// matches; rooms with friends do not count, so nobody can be handed wins. On Monday
// (00:00 UTC) the first three get coins, the first five move up a league and the last
// three of a big enough group move down. Who does not play stays where they are.
const crypto = require("node:crypto");
const { weekOf } = require("./live_settings");

const WEEK_MS = 7 * 86_400_000;
const LEAGUES = [
  { id: "bronze", prizes: [300, 150, 75] },
  { id: "silver", prizes: [600, 300, 150] },
  { id: "gold", prizes: [1000, 500, 250] },
  { id: "diamond", prizes: [2000, 1000, 500] },
];
const GROUP_SIZE = 20;
const UP = 5;
const DOWN = 3;
/** Nobody moves down from a group smaller than this. */
const DOWN_FROM = 10;
/** Points needed for a prize or to move up, so a single game in a quiet week is not enough. */
const MIN_POINTS = 100;

/** Monday 00:00 UTC after week `week`. Weeks are numbered as in the app's Rewards.week_of(). */
const weekEnd = (week) => (week + 1) * WEEK_MS - 3 * 86_400_000;
const tierOf = (account) => Math.min(LEAGUES.length - 1, Math.max(0, account.league_tier || 0));

/** Most points first; with the same points, whoever had them first. */
function ranked(group) {
  return Object.entries(group.members).map(([account_id, m]) => ({ account_id, ...m }))
    .sort((a, b) => b.points - a.points || a.at - b.at || (a.account_id < b.account_id ? -1 : 1));
}

/** What a place in a finished group brings: { coins, tier }. */
function outcome(tier, place, size, points) {
  const enough = points >= MIN_POINTS;
  const coins = enough ? LEAGUES[tier].prizes[place - 1] || 0 : 0;
  if (enough && place <= UP) return { coins, tier: Math.min(LEAGUES.length - 1, tier + 1) };
  if (size >= DOWN_FROM && place > size - DOWN) return { coins, tier: Math.max(0, tier - 1) };
  return { coins, tier };
}

function createLeague({ store, clock, accounts, addCoinMove, sendAccount }) {
  let state = store.load("league", null) || { week: weekOf(clock()), groups: [] };
  const save = () => store.save("league", state);
  const groupOf = (accountId) => state.groups.find((g) => Object.hasOwn(g.members, accountId));

  /** Ends the week once Monday has come: prizes, moves between leagues, and empty groups. */
  function roll() {
    const week = weekOf(clock());
    if (week <= state.week) return;
    const done = state;
    const touched = [];
    for (const group of done.groups) {
      const rows = ranked(group);
      rows.forEach((row, i) => {
        const account = accounts.get(row.account_id);
        if (!account) return;
        const result = outcome(group.tier, i + 1, rows.length, row.points);
        account.league_tier = result.tier;
        // Shown once in the app, until LEAGUE_SEEN. The coins go with the app's other coin moves.
        account.league_result = { week: done.week, tier: group.tier, new_tier: result.tier, place: i + 1, players: rows.length, points: row.points, coins: result.coins };
        addCoinMove(account.id, { id: "league:" + done.week, kind: "league", coins: result.coins });
        touched.push(account.id);
      });
    }
    state = { week, groups: [] };
    if (touched.length) accounts.saveAccounts();
    save();
    for (const accountId of touched) sendAccount(accountId);
  }

  /** Points from a finished match. The first ones of the week put the player in a group. */
  function add(accountId, points) {
    roll();
    const account = accounts.get(accountId);
    if (!account || points <= 0) return;
    let group = groupOf(accountId);
    if (!group) {
      const tier = tierOf(account);
      group = state.groups.find((g) => g.tier === tier && Object.keys(g.members).length < GROUP_SIZE);
      if (!group) { group = { id: crypto.randomUUID(), tier, members: {} }; state.groups.push(group); }
      group.members[accountId] = { points: 0, at: 0 };
    }
    const mine = group.members[accountId];
    mine.points += points;
    mine.at = clock();
    save();
  }

  /** The group as one player sees it; before their first match of the week there are no entries. */
  function view(accountId) {
    roll();
    const account = accountId ? accounts.get(accountId) : null;
    const group = account ? groupOf(accountId) : null;
    const tier = group ? group.tier : account ? tierOf(account) : 0;
    const rows = group ? ranked(group) : [];
    return {
      week: state.week, ends_in_s: Math.max(0, Math.floor((weekEnd(state.week) - clock()) / 1000)), signed_in: !!account, tier,
      leagues: LEAGUES, up: UP, down: DOWN, down_from: DOWN_FROM, min_points: MIN_POINTS,
      entries: rows.map((row, i) => ({ place: i + 1, display_name: accounts.get(row.account_id)?.display_name || "Player", points: row.points, me: row.account_id === accountId })),
    };
  }

  /** The player has seen last week's result. */
  function seen(accountId) {
    const account = accounts.get(accountId);
    if (!account || !account.league_result) return;
    delete account.league_result;
    accounts.saveAccounts(accountId);
  }

  function removeAccount(accountId) {
    const group = groupOf(accountId);
    if (!group) return;
    delete group.members[accountId];
    save();
  }

  return { roll, add, view, seen, removeAccount };
}

module.exports = { createLeague, outcome, weekEnd, LEAGUES, GROUP_SIZE, MIN_POINTS };
