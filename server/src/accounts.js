"use strict";
// Email/password accounts and sign-in sessions.
// Passwords are hashed with scrypt (random salt per account); session tokens are
// random 256-bit values and only their SHA-256 hash is stored.
const crypto = require("node:crypto");
const { buildLeaderboard } = require("./coins");
const { createRecords } = require("./records");

const DAY_MS = 24 * 60 * 60_000;
const SESSION_TTL_MS = 30 * DAY_MS;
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
    this.records = createRecords({ store, name: "accounts", clock, backups: options.backups });
    this.signIns = createRecords({ store, name: "sessions", clock, backups: options.backups });
    this.byId = new Map(this.records.load());
    this.accounts = [...this.byId.values()].sort((a, b) => String(a.created_at || "").localeCompare(String(b.created_at || "")));
    this.sessions = Object.fromEntries(this.signIns.load());
    // A fixed dummy hash so a login for an unknown email costs the same time.
    this.dummyHash = null;
  }

  /** Writes these accounts, or without any named every one that changed. */
  saveAccounts(...ids) {
    if (!ids.length) { this.records.sync(this.byId); return; }
    for (const id of new Set(ids)) if (this.byId.has(id)) this.records.put(id, this.byId.get(id));
  }
  saveSessions() { this.signIns.sync(this.sessionMap()); }
  /** Ends these sign-ins, by the hash of their token. */
  dropSessions(hashes) {
    for (const hash of hashes) delete this.sessions[hash];
    this.signIns.drop(hashes);
  }
  sessionsWhere(test) { return Object.entries(this.sessions).filter(([, s]) => test(s)).map(([hash]) => hash); }
  sessionMap() { return new Map(Object.entries(this.sessions)); }
  /** The whole lists in one piece: once a day, or `now` when something was deleted for good. */
  backup(now = false) {
    if (now || this.records.backupDue()) this.records.backup(this.byId);
    if (now || this.signIns.backupDue()) this.signIns.backup(this.sessionMap());
  }

  get(id) { return this.byId.get(id) || null; }
  findByEmail(email) { return email ? this.accounts.find((a) => a.email === email) || null : null; }
  async register(emailInput, password, displayName) {
    const email = normalizeEmail(emailInput);
    validateEmail(email);
    validatePassword(password);
    if (this.findByEmail(email)) throw Error("EMAIL_IN_USE");
    const passwordHash = await hashPassword(password, this.passwordMethod);
    // Re-check after the async hash in case of a concurrent registration.
    if (this.findByEmail(email)) throw Error("EMAIL_IN_USE");
    const account = {
      id: crypto.randomUUID(), email, password_hash: passwordHash, display_name: displayName,
      created_at: new Date(this.clock()).toISOString(),
      stats: { games_played: 0, wins: 0, tournaments_played: 0, tournament_wins: 0, coins_won: 0 },
    };
    this.accounts.push(account);
    this.byId.set(account.id, account);
    this.saveAccounts(account.id);
    return account;
  }

  async login(emailInput, password) {
    const email = normalizeEmail(emailInput);
    const account = this.findByEmail(email);
    if (!this.dummyHash) this.dummyHash = await hashPassword(crypto.randomBytes(12).toString("hex"), this.passwordMethod);
    const ok = await verifyPassword(String(password || ""), account && account.password_hash ? account.password_hash : this.dummyHash);
    if (!account || !account.password_hash || !ok) throw Error("INVALID_CREDENTIALS");
    return account;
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

  findByFirebase(uid) { return this.accounts.find((a) => a.firebase_uid === uid) || null; }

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
    const account = {
      id: crypto.randomUUID(), email: verifiedEmail, password_hash: null, firebase_uid: uid, social_providers: [provider],
      display_name: name, created_at: new Date(this.clock()).toISOString(),
      stats: { games_played: 0, wins: 0, tournaments_played: 0, tournament_wins: 0, coins_won: 0 },
    };
    this.accounts.push(account);
    this.byId.set(account.id, account);
    this.saveAccounts(account.id);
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
    const account = this.get(accountId);
    if (!account) throw Error("ACCOUNT_NOT_FOUND");
    validatePassword(newPassword);
    // Accounts created with Google have no password yet; they may set one while signed in.
    if (account.password_hash && !(await verifyPassword(String(oldPassword || ""), account.password_hash))) throw Error("INVALID_CREDENTIALS");
    account.password_hash = await hashPassword(newPassword, this.passwordMethod);
    // Sign out every other device.
    this.dropSessions(this.sessionsWhere((s) => s.account_id === accountId));
    this.saveAccounts(accountId);
  }

  /** True when `password` is this account's password. */
  async checkPassword(accountId, password) {
    const account = this.get(accountId);
    return !!account && !!account.password_hash && verifyPassword(String(password || ""), account.password_hash);
  }

  /** Removes the account and signs it out everywhere. The game server removes what it keeps elsewhere. */
  remove(accountId) {
    this.accounts = this.accounts.filter((a) => a.id !== accountId);
    this.byId.delete(accountId);
    this.dropSessions(this.sessionsWhere((s) => s.account_id === accountId));
    this.saveAccounts();
  }

  createSession(accountId) {
    const token = crypto.randomBytes(32).toString("hex");
    const now = this.clock();
    const hash = sha256(token);
    this.sessions[hash] = { account_id: accountId, created_at: now, last_used_at: now };
    this.signIns.put(hash, this.sessions[hash]);
    this.pruneSessions();
    return token;
  }

  resolveSession(token) {
    if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token)) return null;
    const session = this.sessions[sha256(token)];
    if (!session) return null;
    const now = this.clock();
    if (now - session.last_used_at > SESSION_TTL_MS) {
      this.dropSessions([sha256(token)]);
      return null;
    }
    // Kept about once a day, so someone who plays every week stays signed in.
    const keep = now - (session.kept_at || session.created_at || 0) > DAY_MS;
    session.last_used_at = now;
    if (keep) { session.kept_at = now; this.signIns.put(sha256(token), session); }
    return this.get(session.account_id);
  }

  revokeSession(token) {
    if (typeof token !== "string") return;
    const hash = sha256(token);
    if (this.sessions[hash]) this.dropSessions([hash]);
  }

  pruneSessions() {
    const now = this.clock();
    this.dropSessions(this.sessionsWhere((s) => now - s.last_used_at > SESSION_TTL_MS));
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

  /** Top players by coins won online (see coins.js). */
  leaderboard(limit = 20) {
    return buildLeaderboard(this.accounts, null, limit).entries;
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
