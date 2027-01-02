"use strict";
// Email/password accounts and sign-in sessions.
// Passwords are hashed with scrypt (random salt per account); session tokens are
// random 256-bit values and only their SHA-256 hash is stored.
//
// There can be far more accounts than fit in memory, so each is read from the store when it
// is needed and let go of a while after its last use (trim). Two rules follow from that:
// - Whoever changes an account saves it (saveAccounts) before the next `await`.
// - Nobody keeps an account object over an `await`: get() it again afterwards.
const crypto = require("node:crypto");
const { hash } = require("./live_saver");
const { retireDoc } = require("./records");
const { factsOf, rankOf, byId, whoHas, eachItem, createRanks } = require("./account_index");

const DAY_MS = 24 * 60 * 60_000;
const SESSION_TTL_MS = 30 * DAY_MS;
/** Accounts nobody used for one to two rounds are let go of; more than this many end a round at once. */
const ROUND_MS = 60_000;
const ROUND_MAX = 3_000;
/** Sign-ins looked at each round, to remove those that ran out. */
const SWEEP = 200;
const SCRYPT = { N: 16384, r: 8, p: 1, keylen: 64 };
// PBKDF2 through WebCrypto, for platforms where scrypt is too slow (Cloudflare Workers).
const PBKDF2_ITERATIONS = 100_000;
const EMAIL_RE = /^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,63}$/;

function normalizeEmail(value) {
  return String(value || "").trim().toLowerCase();
}
function validateEmail(email) {
  if (email.length > 254 || !EMAIL_RE.test(email)) throw Error("INVALID_EMAIL");
}
function validatePassword(password) {
  if (typeof password !== "string" || password.length < 8) throw Error("WEAK_PASSWORD");
  if (password.length > 128) throw Error("PASSWORD_TOO_LONG");
}
function scrypt(password, salt) {
  return new Promise((resolve, reject) => {
    crypto.scrypt(password, salt, SCRYPT.keylen, { N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p }, (err, key) => err ? reject(err) : resolve(key));
  });
}
async function pbkdf2(password, salt, iterations) {
  const subtle = globalThis.crypto.subtle;
  const base = await subtle.importKey("raw", new TextEncoder().encode(password), "PBKDF2", false, ["deriveBits"]);
  const bits = await subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations }, base, 256);
  return Buffer.from(bits);
}
/** Hashes with scrypt (default) or PBKDF2-SHA256 ("pbkdf2"). Either format verifies anywhere. */
async function hashPassword(password, method = "scrypt") {
  const salt = crypto.randomBytes(16);
  if (method === "pbkdf2") {
    const key = await pbkdf2(password, salt, PBKDF2_ITERATIONS);
    return ["pbkdf2", PBKDF2_ITERATIONS, salt.toString("base64"), key.toString("base64")].join("$");
  }
  const key = await scrypt(password, salt);
  return ["scrypt", SCRYPT.N, salt.toString("base64"), key.toString("base64")].join("$");
}
async function verifyPassword(password, stored) {
  const parts = String(stored || "").split("$");
  if (parts.length !== 4 || !["scrypt", "pbkdf2"].includes(parts[0])) return false;
  const expected = Buffer.from(parts[3], "base64");
  const salt = Buffer.from(parts[2], "base64");
  const iterations = Number(parts[1]);
  if (parts[0] === "pbkdf2" && !(iterations >= 1000 && iterations <= PBKDF2_ITERATIONS)) return false;
  const key = parts[0] === "pbkdf2" ? await pbkdf2(password, salt, iterations) : await scrypt(password, salt);
  return key.length === expected.length && crypto.timingSafeEqual(key, expected);
}
const sha256 = (value) => crypto.createHash("sha256").update(value).digest("hex");

