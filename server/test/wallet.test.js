"use strict";
// The coin shop: designs bought with earned and bought coins, and Google Play coin packs.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const { WalletService, COIN_PACKS, DESIGNS, obfuscatedAccountId } = require("../src/wallet");
const { createPlayVerifier } = require("../src/play_billing");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  lastError() { return this.last("ERROR"); }
}

/** A stand-in for Google Play: tokens it knows, with their purchase details. */
function fakeVerifier() {
  const calls = [];
  const known = {};
  return {
    calls, known,
    async verify(productId, token) {
      calls.push([productId, token]);
      const p = known[token];
      if (!p || p.product_id !== productId) return { ok: false, reason: "PURCHASE_NOT_FOUND" };
      if (p.state === "pending") return { ok: false, reason: "PURCHASE_PENDING" };
      return { ok: true, order_id: "GPA.1", test: false, account_ref: p.account_ref || null };
    },
  };
}
const verifier_known = (verifier, token, details) => { verifier.known[token] = details; };

function setup(extra = {}) {
  const store = extra.store || new MemoryStore();
  const game = createGameServer({ store, clock: () => 1_000_000, rateLimits: false, presenceDelayMs: 0, autoTournaments: false, ...extra });
  const client = async (name) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, "127.0.0.1");
    const c = { ws, send: (msg) => conn.message(JSON.stringify(msg)) };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  const signedIn = async (name) => {
    const c = await client(name);
    await c.send({ type: "REGISTER", email: name.toLowerCase() + "@example.com", password: "password123", display_name: name });
    c.accountId = c.ws.last("AUTH_OK").account.account_id;
    return c;
  };
  return { game, store, client, signedIn };
}

test("designs are paid with earned coins first, then bought coins", () => {
  const w = new WalletService(new MemoryStore());
  w.creditPurchase("a", { productId: "coins_500", purchaseToken: "token-aaaaaaaaaaaa" });
  const out = w.buyDesign("a", "token", "astronaut", 1000); // 1200: 1000 earned + 200 bought
  assert.equal(out.earned_spent, 1000);
  assert.equal(out.bought_spent, 200);
  assert.equal(out.wallet.bought, 300);
  assert.deepEqual(out.wallet.owned.token, ["classic", "astronaut"]);
  assert.equal(out.wallet.equipped.token, "astronaut");
  assert.throws(() => w.buyDesign("a", "token", "astronaut", 5000), /ALREADY_OWNED/);
  assert.throws(() => w.buyDesign("a", "dice", "midnight", 0), /NOT_ENOUGH_COINS/);
  assert.throws(() => w.buyDesign("a", "token", "rocket", 9999), /UNKNOWN_DESIGN/);
  assert.equal(w.view("a").bought, 300, "a refused buy takes nothing");
});

test("bought and earned coins are counted apart and a purchase token counts once", () => {
  const w = new WalletService(new MemoryStore());
  const first = w.creditPurchase("a", { productId: "coins_1200", purchaseToken: "token-bbbbbbbbbbbb", orderId: "GPA.9" });
  assert.equal(first.coins, 1200);
  const again = w.creditPurchase("a", { productId: "coins_1200", purchaseToken: "token-bbbbbbbbbbbb" });
  assert.equal(again.duplicate, true);
  assert.equal(again.wallet.bought, 1200);
  assert.throws(() => w.creditPurchase("b", { productId: "coins_1200", purchaseToken: "token-bbbbbbbbbbbb" }), /PURCHASE_ALREADY_USED/);
  assert.throws(() => w.creditPurchase("a", { productId: "coins_99999", purchaseToken: "token-cccccccccccc" }), /UNKNOWN_PRODUCT/);
  // Bought coins can pay for things in the game, such as a tournament entry, and be refunded.
  assert.equal(w.spendBought("a", 2000, "entry"), false);
  assert.equal(w.spendBought("a", 200, "entry"), true);
  w.refundBought("a", 200, "cancelled");
  assert.equal(w.view("a").bought, 1200);
  // Nothing moves coins between players or pays them out.
  assert.equal(typeof w.transfer, "undefined");
  assert.equal(typeof w.cashOut, "undefined");
});

test("wallet prices match the app's shop", () => {
  const fs = require("node:fs");
  const path = require("node:path");
  const rewards = fs.readFileSync(path.join(__dirname, "..", "..", "scripts", "core", "rewards.gd"), "utf8");
  for (const [kind, constName] of [["dice", "DICE_STYLES"], ["token", "TOKENS"], ["board", "BOARD_THEMES"]]) {
    const block = rewards.slice(rewards.indexOf("const " + constName));
    const section = block.slice(0, block.indexOf("]\n"));
    const found = {};
    for (const m of section.matchAll(/"id": "([a-z_]+)"[^}]*"price": (\d+)/g)) found[m[1]] = Number(m[2]);
    assert.deepEqual(found, { ...DESIGNS[kind] }, kind + " prices");
  }
  const packs = {};
  const packBlock = rewards.slice(rewards.indexOf("const COIN_PACKS"));
  for (const m of packBlock.slice(0, packBlock.indexOf("]\n")).matchAll(/"product_id": "([a-z_0-9]+)", "coins": (\d+)/g)) packs[m[1]] = Number(m[2]);
  assert.deepEqual(packs, { ...COIN_PACKS });
});

