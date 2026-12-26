"use strict";
// Each signed-in player's coin wallet on the server: coins bought with real money
// through Google Play, the dice designs, pawn tokens and board themes they own, and the ones in use.
//
// Two kinds of coins, always counted apart:
// - earned coins: won by playing (matches, daily bonus, achievements, events). The
//   app keeps these in the player's purse, as before (scripts/core/rewards.gd).
// - bought coins: added here only after Google Play confirms the payment
//   (play_billing.js). The app cannot change this balance.
//
// Coins are only for things inside the game. Nothing here pays coins out, turns
// them into money, vouchers or goods, or moves them from one player to another,
// and nothing should be added that does.
const crypto = require("node:crypto");

/** Coin packs sold through Google Play: product id (as set up in the Play Console) -> coins. */
const COIN_PACKS = Object.freeze({ coins_500: 500, coins_1200: 1200, coins_2500: 2500, coins_6500: 6500 });

/** Designs for sale. Prices and ids match scripts/core/rewards.gd (DICE_STYLES, TOKENS, BOARD_THEMES). */
const DESIGNS = Object.freeze({
  dice: Object.freeze({ classic: 0, gold: 500, ruby: 800, emerald: 800, ocean: 800, midnight: 1500 }),
  token: Object.freeze({ classic: 0, king: 500, ninja: 800, wizard: 800, hero: 1000, astronaut: 1200, panda: 1500, robot: 2000 }),
  board: Object.freeze({ classic: 0, wood: 600, candy: 1000, ice: 1000, night: 1800, festival: 2500 }),
});
const KINDS = Object.keys(DESIGNS);
const LEDGER_LIMIT = 200;
const sha256 = (value) => crypto.createHash("sha256").update(value).digest("hex");

function emptyWallet() {
  return { bought: 0, bought_total: 0, owned: { dice: ["classic"], token: ["classic"], board: ["classic"] }, equipped: { dice: "classic", token: "classic", board: "classic" }, ledger: [] };
}

function priceOf(kind, designId) {
  const table = DESIGNS[kind];
  if (!table || !Object.prototype.hasOwnProperty.call(table, designId)) return null;
  return table[designId];
}

/** What a player's app gets to see of their wallet. */
function walletView(w) {
  return { bought: w.bought, owned: { dice: [...w.owned.dice], token: [...w.owned.token], board: [...w.owned.board] }, equipped: { ...w.equipped } };
}

/** The id the app gives Google Play for this account, so a purchase can only be claimed by it. */
function obfuscatedAccountId(accountId) {
  return sha256("rsludo-play:" + accountId).slice(0, 64);
}

class WalletService {
  constructor(store, clock = Date.now) {
    this.store = store;
    this.clock = clock;
    this.wallets = store.load("wallets", {}) || {};
    // sha256(purchase token) -> { account_id, product_id, coins, order_id, at, test }
    this.purchases = store.load("purchases", {}) || {};
  }

  save() { this.store.save("wallets", this.wallets); }
  savePurchases() { this.store.save("purchases", this.purchases); }

  /** The account's wallet, made on first use. */
  wallet(accountId) {
    if (!accountId) throw Error("NOT_SIGNED_IN");
    let w = this.wallets[accountId];
    if (!w) { w = emptyWallet(); this.wallets[accountId] = w; }
    return w;
  }

  view(accountId) { return walletView(this.wallet(accountId)); }

  /** Designs in use, for showing a player's dice and pawns to others. Null for guests. */
  equipped(accountId) {
    const w = accountId ? this.wallets[accountId] : null;
    return w ? { ...w.equipped } : null;
  }

  log(w, entry) {
    w.ledger.push({ at: new Date(this.clock()).toISOString(), ...entry });
    if (w.ledger.length > LEDGER_LIMIT) w.ledger.splice(0, w.ledger.length - LEDGER_LIMIT);
  }