class AccountService {
  constructor(store, clock = Date.now, options = {}) {
    this.store = store;
    this.clock = clock;
    this.passwordMethod = options.passwordHash || "scrypt";
    // id -> { account, sum (of its saved text), facts, rank }. Used this round, and the round before.
    this.recent = new Map();
    this.before = new Map();
    this.roundAt = clock();
    this.count = null;
    this.ranks = createRanks(store);
    this.sweepFrom = crypto.randomBytes(2).toString("hex");
    // A fixed dummy hash so a login for an unknown email costs the same time.
    this.dummyHash = null;
  }

  /**
   * Once, at the first start after a server that did not keep the "by" and "rank" records: goes
   * through all accounts and sign-ins and writes what is missing. `repair(account)` may change one.
   */
  prepare(repair = () => {}) {
    const { store } = this;
    for (const name of ["accounts", "sessions"]) retireDoc(store, name);
    const put = (kind, id, text) => { if (store.loadItem(kind, id) !== text) store.saveItems(kind, [[id, text]], []); };
    const read = (kind, id, text) => { try { return JSON.parse(text); } catch (_) { console.error("unreadable record:", kind, id); return null; } };
    for (const [id, text] of eachItem(store, "account")) {
      const account = read("account", id, text);
      if (!account) continue;
      repair(account);
      put("account", id, JSON.stringify(account));
      for (const fact of factsOf(account)) put("by", byId(fact, id), "");
      const rank = rankOf(account);
      if (rank) put("rank", id, rank);
    }
    for (const [id, text] of eachItem(store, "sign_in")) {
      const session = read("sign_in", id, text);
      if (session) put("by", byId("signed_in:" + session.account_id, id), "");
    }
    // What an older server deleted or changed.
    for (const [id] of eachItem(store, "rank")) {
      const text = store.loadItem("account", id), account = text && read("account", id, text);
      if (!account || !rankOf(account)) store.saveItems("rank", [], [id]);
    }
    for (const [id] of eachItem(store, "by")) {
      const who = id.slice(33), text = store.loadItem("account", who), signIn = text ? null : store.loadItem("sign_in", who);
      const value = text || signIn ? read("record", who, text || signIn) : null;
      const facts = !value ? [] : text ? factsOf(value) : ["signed_in:" + value.account_id];
      if (![...facts].some((fact) => byId(fact, who) === id)) store.saveItems("by", [], [id]);
    }
  }

  /** The account, read from the store when it is not in memory. */
  get(id) {
    if (typeof id !== "string" || !id || id.length > 64) return null;
    let entry = this.recent.get(id);
    if (entry) return entry.account;
    entry = this.before.get(id);
    if (entry) this.before.delete(id);
    else {
      const text = this.store.loadItem("account", id);
      if (text === null) return null;
      let account;
      try { account = JSON.parse(text); } catch (_) { console.error("unreadable record: account", id); return null; }
      entry = { account, sum: hash(text), facts: factsOf(account), rank: rankOf(account) };
    }
    this.recent.set(id, entry);
    return entry.account;
  }
  has(id) { return typeof id === "string" && (this.recent.has(id) || this.before.has(id) || !!this.get(id)); }
  inMemory() { return this.recent.size + this.before.size; }
  total() { return (this.count ??= this.store.countItems("account")); }

