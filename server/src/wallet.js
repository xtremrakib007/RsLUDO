"use strict";
// The one place where cup entry fees are taken and prizes are paid.
//
// Today the currency is in-game coins, kept by the server so nobody can fake a balance:
// a player's cup coins are the coins they won in online matches (stats.coins_won, counted
// by the server), plus cup prizes, minus entry fees (refunds give a fee back).
// Nothing here takes or pays real money. Switching cups to another currency means
// replacing this module only; the tournament code calls nothing else for fees and prizes.

const CURRENCY = "coins";

function stats(account) {
  if (!account.stats) account.stats = {};
  return account.stats;
}

/** Cup coins the player can spend on entry fees. */
function balance(account) {
  if (!account) return 0;
  const s = stats(account);
  return Math.max(0, (s.coins_won || 0) + (s.cup_prizes || 0) - (s.cup_fees || 0));
}

/** Takes an entry fee, or throws NOT_ENOUGH_COINS. */
function charge(account, amount) {
  if (!account) throw Error("ACCOUNT_REQUIRED");
  if (!amount) return 0;
  if (balance(account) < amount) throw Error("NOT_ENOUGH_COINS");
  const s = stats(account);
  s.cup_fees = (s.cup_fees || 0) + amount;
  return amount;
}

/** Gives an entry fee back (withdrawn, or the cup was cancelled). */
function refund(account, amount) {
  if (!account || !amount) return 0;
  const s = stats(account);
  s.cup_fees = Math.max(0, (s.cup_fees || 0) - amount);
  return amount;
}

/** Pays a cup prize. */
function payout(account, amount) {
  if (!account || !amount) return 0;
  const s = stats(account);
  s.cup_prizes = (s.cup_prizes || 0) + amount;
  return amount;
}

module.exports = { CURRENCY, balance, charge, refund, payout };
