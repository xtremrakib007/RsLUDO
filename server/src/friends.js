"use strict";
// Friends, blocking and reports.
//
// Friends, requests and blocks are kept on the accounts themselves (as account ids,
// so names are always current). Guests have no account: they can block and report,
// and their blocks last as long as their session. Reports are kept for the admin for
// a limited time together with what the reported player wrote in that match.
const crypto = require("node:crypto");
const { cleanText } = require("./chat");

const MAX_FRIENDS = 200;
const MAX_REQUESTS = 50;
const MAX_BLOCKED = 500;
const MAX_RECENT = 15;
/** Who counts as "played with lately" in the online list and for invites. */
const RECENT_PEOPLE = 30;
const RECENT_MATCHES = 5000;
const MAX_REPORTS = 500;
const DAY_MS = 24 * 60 * 60_000;
const REPORT_KEEP_MS = 90 * DAY_MS;
const REPORT_MESSAGES = 10;
const REASONS = ["chat", "voice", "name", "cheating", "other"];
/** What the admin can do with a report. Muting stops text, reactions and voice, not playing. */
const ACTIONS = { dismiss: {}, mute_1: { days: 1 }, mute_7: { days: 7 }, mute_30: { days: 30 }, unmute: {}, reset_name: {} };

/**
 * `hooks`: { store, clock, players, rooms, accounts, history(), chatHistory(room, playerId), send, sendTo,
 *   sessionForAccount, playerStatus, isAdmin, schedulePresence, persistLive, tellMatches() (blocks, names or a chat pause changed), roomChanged(room), reachable(account) }.
 */