  /** Writes these accounts if they changed; without any named, everyone in memory. */
  saveAccounts(...ids) {
    for (const id of new Set(ids.length ? ids : [...this.before.keys(), ...this.recent.keys()])) this.write(id);
  }
  write(id) {
    const entry = this.recent.get(id) || this.before.get(id);
    if (!entry) return;
    const text = JSON.stringify(entry.account), sum = hash(text);
    if (sum === entry.sum) return;
    const facts = factsOf(entry.account), rank = rankOf(entry.account);
    const now = [...facts].filter((f) => !entry.facts.has(f)), gone = [...entry.facts].filter((f) => !facts.has(f));
    // New ways to find it first: one that leads nowhere does no harm, a missing one would.
    if (now.length) this.store.saveItems("by", now.map((f) => [byId(f, id), ""]), []);
    this.store.saveItems("account", [[id, text]], []);
    if (gone.length) this.store.saveItems("by", [], gone.map((f) => byId(f, id)));
    if (rank !== entry.rank) {
      this.store.saveItems("rank", rank ? [[id, rank]] : [], rank ? [] : [id]);
      this.ranks.set(id, rank);
    }
    Object.assign(entry, { sum, facts, rank });
  }
  add(account) {
    this.recent.set(account.id, { account, sum: null, facts: new Set(), rank: null });
    if (this.count !== null) this.count++;
    this.saveAccounts(account.id);
    return account;
  }
  /**
   * Changes many accounts one after the other: `change(account)`. Those that were not in
   * memory before are let go of at once, so a whole league fits.
   */
  changeEach(ids, change) {
    for (const id of ids) {
      const here = this.recent.has(id) || this.before.has(id), account = this.get(id);
      if (!account) continue;
      change(account);
      this.write(id);
      if (!here) this.recent.delete(id);
    }
  }
  /**
   * Once a second, between requests. Lets go of accounts not used lately, after writing what was
   * not saved yet (nothing should be), and removes sign-ins that ran out.
   */
  trim() {
    const now = this.clock();
    if (now - this.roundAt < ROUND_MS && this.recent.size < ROUND_MAX) return;
    for (const id of this.before.keys()) this.write(id);
    this.before = this.recent;
    this.recent = new Map();
    if (now - this.roundAt < ROUND_MS) return;
    this.roundAt = now;
    this.sweep();
  }

  // --- sign-ins ------------------------------------------------------------------
  signIn(tokenHash) {
    try { return JSON.parse(this.store.loadItem("sign_in", tokenHash)); } catch (_) { return null; }
  }
  /** Ends these sign-ins, by the hash of their token. */
  dropSessions(accountId, hashes) {
    if (!hashes.length) return;
    this.store.saveItems("sign_in", [], hashes);
    this.store.saveItems("by", [], hashes.map((h) => byId("signed_in:" + accountId, h)));
  }
  dropAllSessions(accountId) { this.dropSessions(accountId, whoHas(this.store, "signed_in:" + accountId)); }
  /** Goes round all sign-ins, a few at a time. What is stored can be a day behind. */
  sweep() {
    const page = this.store.itemsAfter("sign_in", this.sweepFrom, SWEEP), now = this.clock();
    this.sweepFrom = page.length < SWEEP ? "" : page[page.length - 1][0];
    for (const [id] of page) {
      const session = this.signIn(id);
      if (session && now - session.last_used_at > SESSION_TTL_MS + DAY_MS) this.dropSessions(session.account_id, [id]);
    }
  }

  // --- finding one -----------------------------------------------------------------
  /** The accounts a fact is true for (see factsOf), the oldest first. */
  find(fact) {
    return whoHas(this.store, fact).map((id) => this.get(id)).filter((a) => a && factsOf(a).has(fact))
      .sort((a, b) => String(a.created_at || "").localeCompare(String(b.created_at || "")));
  }
  findByEmail(email) { return email ? this.find("email:" + email)[0] || null : null; }
  findByFirebase(uid) { return this.find("firebase:" + uid)[0] || null; }
  /** Everybody who has this player as a friend, asked them, was asked by them or blocked them. */
  whoKnows(accountId) { return this.find("knows:" + accountId); }
  withPhone(token) { return this.find("phone:" + token); }
  async register(emailInput, password, displayName) {
    const email = normalizeEmail(emailInput);
    validateEmail(email);
    validatePassword(password);
    if (this.findByEmail(email)) throw Error("EMAIL_IN_USE");
    const passwordHash = await hashPassword(password, this.passwordMethod);
    // Re-check after the async hash in case of a concurrent registration.
    if (this.findByEmail(email)) throw Error("EMAIL_IN_USE");
    return this.add({
      id: crypto.randomUUID(), email, password_hash: passwordHash, display_name: displayName,
      created_at: new Date(this.clock()).toISOString(),
      stats: { games_played: 0, wins: 0, tournaments_played: 0, tournament_wins: 0, coins_won: 0 },
    });
  }