  /**
   * Buys a design. `earnedAvailable` is the player's earned coins as their app holds
   * them; those are spent first, then bought coins for the rest. Returns how much of
   * each kind was spent, so the app can take the earned part out of its purse.
   */
  buyDesign(accountId, kind, designId, earnedAvailable) {
    const price = priceOf(kind, designId);
    if (price === null) throw Error("UNKNOWN_DESIGN");
    const w = this.wallet(accountId);
    if (w.owned[kind].includes(designId)) throw Error("ALREADY_OWNED");
    const earned = Math.max(0, Math.floor(Number(earnedAvailable) || 0));
    const earnedSpent = Math.min(price, earned);
    const boughtSpent = price - earnedSpent;
    if (boughtSpent > w.bought) throw Error("NOT_ENOUGH_COINS");
    w.bought -= boughtSpent;
    w.owned[kind].push(designId);
    w.equipped[kind] = designId;
    this.log(w, { type: "design", kind, design: designId, earned_spent: earnedSpent, bought_spent: boughtSpent });
    this.save();
    return { earned_spent: earnedSpent, bought_spent: boughtSpent, wallet: walletView(w) };
  }

  equip(accountId, kind, designId) {
    if (priceOf(kind, designId) === null) throw Error("UNKNOWN_DESIGN");
    const w = this.wallet(accountId);
    if (!w.owned[kind].includes(designId)) throw Error("NOT_OWNED");
    w.equipped[kind] = designId;
    this.save();
    return walletView(w);
  }

  /**
   * Designs the player bought on this device before the wallet existed (with earned
   * coins), added to the account once. Unknown ids are ignored.
   */
  importOwned(accountId, owned, equipped) {
    const w = this.wallet(accountId);
    let changed = false;
    for (const kind of KINDS) {
      const ids = Array.isArray(owned && owned[kind]) ? owned[kind].slice(0, 50) : [];
      for (const raw of ids) {
        const designId = String(raw);
        if (priceOf(kind, designId) === null || w.owned[kind].includes(designId)) continue;
        w.owned[kind].push(designId);
        changed = true;
      }
      const want = equipped && String(equipped[kind] || "");
      if (want && w.owned[kind].includes(want) && w.equipped[kind] !== want && w.equipped[kind] === "classic") {
        w.equipped[kind] = want;
        changed = true;
      }
    }
    if (changed) this.save();
    return walletView(w);
  }

  /** Whether this purchase token was already credited (to anyone). */
  purchaseRecord(purchaseToken) { return this.purchases[sha256(String(purchaseToken))] || null; }

  /**
   * Adds a Google Play coin pack after the server has verified it. Each purchase
   * token is credited once; sending it again (the app retrying) changes nothing.
   */
  creditPurchase(accountId, { productId, purchaseToken, orderId = null, test = false }) {
    const coins = COIN_PACKS[productId];
    if (!coins) throw Error("UNKNOWN_PRODUCT");
    const key = sha256(String(purchaseToken));
    const known = this.purchases[key];
    if (known) {
      if (known.account_id !== accountId) throw Error("PURCHASE_ALREADY_USED");
      return { coins: 0, duplicate: true, wallet: this.view(accountId) };
    }
    const w = this.wallet(accountId);
    w.bought += coins;
    w.bought_total += coins;
    this.purchases[key] = { account_id: accountId, product_id: productId, coins, order_id: orderId, at: new Date(this.clock()).toISOString(), test: !!test };
    this.log(w, { type: "coin_pack", product_id: productId, coins, order_id: orderId, test: !!test });
    this.savePurchases();
    this.save();
    return { coins, duplicate: false, wallet: walletView(w) };
  }

  /**
   * Takes bought coins for something in the game, such as a tournament entry.
   * Returns false (and takes nothing) when the player has too few.
   */
  spendBought(accountId, amount, reason) {
    const n = Math.floor(Number(amount));
    if (!(n > 0)) throw Error("INVALID_AMOUNT");
    const w = this.wallet(accountId);
    if (w.bought < n) return false;
    w.bought -= n;
    this.log(w, { type: "spend", coins: n, reason: String(reason || "") });
    this.save();
    return true;
  }

  /** Gives back bought coins taken by spendBought (for example a cancelled tournament). */
  refundBought(accountId, amount, reason) {
    const n = Math.floor(Number(amount));
    if (!(n > 0)) throw Error("INVALID_AMOUNT");
    const w = this.wallet(accountId);
    w.bought += n;
    this.log(w, { type: "refund", coins: n, reason: String(reason || "") });
    this.save();
  }
}

module.exports = { WalletService, COIN_PACKS, DESIGNS, priceOf, obfuscatedAccountId, walletView };