test("old device designs are added to the account once", () => {
  const w = new WalletService(new MemoryStore());
  const v = w.importOwned("a", { dice: ["classic", "gold", "fake"], token: [] }, { dice: "gold" });
  assert.deepEqual(v.owned.dice, ["classic", "gold"]);
  assert.equal(v.equipped.dice, "gold");
  assert.deepEqual(w.importOwned("a", { dice: ["gold"] }, {}).owned.dice, ["classic", "gold"]);
});

test("guests are asked to sign in before using the shop", async () => {
  const { client } = setup();
  const c = await client("Guest");
  await c.send({ type: "WALLET" });
  assert.equal(c.ws.lastError().reason, "SIGN_IN_TO_SHOP");
  await c.send({ type: "COIN_PURCHASE", product_id: "coins_500", purchase_token: "t".repeat(40) });
  assert.equal(c.ws.lastError().reason, "SIGN_IN_TO_SHOP");
});

test("buying and using designs through the server, shown to the room", async () => {
  const { signedIn, store } = setup();
  const ana = await signedIn("Ana");
  await ana.send({ type: "WALLET" });
  const wallet = ana.ws.last("WALLET");
  assert.equal(wallet.wallet.bought, 0);
  assert.equal(wallet.purchases_enabled, false);
  assert.equal(wallet.play_account_ref, obfuscatedAccountId(ana.accountId));
  await ana.send({ type: "SHOP_BUY", kind: "dice", design_id: "gold", earned: 600 });
  const bought = ana.ws.last("SHOP_BOUGHT");
  assert.equal(bought.earned_spent, 500);
  assert.equal(bought.bought_spent, 0);
  await ana.send({ type: "SHOP_BUY", kind: "token", design_id: "panda", earned: 100 });
  assert.equal(ana.ws.lastError().reason, "NOT_ENOUGH_COINS");
  await ana.send({ type: "SHOP_EQUIP", kind: "dice", design_id: "classic" });
  assert.equal(ana.ws.last("WALLET").wallet.equipped.dice, "classic");
  await ana.send({ type: "SHOP_EQUIP", kind: "token", design_id: "robot" });
  assert.equal(ana.ws.lastError().reason, "NOT_OWNED");
  // Saved with the account.
  assert.deepEqual(store.load("wallets")[ana.accountId].owned.dice, ["classic", "gold"]);
  // Others in a room see the designs in use.
  await ana.send({ type: "SHOP_EQUIP", kind: "dice", design_id: "gold" });
  await ana.send({ type: "CREATE_ROOM", player_count: 2 });
  const me = ana.ws.last("ROOM_CREATED").room.players.find(Boolean);
  assert.equal(me.dice_style, "gold");
});

test("a Google Play coin pack is checked, credited once, and only for its own account", async () => {
  const verifier = fakeVerifier();
  const { signedIn } = setup({ playVerifier: verifier });
  const ana = await signedIn("Ana");
  const bo = await signedIn("Bo");
  const token = "purchase-token-" + "x".repeat(30);
  verifier_known(verifier, token, { product_id: "coins_2500", account_ref: obfuscatedAccountId(ana.accountId) });

  await ana.send({ type: "COIN_PURCHASE", product_id: "coins_2500", purchase_token: token });
  let done = ana.ws.last("COIN_PURCHASE_DONE");
  assert.equal(done.coins, 2500);
  assert.equal(done.wallet.bought, 2500);
  // The app sends it again (lost reply): nothing more is added, and it may consume it.
  await ana.send({ type: "COIN_PURCHASE", product_id: "coins_2500", purchase_token: token });
  done = ana.ws.last("COIN_PURCHASE_DONE");
  assert.equal(done.duplicate, true);
  assert.equal(done.wallet.bought, 2500);
  assert.equal(verifier.calls.length, 1, "Google is asked once");
  // Someone else cannot claim the same purchase.
  await bo.send({ type: "COIN_PURCHASE", product_id: "coins_2500", purchase_token: token });
  assert.equal(bo.ws.lastError().reason, "PURCHASE_ALREADY_USED");

  // A purchase made for another account is refused.
  const other = "purchase-token-" + "y".repeat(30);
  verifier_known(verifier, other, { product_id: "coins_500", account_ref: obfuscatedAccountId(ana.accountId) });
  await bo.send({ type: "COIN_PURCHASE", product_id: "coins_500", purchase_token: other });
  assert.equal(bo.ws.lastError().reason, "PURCHASE_WRONG_ACCOUNT");
  // Unknown tokens, pending payments and unknown products add nothing.
  await bo.send({ type: "COIN_PURCHASE", product_id: "coins_500", purchase_token: "z".repeat(40) });
  assert.equal(bo.ws.lastError().reason, "PURCHASE_NOT_FOUND");
  const pending = "purchase-token-" + "p".repeat(30);
  verifier_known(verifier, pending, { product_id: "coins_500", state: "pending" });
  await bo.send({ type: "COIN_PURCHASE", product_id: "coins_500", purchase_token: pending });
  const err = bo.ws.lastError();
  assert.equal(err.reason, "PURCHASE_PENDING");
  assert.equal(err.purchase_token, pending, "the app can tell which purchase is waiting");
  await bo.send({ type: "COIN_PURCHASE", product_id: "coins_free", purchase_token: "q".repeat(40) });
  assert.equal(bo.ws.lastError().reason, "UNKNOWN_PRODUCT");
  await bo.send({ type: "WALLET" });
  assert.equal(bo.ws.last("WALLET").wallet.bought, 0);

  // Bought coins pay for designs once earned coins run out.
  await ana.send({ type: "SHOP_BUY", kind: "token", design_id: "panda", earned: 0 });
  assert.equal(ana.ws.last("SHOP_BOUGHT").bought_spent, 1500);
  await ana.send({ type: "WALLET" });
  assert.equal(ana.ws.last("WALLET").wallet.bought, 1000);
});