  async login(emailInput, password) {
    const email = normalizeEmail(emailInput);
    const account = this.findByEmail(email);
    if (!this.dummyHash) this.dummyHash = await hashPassword(crypto.randomBytes(12).toString("hex"), this.passwordMethod);
    const ok = await verifyPassword(String(password || ""), account && account.password_hash ? account.password_hash : this.dummyHash);
    if (!account || !account.password_hash || !ok) throw Error("INVALID_CREDENTIALS");
    const still = this.get(account.id); // it may have been deleted or changed meanwhile
    if (!still || still.password_hash !== account.password_hash) throw Error("INVALID_CREDENTIALS");
    return still;
  }

  /**
   * One step for email players: signs in when the email has an account, otherwise
   * creates one. Returns { account, created }.
   */
  async continueWithEmail(emailInput, password, displayName) {
    const email = normalizeEmail(emailInput);
    validateEmail(email);
    const existing = this.findByEmail(email);
    if (existing && !existing.password_hash) throw Error("EMAIL_USES_SOCIAL");
    if (existing) return { account: await this.login(email, password), created: false };
    return { account: await this.register(email, password, displayName), created: true };
  }

  /**
   * Resolves verified Firebase claims to an account.
   * - A known Firebase user signs in to its account.
   * - With `linkAccountId` (a signed-in player asked to link), the Firebase user is attached to that account.
   * - Otherwise a new account is created. A verified email that already belongs to another account is
   *   refused: the owner must sign in with their password and link explicitly. Unverified emails are
   *   never stored, so they can neither collide with nor take over an account.
   */
  signInWithFirebase(claims, provider, linkAccountId = null) {
    const uid = String(claims.sub);
    const known = this.findByFirebase(uid);
    const remember = (account) => {
      account.social_providers = [...new Set([...(account.social_providers || []), provider])];
    };
    if (linkAccountId) {
      const target = this.get(linkAccountId);
      if (!target) throw Error("ACCOUNT_NOT_FOUND");
      if (known && known.id !== target.id) throw Error("SOCIAL_ALREADY_LINKED");
      if (target.firebase_uid && target.firebase_uid !== uid) throw Error("SOCIAL_ALREADY_LINKED");
      target.firebase_uid = uid;
      remember(target);
      this.saveAccounts(target.id);
      return { account: target, created: false, linked: true };
    }
    if (known) {
      remember(known);
      this.saveAccounts(known.id);
      return { account: known, created: false, linked: false };
    }
    const verifiedEmail = claims.email_verified === true && typeof claims.email === "string" ? normalizeEmail(claims.email) : null;
    if (verifiedEmail && this.findByEmail(verifiedEmail)) throw Error("SOCIAL_EMAIL_EXISTS");
    const fallback = verifiedEmail ? verifiedEmail.split("@")[0] : "Player";
    const name = String(claims.name || fallback).replace(/[\x00-\x1f\x7f]/g, "").trim().slice(0, 18) || "Player";
    const account = this.add({
      id: crypto.randomUUID(), email: verifiedEmail, password_hash: null, firebase_uid: uid, social_providers: [provider],
      display_name: name, created_at: new Date(this.clock()).toISOString(),
      stats: { games_played: 0, wins: 0, tournaments_played: 0, tournament_wins: 0, coins_won: 0 },
    });
    return { account, created: true, linked: false };
  }

  unlinkFirebase(accountId) {
    const account = this.get(accountId);
    if (!account || !account.firebase_uid) throw Error("SOCIAL_NOT_LINKED");
    // Never leave an account with no way to sign in.
    if (!account.password_hash || !account.email) throw Error("SET_PASSWORD_FIRST");
    delete account.firebase_uid;
    account.social_providers = [];
    this.saveAccounts(accountId);
  }