function createFriends(hooks) {
  const { store, clock, players, rooms, accounts, send, sendTo, sessionForAccount, isAdmin } = hooks;
  let reports = store.load("reports", []) || [];
  let nextPurge = 0;

  const listOf = (account, key) => (account && Array.isArray(account[key]) ? account[key] : []);
  const drop = (account, key, accountId) => {
    if (!listOf(account, key).includes(accountId)) return false;
    account[key] = account[key].filter((x) => x !== accountId);
    return true;
  };
  const accountOf = (session) => (session && session.account_id ? accounts.get(session.account_id) : null);
  function requireAccount(session) {
    const me = accountOf(session);
    if (!me) throw Error("FRIENDS_NEED_ACCOUNT");
    return me;
  }

  // --- who the player means --------------------------------------------------
  /** Recent opponents with an account, latest first. */
  function recentIds(accountId) {
    const out = new Set();
    const rows = hooks.history();
    for (let i = rows.length - 1; i >= 0 && out.size < MAX_RECENT * 2; i--) {
      const ids = (rows[i].players || []).map((p) => p.account_id).filter(Boolean);
      if (ids.includes(accountId)) for (const other of ids) if (other !== accountId) out.add(other);
    }
    return out;
  }
  /**
   * The player in a request: `player_id` for someone online or in the room, or `account_id`
   * for someone this player already knows (a friend, a request, a block, a recent opponent).
   */
  function target(session, msg) {
    if (msg.player_id) {
      const p = players.get(String(msg.player_id));
      if (!p || p.bot) throw Error("PLAYER_NOT_FOUND");
      if (p === session) throw Error("THAT_IS_YOU");
      return { session: p, account: accountOf(p), name: p.name };
    }
    const accountId = String(msg.account_id || "");
    const account = accounts.get(accountId);
    const me = accountOf(session);
    if (!account || !me) throw Error("PLAYER_NOT_FOUND");
    if (account === me) throw Error("THAT_IS_YOU");
    const known = ["friends", "friend_requests", "blocked"].some((key) => listOf(me, key).includes(accountId)) || recentIds(me.id).has(accountId);
    if (!known) throw Error("PLAYER_NOT_FOUND");
    return { session: sessionForAccount(accountId), account, name: account.display_name };
  }

  // --- who may see and invite whom -----------------------------------------------
  let recentIndex = new Map();
  let recentFor = null;
  /** Person -> the people they finished their latest matches with. Rebuilt when a match is added. */
  function recentPeople() {
    const rows = hooks.history();
    if (recentFor && recentFor.rows === rows && recentFor.length === rows.length) return recentIndex;
    recentFor = { rows, length: rows.length };
    recentIndex = new Map();
    for (let i = rows.length - 1; i >= Math.max(0, rows.length - RECENT_MATCHES); i--) {
      const keys = (rows[i].players || []).map((p) => (p.account_id ? "a:" + p.account_id : "p:" + p.player_id));
      for (const mine of keys) {
        if (!recentIndex.has(mine)) recentIndex.set(mine, new Set());
        const seen = recentIndex.get(mine);
        for (const other of keys) if (other !== mine && seen.size < RECENT_PEOPLE) seen.add(other);
      }
    }
    return recentIndex;
  }
  const keysOf = (p) => (p.account_id ? ["a:" + p.account_id, "p:" + p.id] : ["p:" + p.id]);
  /** "friend", "recent" (finished a match together lately) or null for a stranger. */
  function relation(session, other) {
    if (other.account_id && listOf(accountOf(session), "friends").includes(other.account_id)) return "friend";
    const index = recentPeople();
    const theirs = keysOf(other);
    return keysOf(session).some((key) => index.has(key) && theirs.some((x) => index.get(key).has(x))) ? "recent" : null;
  }
  /**
   * Returns session -> [{ player, relation }]: the connected friends and recent players that
   * session may see. Never strangers, nor anyone when one of the two blocked the other.
   */
  function visibleTo(online) {
    const byKey = new Map();
    for (const p of online) for (const key of keysOf(p)) byKey.set(key, p);
    return (session) => {
      const found = new Map();
      const add = (key, kind) => {
        const p = byKey.get(key);
        if (p && p !== session && !found.has(p) && !blockedBetween(session, p)) found.set(p, kind);
      };
      for (const accountId of listOf(accountOf(session), "friends")) add("a:" + accountId, "friend");
      const index = recentPeople();
      for (const mine of keysOf(session)) for (const key of index.get(mine) || []) add(key, "recent");
      return [...found].map(([player, kind]) => ({ player, relation: kind }));
    };
  }

  // --- blocking ----------------------------------------------------------------
  function hasBlocked(a, b) {
    if (!a || !b) return false;
    if ((a.blocked_players || []).some((x) => x.player_id === b.id)) return true;
    return !!b.account_id && listOf(accountOf(a), "blocked").includes(b.account_id);
  }
  /** True when either of two connected players blocked the other. */
  function blockedBetween(a, b) { return hasBlocked(a, b) || hasBlocked(b, a); }

  // --- views -------------------------------------------------------------------
  function view(session) {
    const me = accountOf(session);
    const out = { type: "FRIENDS", signed_in: !!me, friends: [], requests: [], recent: [], blocked: [] };
    out.blocked = (session.blocked_players || []).map((x) => ({ player_id: x.player_id, display_name: x.display_name }));
    if (!me) return out;
    // One pass over the sessions, instead of one search per friend.
    const online = new Map();
    for (const p of players.values()) if (p.connected && p.account_id) online.set(p.account_id, p);
    const person = (accountId) => {
      const a = accounts.get(accountId);
      return a ? { account_id: a.id, display_name: a.display_name } : null;
    };
    out.friends = listOf(me, "friends").map((accountId) => {
      const row = person(accountId);
      if (!row) return null;
      const p = online.get(accountId);
      return { ...row, player_id: p ? p.id : null, status: p ? hooks.playerStatus(p) : "offline", on_phone: !p && hooks.reachable(accounts.get(accountId)), wins: ((accounts.get(accountId).stats || {}).wins) || 0 };
    }).filter(Boolean);
    out.requests = listOf(me, "friend_requests").map(person).filter(Boolean);
    for (const accountId of listOf(me, "blocked")) {
      const row = person(accountId);
      if (row) out.blocked.push({ ...row, player_id: online.has(accountId) ? online.get(accountId).id : null });
    }
    const skip = new Set([...listOf(me, "friends"), ...listOf(me, "friend_requests"), ...listOf(me, "blocked")]);
    out.recent = [...recentIds(me.id)].filter((x) => !skip.has(x)).map(person).filter(Boolean).slice(0, MAX_RECENT);
    return out;
  }
  function push(account) {
    const session = account && sessionForAccount(account.id);
    if (session) sendTo(session, view(session));
  }

  function befriend(ws, me, other) {
    if (listOf(me, "friends").length >= MAX_FRIENDS || listOf(other, "friends").length >= MAX_FRIENDS) throw Error("FRIENDS_FULL");
    drop(me, "friend_requests", other.id);
    drop(other, "friend_requests", me.id);
    if (!listOf(me, "friends").includes(other.id)) me.friends = [...listOf(me, "friends"), other.id];
    if (!listOf(other, "friends").includes(me.id)) other.friends = [...listOf(other, "friends"), me.id];
    accounts.saveAccounts(me.id, other.id);
    send(ws, { type: "FRIEND_ADDED", display_name: other.display_name });
    const theirs = sessionForAccount(other.id);
    if (theirs) sendTo(theirs, { type: "FRIEND_ADDED", display_name: me.display_name });
    push(me);
    push(other);
    hooks.schedulePresence();
  }

  // --- reports -----------------------------------------------------------------
  function saveReports() { store.save("reports", reports); }
  function purgeReports(force = false) {
    const now = clock();
    if (!force && now < nextPurge) return;
    nextPurge = now + 60 * 60_000;
    const kept = reports.filter((r) => now - r.at < REPORT_KEEP_MS);
    if (kept.length === reports.length) return;
    reports = kept;
    saveReports();
  }
  const samePerson = (a, b) => (a.account_id && a.account_id === b.account_id) || (!!a.player_id && a.player_id === b.player_id);
  function mutedUntil(person) {
    const account = person.account_id ? accounts.get(person.account_id) : null;
    const p = players.get(person.player_id);
    const until = Math.max((account && account.chat_muted_until) || 0, (p && p.chat_muted_until) || 0);
    return until > clock() ? until : 0;
  }
  /** True while an admin has paused this player's chat and voice. */
  function chatMuted(session) { return mutedUntil({ account_id: session.account_id, player_id: session.id }) > 0; }
  function reportList() {
    const iso = (ms) => new Date(ms).toISOString();
    const rows = [...reports].sort((a, b) => (a.status !== "OPEN") - (b.status !== "OPEN") || b.at - a.at);
    const open = rows.filter((r) => r.status === "OPEN");
    return {
      type: "ADMIN_REPORTS",
      open_count: open.length,
      reports: [...open.slice(0, 50), ...rows.filter((r) => r.status !== "OPEN").slice(0, 10)].map((r) => {
        const until = mutedUntil(r.target);
        return {
          report_id: r.id, at: iso(r.at), status: r.status, outcome: r.outcome || null, reason: r.reason, note: r.note,
          target_name: r.target.display_name, reporter_name: r.reporter.display_name, messages: r.messages,
          times_reported: reports.filter((x) => samePerson(x.target, r.target)).length,
          muted_until: until ? iso(until) : null,
        };
      }),
    };
  }

  const commands = {
    FRIENDS(ws, session) { send(ws, view(session)); },
    /** Asks someone to be friends; if they already asked you, you are friends at once. */
    FRIEND_REQUEST(ws, session, msg) {
      const me = requireAccount(session);
      const { account: other, session: theirs } = target(session, msg);
      if (!other) throw Error("PLAYER_IS_GUEST");
      if (listOf(me, "friends").includes(other.id)) throw Error("ALREADY_FRIENDS");
      if (listOf(me, "blocked").includes(other.id) || (theirs && hasBlocked(session, theirs))) throw Error("UNBLOCK_FIRST");
      if (listOf(me, "friend_requests").includes(other.id)) { befriend(ws, me, other); return; }
      // Someone who blocked you never hears of the request, and you are not told.
      const hidden = listOf(other, "blocked").includes(me.id) || (theirs && hasBlocked(theirs, session));
      if (!hidden && !listOf(other, "friend_requests").includes(me.id)) {
        other.friend_requests = [...listOf(other, "friend_requests"), me.id].slice(-MAX_REQUESTS);
        accounts.saveAccounts(other.id);
        if (theirs) sendTo(theirs, { type: "FRIEND_REQUESTED", display_name: me.display_name });
        push(other);
      }
      send(ws, { type: "FRIEND_REQUEST_SENT", display_name: other.display_name });
    },
    FRIEND_ACCEPT(ws, session, msg) {
      const me = requireAccount(session);
      const other = accounts.get(String(msg.account_id || ""));
      if (!other || !listOf(me, "friend_requests").includes(other.id)) throw Error("REQUEST_GONE");
      befriend(ws, me, other);
    },
    /** Declines quietly: the other player is not told. */
    FRIEND_DECLINE(ws, session, msg) {
      const me = requireAccount(session);
      if (drop(me, "friend_requests", String(msg.account_id || ""))) accounts.saveAccounts(me.id);
      send(ws, view(session));
    },
    FRIEND_REMOVE(ws, session, msg) {
      const me = requireAccount(session);
      const other = accounts.get(String(msg.account_id || ""));
      const mine = other && drop(me, "friends", other.id);
      const theirs = other && drop(other, "friends", me.id);
      if (mine || theirs) { accounts.saveAccounts(me.id, other.id); push(other); hooks.schedulePresence(); }
      send(ws, view(session));
    },
    /** No chat, voice, invites, friend requests or random matches between the two players. */
    BLOCK_PLAYER(ws, session, msg) {
      const me = accountOf(session);
      const who = target(session, msg);
      if (me && who.account) {
        if (!listOf(me, "blocked").includes(who.account.id)) me.blocked = [...listOf(me, "blocked"), who.account.id].slice(-MAX_BLOCKED);
        drop(me, "friend_requests", who.account.id);
        drop(who.account, "friend_requests", me.id);
        drop(me, "friends", who.account.id);
        const wasFriend = drop(who.account, "friends", me.id);
        accounts.saveAccounts(me.id, who.account.id);
        if (wasFriend) push(who.account);
      } else if (!hasBlocked(session, who.session)) {
        session.blocked_players = [...(session.blocked_players || []), { player_id: who.session.id, display_name: who.name }].slice(-MAX_BLOCKED);
        hooks.persistLive();
      }
      hooks.tellMatches();
      hooks.schedulePresence();
      send(ws, { type: "PLAYER_BLOCKED", display_name: who.name, player_id: who.session ? who.session.id : null });
      send(ws, view(session));
    },
    UNBLOCK_PLAYER(ws, session, msg) {
      const me = accountOf(session);
      const playerId = String(msg.player_id || "");
      const p = players.get(playerId);
      const accountId = String(msg.account_id || (p && p.account_id) || "");
      if (me && drop(me, "blocked", accountId)) accounts.saveAccounts(me.id);
      session.blocked_players = (session.blocked_players || []).filter((x) => x.player_id !== playerId);
      hooks.persistLive();
      hooks.tellMatches();
      hooks.schedulePresence();
      send(ws, view(session));
    },
    async REPORT_PLAYER(ws, session, msg) {
      const who = target(session, msg);
      const reason = String(msg.reason || "");
      if (!REASONS.includes(reason)) throw Error("PICK_A_REASON");
      purgeReports();
      const reporter = { player_id: session.id, account_id: session.account_id || null, display_name: session.name };
      const reported = { player_id: who.session ? who.session.id : null, account_id: who.account ? who.account.id : null, display_name: who.name };
      const room = rooms.get(session.room_id);
      // Only what the reported player wrote in this room; nobody else's messages.
      const messages = ((room && (await hooks.chatHistory(room, reported.player_id))) || []).filter((m) => m.player_id === reported.player_id)
        .slice(-REPORT_MESSAGES).map((m) => ({ text: m.text, at: m.at }));
      const same = reports.find((r) => r.status === "OPEN" && r.room_id === (room ? room.id : null) && samePerson(r.reporter, reporter) && samePerson(r.target, reported) && clock() - r.at < DAY_MS);
      const report = {
        id: same ? same.id : crypto.randomUUID(), at: clock(), status: "OPEN", reason, note: cleanText(msg.note),
        reporter, target: reported, room_id: room ? room.id : null, messages,
      };
      reports = [...reports.filter((r) => r !== same), report];
      if (reports.length > MAX_REPORTS) {
        const oldest = reports.find((r) => r.status !== "OPEN") || reports[0];
        reports = reports.filter((r) => r !== oldest);
      }
      saveReports();
      send(ws, { type: "REPORT_SENT", display_name: who.name });
      if (!same) for (const p of players.values()) if (p.connected && isAdmin(p)) sendTo(p, { type: "REPORT_RECEIVED", display_name: who.name, reason });
    },
    ADMIN_REPORTS(ws, session) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      purgeReports();
      send(ws, reportList());
    },
    ADMIN_REPORT_ACTION(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      const action = String(msg.action || "");
      const report = reports.find((r) => r.id === String(msg.report_id || ""));
      if (!report) throw Error("REPORT_GONE");
      if (!Object.hasOwn(ACTIONS, action)) throw Error("UNKNOWN_ACTION");
      const account = report.target.account_id ? accounts.get(report.target.account_id) : null;
      const theirs = (account && sessionForAccount(account.id)) || players.get(report.target.player_id);
      // The account carries it to every device; a guest's lasts as long as their session.
      const holder = account || theirs;
      const days = ACTIONS[action].days;
      if (action !== "dismiss" && !holder) throw Error("PLAYER_NOT_FOUND");
      if (days) {
        holder.chat_muted_until = clock() + days * DAY_MS;
        if (theirs) sendTo(theirs, { type: "CHAT_MUTED", until: new Date(holder.chat_muted_until).toISOString(), days });
      } else if (action === "unmute") {
        for (const x of [account, theirs, players.get(report.target.player_id)]) if (x) delete x.chat_muted_until;
      } else if (action === "reset_name") {
        const name = "Player " + crypto.randomInt(1000, 10_000);
        if (account) account.display_name = name;
        if (theirs) {
          theirs.name = name;
          sendTo(theirs, { type: "PROFILE_UPDATED", display_name: name, ...(account ? { account: hooks.accountView(account) } : {}) });
          const room = rooms.get(theirs.room_id);
          if (room) hooks.roomChanged(room);
          hooks.schedulePresence();
        }
      }
      if (account) accounts.saveAccounts(account.id);
      if (theirs) hooks.persistLive();
      hooks.tellMatches();
      if (action !== "unmute") {
        for (const r of reports) {
          // One mute answers every open report about that player; other answers are per report.
          if (r === report || (days && r.status === "OPEN" && samePerson(r.target, report.target))) Object.assign(r, { status: "CLOSED", outcome: action });
        }
      }
      // Who decided what, also after the answer was changed.
      report.audit = [...(report.audit || []), { at: clock(), by: session.account_id, action }].slice(-20);
      saveReports();
      send(ws, reportList());
    },
  };

  /** Forgets a deleted account everywhere. `playerIds` are its sessions' ids. */
  function removeAccount(accountId, playerIds, ghostName) {
    recentFor = null;
    for (const a of accounts.whoKnows(accountId)) {
      for (const key of ["friends", "friend_requests", "blocked"]) drop(a, key, accountId);
      accounts.saveAccounts(a.id);
    }
    for (const p of players.values()) for (const x of p.blocked_players || []) if (playerIds.has(x.player_id)) x.display_name = ghostName;
    const theirs = (person) => person.account_id === accountId || playerIds.has(person.player_id);
    reports = reports.filter((r) => !theirs(r.target));
    for (const r of reports) if (theirs(r.reporter)) r.reporter = { player_id: "deleted-" + crypto.randomUUID(), account_id: null, display_name: ghostName };
    for (const r of reports) for (const x of r.audit || []) if (x.by === accountId) x.by = "deleted";
    saveReports();
  }

  return { commands, relation, visibleTo, blockedBetween, hasBlocked, chatMuted, mutedUntil, removeAccount, tick: purgeReports };
}

module.exports = { createFriends, REASONS };