test("without a Google Play key, coin packs are not on sale", async () => {
  const { signedIn } = setup();
  const ana = await signedIn("Ana");
  await ana.send({ type: "COIN_PURCHASE", product_id: "coins_500", purchase_token: "t".repeat(40) });
  assert.equal(ana.ws.lastError().reason, "PURCHASES_NOT_SET_UP");
});

test("the Google Play check signs in with the service account and reads the purchase", async () => {
  const { privateKey, publicKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  const requests = [];
  const purchases = {
    good: { purchaseState: 0, orderId: "GPA.123", obfuscatedExternalAccountId: "ref-1" },
    test: { purchaseState: 0, orderId: "GPA.T", purchaseType: 0 },
    pending: { purchaseState: 2 },
    cancelled: { purchaseState: 1 },
  };
  const fetchImpl = async (url, init = {}) => {
    requests.push({ url, init });
    if (url === "https://oauth2.googleapis.com/token") {
      const assertion = new URLSearchParams(init.body).get("assertion");
      const [h, c, sig] = assertion.split(".");
      const ok = crypto.verify("RSA-SHA256", Buffer.from(h + "." + c), publicKey, Buffer.from(sig, "base64url"));
      assert.ok(ok, "the sign-in request is signed with the service account key");
      const claims = JSON.parse(Buffer.from(c, "base64url").toString());
      assert.equal(claims.iss, "shop@example.iam.gserviceaccount.com");
      assert.equal(claims.scope, "https://www.googleapis.com/auth/androidpublisher");
      return { ok: true, status: 200, json: async () => ({ access_token: "at-1", expires_in: 3600 }) };
    }
    assert.match(url, /^https:\/\/androidpublisher\.googleapis\.com\/androidpublisher\/v3\/applications\/com\.rsludo\.game\/purchases\/products\/coins_500\/tokens\//);
    assert.equal(init.headers.authorization, "Bearer at-1");
    const token = decodeURIComponent(url.split("/tokens/")[1]);
    if (!purchases[token]) return { ok: false, status: 404, json: async () => ({}) };
    return { ok: true, status: 200, json: async () => purchases[token] };
  };
  const verifier = createPlayVerifier({
    serviceAccount: JSON.stringify({ client_email: "shop@example.iam.gserviceaccount.com", private_key: pem }),
    packageName: "com.rsludo.game", fetchImpl,
  });
  assert.deepEqual(await verifier.verify("coins_500", "good"), { ok: true, order_id: "GPA.123", test: false, account_ref: "ref-1" });
  assert.equal((await verifier.verify("coins_500", "test")).test, true);
  assert.deepEqual(await verifier.verify("coins_500", "pending"), { ok: false, reason: "PURCHASE_PENDING" });
  assert.deepEqual(await verifier.verify("coins_500", "cancelled"), { ok: false, reason: "PURCHASE_NOT_COMPLETED" });
  assert.deepEqual(await verifier.verify("coins_500", "missing"), { ok: false, reason: "PURCHASE_NOT_FOUND" });
  assert.equal(requests.filter((r) => r.url.includes("oauth2")).length, 1, "the Google sign-in is reused");
  assert.equal(createPlayVerifier({ serviceAccount: "", packageName: "x" }), null);
  assert.equal(createPlayVerifier({ serviceAccount: "not json", packageName: "x" }), null);
});