  async changePassword(accountId, oldPassword, newPassword) {
    const old = (this.get(accountId) || {}).password_hash;
    if (!this.get(accountId)) throw Error("ACCOUNT_NOT_FOUND");
    validatePassword(newPassword);
    // Accounts created with Google have no password yet; they may set one while signed in.
    if (old && !(await verifyPassword(String(oldPassword || ""), old))) throw Error("INVALID_CREDENTIALS");
    const passwordHash = await hashPassword(newPassword, this.passwordMethod);
    const account = this.get(accountId);
    if (!account) throw Error("ACCOUNT_NOT_FOUND");
    account.password_hash = passwordHash;
    // Sign out every other device.
    this.dropAllSessions(accountId);
    this.saveAccounts(accountId);
  }

  /** True when `password` is this account's password. */
  async checkPassword(accountId, password) {
    const account = this.get(accountId);
    return !!account && !!account.password_hash && verifyPassword(String(password || ""), account.password_hash);
  }

  /** Removes the account and signs it out everywhere. The game server removes what it keeps elsewhere. */
  remove(accountId) {
    const account = this.get(accountId);
    if (!account) return;
    const entry = this.recent.get(accountId);
    this.recent.delete(accountId);
    this.dropAllSessions(accountId);
    // First off the leaderboards, which count on everyone there having an account.
    this.store.saveItems("rank", [], [accountId]);
    this.store.saveItems("account", [], [accountId]);
    this.store.saveItems("by", [], [...new Set([...entry.facts, ...factsOf(account)])].map((f) => byId(f, accountId)));
    this.ranks.set(accountId, null);
    if (this.count !== null) this.count--;
  }

  createSession(accountId) {
    const token = crypto.randomBytes(32).toString("hex"), now = this.clock(), tokenHash = sha256(token);
    this.store.saveItems("by", [[byId("signed_in:" + accountId, tokenHash), ""]], []);
    this.store.saveItems("sign_in", [[tokenHash, JSON.stringify({ account_id: accountId, created_at: now, last_used_at: now })]], []);
    return token;
  }

  resolveSession(token) {
    if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token)) return null;
    const tokenHash = sha256(token), session = this.signIn(tokenHash);
    if (!session) return null;
    const now = this.clock();
    if (now - session.last_used_at > SESSION_TTL_MS) {
      this.dropSessions(session.account_id, [tokenHash]);
      return null;
    }
    // Kept about once a day, so someone who plays every week stays signed in.
    if (now - (session.kept_at || session.created_at || 0) > DAY_MS) {
      this.store.saveItems("sign_in", [[tokenHash, JSON.stringify({ ...session, last_used_at: now, kept_at: now })]], []);
    }
    return this.get(session.account_id);
  }

  revokeSession(token) {
    if (typeof token !== "string") return;
    const tokenHash = sha256(token), session = this.signIn(tokenHash);
    if (session) this.dropSessions(session.account_id, [tokenHash]);
  }

  setDisplayName(accountId, name) {
    const account = this.get(accountId);
    if (!account) return;
    account.display_name = name;
    this.saveAccounts(accountId);
  }

  addStats(accountId, delta) {
    const account = this.get(accountId);
    if (!account) return;
    for (const [key, value] of Object.entries(delta)) account.stats[key] = (account.stats[key] || 0) + value;
  }

  /** Only what the signed-in player may see about themselves. */
  static privateView(account) {
    if (!account) return null;
    return {
      account_id: account.id, email: account.email, display_name: account.display_name, created_at: account.created_at,
      stats: { ...account.stats },
      providers: { password: !!account.password_hash, linked: !!account.firebase_uid, social: account.firebase_uid ? [...(account.social_providers || [])] : [] },
    };
  }
}

module.exports = { AccountService, normalizeEmail, hashPassword, verifyPassword };
