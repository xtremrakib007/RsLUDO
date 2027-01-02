"use strict";
// RsLUDO online game server: sessions, sign-in, presence, rooms, authoritative
// matches, turn timers and tournaments. Transport-agnostic: `connect(ws, ip)`
// accepts anything with `send(string)`, `close()` and `readyState`.
const crypto = require("node:crypto");
const rules = require("./rules");
const bot = require("./bot");
const T = require("./tournaments");
const { AccountService } = require("./accounts");
const { providerName } = require("./firebase");
const { createMatchChat, cleanText } = require("./chat");
const { createFriends } = require("./friends");
const snakes = require("./snakes");
const coins = require("./coins");
const { createLiveSaver, READY } = require("./live_saver");
const { createRecords, retireDoc, resultKey } = require("./records");
const { createOwnMatches } = require("./own_matches");
const { createLatency } = require("./latency");
const { createMonitor } = require("./monitor");
const { createLeague } = require("./league");
const { createLiveSettings } = require("./live_settings");
const { createPush } = require("./push");

const PROTOCOL_VERSION = 2;
/** The random id an app gives each roll and move. */
const ACTION_ID = /^[a-f0-9-]{16,64}$/i;
const OPEN = 1;
// Limits count per player once a connection has said HELLO. Many players can share
// one public address (home Wi-Fi, mobile carriers), so only HELLO, REGISTER and
// LOGIN count per address, plus a high per-address ceiling against floods.
const RATE_WINDOWS = {
  // Per address, and a mobile network can put thousands of phones behind one: after a
  // restart they all come back at once.
  HELLO: [600, 60_000], CREATE_ROOM: [10, 10 * 60_000], JOIN_ROOM: [20, 60_000], QUICK_MATCH: [20, 60_000],
  REGISTER: [20, 60 * 60_000], SOCIAL_SIGN_IN_START: [10, 10 * 60_000], LOGIN: [30, 10 * 60_000], CHANGE_PASSWORD: [5, 10 * 60_000], DELETE_ACCOUNT: [5, 10 * 60_000],
  PING: [20, 60_000], EMAIL_CONTINUE: [30, 10 * 60_000],
  CREATE_PARTY: [10, 10 * 60_000], PARTY_SEARCH: [20, 60_000],
  INVITE_PLAYER: [10, 60_000], VOICE_DATA: [400, 10_000], CLOUD_SAVE: [30, 60_000], CLOUD_LOAD: [20, 60_000], TOURNAMENT_REGISTER: [10, 60_000], ONLINE_PLAYERS: [30, 60_000], SPECTATE: [30, 60_000], TOURNAMENT_READY: [20, 60_000], CUP_MESSAGE_SEND: [12, 60_000],
  PUSH_ON: [20, 10 * 60_000], PUSH_OFF: [20, 10 * 60_000], FRIENDS: [60, 60_000], FRIEND_REQUEST: [30, 10 * 60_000], BLOCK_PLAYER: [30, 10 * 60_000], REPORT_PLAYER: [10, 10 * 60_000],
  DEFAULT: [40, 10_000],
};
const ROOM_FREE = new Set(["ROLL_REQUEST", "MOVE_REQUEST", "RESYNC_REQUEST", "PING", "VOICE_DATA", "LEAVE_ROOM", "FORFEIT", "HELLO"]);
const IP_LIMITED = new Set(["HELLO", "REGISTER", "LOGIN", "EMAIL_CONTINUE"]);
const ERROR_TEXT = {
  RATE_LIMITED: "Too many requests. Please wait and try again.",
  AUTH_REQUIRED: "Connect with HELLO first.",
  INVALID_EMAIL: "Enter a valid email address.",
  WEAK_PASSWORD: "Password must be at least 8 characters.",
  PASSWORD_TOO_LONG: "Password must be at most 128 characters.",
  EMAIL_IN_USE: "An account with this email already exists. Sign in instead.",
  INVALID_CREDENTIALS: "Email or password is incorrect.",
  EMAIL_USES_SOCIAL: "This email signs in with Google. Tap Continue with Google instead.",
  ACCOUNT_IN_USE: "This account is already playing a match on another device.",
  ACCOUNT_REQUIRED: "Sign in or create an account to join tournaments.",
  NOT_SIGNED_IN: "You are not signed in.",
  ALREADY_IN_ROOM: "Leave your current room first.",
  IN_TOURNAMENT: "You are ready for a cup match. Play it first.",
  INVALID_ROOM_CODE: "Room codes are 8 letters or numbers.",
  ROOM_UNAVAILABLE: "That room is full, already playing, or no longer exists.",
  TICKET_INVALID: "This match is not open for you.",
  ROOM_NOT_FOUND: "You are not in a room.",
  HOST_ONLY: "Only the room host can start the match.",
  PLAYERS_NOT_READY: "Every seat must be filled and ready.",
  NOT_YOUR_TURN: "It is not your turn.",
  MATCH_NOT_ACTIVE: "There is no match in progress.",
  ILLEGAL_MOVE: "That pawn cannot move.",
  CHAT_TOO_FAST: "You are sending messages too fast. Wait a moment.",
  UNKNOWN_EMOTE: "That reaction is not available.",
  PLAYER_OFFLINE: "That player is no longer online.",
  INVITED_JUST_NOW: "You invited them a moment ago. Give them time to answer.",
  INVITE_NOT_DELIVERED: "The invite did not reach their phone. Send them your invite link instead.",
  INVALID_PHONE: "This phone could not be set up for invites.",
  PLAYER_BUSY: "That player is already in a room.",
  ROOM_FULL: "Your room has no free seats.",
  NOT_IN_PARTY: "Team up with a friend first: create a team code or join one.",
  PARTNER_NOT_HERE: "Wait for your partner to join with your team code.",
  REGISTRATION_CLOSED: "Registration for this tournament is closed.",
  ALREADY_REGISTERED: "You are already registered.",
  TOURNAMENT_FULL: "This tournament is full.",
  NOT_REGISTERED: "You are not registered in this tournament.",
  TOURNAMENT_NOT_FOUND: "Tournament not found.",
  NO_MATCH_OPEN: "Your cup match is not open yet. Come back at its start time.",
  FEATURE_OFF: "This is switched off for a short while. Please try again later.",
  INVALID_SETTING: "That setting is not valid. Check the numbers and the length of the text.",
  ADMIN_ONLY: "Only the game's admin can do that.",
  INVALID_CAPACITY: "Pick 4, 8 or 16 players.",
  INVALID_START_TIME: "Pick a sign-up closing time in the future.",
  INVALID_ROUND_TIMES: "Give every round a start time, in order, after sign-ups close.",
  INVALID_ENTRY: "That entry is not available.",
  ENTRY_SIGN_IN: "Sign in to play for coins.",
  COINS_NOT_READY: "Your coins from the last match are still on their way. Try again in a moment.",
  UPDATE_NEEDED: "This match has 5 or 6 players. Update RS Ludo to join it.",
  PLAYER_NEEDS_UPDATE: "That player needs to update RS Ludo before joining 5 or 6 players.",
  INVALID_LOOK: "That token is not available.",
  INVALID_PRIZE: "Prizes must be whole numbers of coins.",
  ALREADY_STARTED: "This cup has already started.",
  NOT_ENOUGH_PLAYERS: "A cup needs at least 2 players to start.",
  TOURNAMENT_CLOSED: "This cup is already finished or cancelled.",
  NOT_WATCHABLE: "That match has finished or cannot be watched.",
  ALREADY_REQUESTED: "Your request to join is waiting for the admin.",
  REQUEST_DECLINED: "The admin declined your request to join this cup.",
  REQUEST_NOT_FOUND: "That join request is no longer waiting.",
  NOT_IN_CUP: "Ask to join this cup first, then you can message the admin.",
  EMPTY_MESSAGE: "Type a message first.",
  INVALID_NAME: "Enter a display name.",
  INVALID_SAVE: "That saved game could not be stored.",
  SAVE_TOO_LARGE: "That saved game is too large to store.",
  SOCIAL_NOT_CONFIGURED: "Google and other sign-in options are not set up on this server yet.",
  SOCIAL_EMAIL_EXISTS: "An account with this email already exists. Sign in with your password, then link it from the Account screen.",
  SOCIAL_ALREADY_LINKED: "That sign-in is already linked to a different RsLUDO account.",
  SOCIAL_NOT_LINKED: "No Google or other sign-in is linked to this account.",
  SET_PASSWORD_FIRST: "Set an email and password before unlinking, so you can still sign in.",
  SOCIAL_SIGN_IN_EXPIRED: "That sign-in expired. Please try again.",
  SOCIAL_SIGN_IN_CANCELLED: "Sign-in was cancelled.",
  DELETE_IN_MATCH: "Finish or leave your match first, then delete your account.",
  DELETE_WITH_SOCIAL: "Confirm with Google to delete this account.",
  SOCIAL_WRONG_ACCOUNT: "That is a different Google account. Your RS Ludo account was not deleted. Try again with the one you sign in with.",
  WRONG_PASSWORD: "That password is not right. Your account was not deleted.",
  FRIENDS_NEED_ACCOUNT: "Sign in or create an account to add friends.",
  PLAYER_NOT_FOUND: "That player is no longer here.",
  THAT_IS_YOU: "That's you.",
  PLAYER_IS_GUEST: "That player is a guest. Guests can't be added as friends.",
  ALREADY_FRIENDS: "You are already friends.",
  INVITE_FRIENDS_ONLY: "You can only invite friends and players you played with lately. Send your room code to anyone else.",
  UNBLOCK_FIRST: "You blocked this player. Unblock them first.",
  FRIENDS_FULL: "One of you has no room for more friends.",
  REQUEST_GONE: "That friend request is no longer waiting.",
  PICK_A_REASON: "Pick a reason for the report.",
  REPORT_GONE: "That report is no longer here.",
  CHAT_MUTED: "The game's admin paused your chat after a report. You can still play.",
  SIGN_IN_TOKEN_INVALID: "Sign-in could not be verified. Please try again.",
  SIGN_IN_TOKEN_EXPIRED: "Sign-in could not be verified. Please try again.",
  SIGN_IN_UNAVAILABLE: "Sign-in is not reachable right now. Please try again.",
};
const SOCIAL_PENDING_TTL_MS = 10 * 60_000;
const DEFAULT_ROLL_MS = 10_000;
const DEFAULT_MOVE_MS = 15_000;
/** Rough time (ms) the apps spend animating each event before the next player can act. */
const ANIMATION_MS = { ROLLED: 1400, NO_MOVES: 700, THREE_SIXES: 900, PAWN_CAPTURED: 4000, PAWN_FINISHED: 400, PLAYER_FINISHED: 1000, PLAYER_FORFEITED: 900, LADDER_CLIMB: 1100, SNAKE_SLIDE: 2400 };
/** Names of pawn looks (scripts/core/rewards.gd TOKENS), and the ones bots wear. */
const LOOK = /^[a-z_]{1,20}$/;
/** Male or female avatar; players who never chose one have none. */
const AVATARS = ["m", "f"];
const BOT_LOOKS = ["classic", "king", "ninja", "wizard", "hero", "astronaut", "panda", "robot"];
const ANIMATION_STEP_MS = 160;
const ANIMATION_MAX_MS = 8000;
/** How long the apps need to show these events: dice, pawn hops, captures and banners. */
function animationMs(events) {
  let total = 0;
  for (const e of events || []) {
    if (!e) continue;
    if (e.type === "PAWN_MOVED") total += ANIMATION_STEP_MS * Math.max(1, Number(e.to) - Math.max(-1, Number(e.from)));
    else total += ANIMATION_MS[e.type] || 0;
  }
  return Math.min(ANIMATION_MAX_MS, total);
}
/** Largest cloud save (profile + unfinished offline match) kept per account, in bytes of JSON. */
const CLOUD_SAVE_MAX = 12 * 1024;
const CLOUD_SLOTS = ["profile", "match"];
/** Names for the bots that fill empty quick-match seats. Each shows as "Name (Bot)". */
const BOT_NAMES = ["Mina", "Rafi", "Tara", "Zayn", "Lina", "Omar", "Nora", "Sami", "Rina", "Adib"];

/** Shown in other players' match lists and cups in place of someone who deleted their account. */
const DELETED_NAME = "Deleted player";

const id = () => crypto.randomUUID();
const sha256 = (value) => crypto.createHash("sha256").update(value).digest("hex");
const safeEqual = (a, b) => a.length === b.length && crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));
const roomCode = () => crypto.randomBytes(4).toString("hex").toUpperCase();

/** Fixed-window rate limiter: at most `limit` calls per key per `windowMs`. */
function makeRateLimiter(buckets = new Map()) {
  const consume = (key, limit, windowMs, now = Date.now()) => {
    const bucket = buckets.get(key);
    if (!bucket || now - bucket.started_at >= windowMs) { buckets.set(key, { started_at: now, count: 1 }); return true; }
    if (bucket.count >= limit) return false;
    bucket.count++;
    return true;
  };
  consume.buckets = buckets;
  return consume;
}

function safeDisplayName(value) {
  return String(value || "Guest").replace(/[\x00-\x1f\x7f]/g, "").trim().slice(0, 18) || "Guest";
}

function createGameServer(options = {}) {
  const clock = options.clock || Date.now;
  // A match on its own keeps no counts of its own: the hub gets what matters with the result.
  const monitor = createMonitor({
    accounts: () => accounts.total(),
    store: options.onlyMatch ? { load: (_, none) => none, save() {}, loadItems: () => [], saveItems() {} } : options.store,
    clock, build: options.build || null, plan: options.cloudflarePlan || null, rows: () => options.store.rows || 0,
  });
  const store = options.onlyMatch ? options.store : monitor.watched();
  /** Something that happened in a match; on its own it is kept with the room and told with the result. */
  function happened(room, what) {
    if (options.onlyMatch) { room.counts ||= {}; room.counts[what] = (room.counts[what] || 0) + 1; } else monitor.count(what);
  }
  const pickBoard = options.pickBoard || ((count) => crypto.randomInt(count));
  const rollDie = options.rollDie || (() => crypto.randomInt(1, 7));
  const randomInt = options.randomInt || ((n) => crypto.randomInt(n));
  // Turn timers: time to roll, and time to pick a pawn after rolling. When one runs
  // out the server rolls or moves for the player, so an online match never stalls.
  const ROLL_MS = options.rollTimeoutMs ?? options.turnTimeoutMs ?? DEFAULT_ROLL_MS;
  const MOVE_MS = options.moveTimeoutMs ?? options.turnTimeoutMs ?? DEFAULT_MOVE_MS;
  // Rejoin after a dropped connection: a player who goes offline mid-match keeps their
  // seat this long. Meanwhile their turns play automatically after AWAY_TURN_MS, so the
  // others are not kept waiting, and those turns never count toward the idle forfeit.
  const RECONNECT_MS = options.reconnectMs ?? 90_000;
  const AWAY_TURN_MS = options.awayTurnMs ?? 3_000;
  // An app that sends keep-alives and then goes silent this long has lost its connection,
  // even if the socket still looks open (phones often drop without closing it).
  /** A match on its own gives its players this long to arrive before one counts as away. */
  const JOIN_MS = 8_000;
  /** Who is online goes out at least this often when it changes, to so many people in one go. */
  const PRESENCE_MAX_MS = 10_000, PRESENCE_PORTION = 200;
  /** Seconds in a row a room's timers may fail before it is closed. */
  const BROKEN_TICKS = 30;
  const SILENCE_MS = options.silenceMs ?? 40_000;
  // Missed rolls in a row before an idle player forfeits their seat.
  const MAX_IDLE_TURNS = options.maxIdleTurns ?? 5;
  // Extra time for the apps to play the animations of the last action, so the
  // animations never eat into the next player's countdown. 0 turns it off.
  const ANIMATION_GRACE = options.animationGrace ?? true;
  const LOBBY_TTL_MS = options.lobbyTtlMs ?? 30 * 60_000;
  /** A player who drops out of a waiting room loses the seat after this long offline. */
  const QUICK_LOBBY_GRACE_MS = options.quickLobbyGraceMs ?? 20_000;
  const LOBBY_GRACE_MS = options.lobbyGraceMs ?? 5 * 60_000;
  // Coin tables: the entries a quick match can have (none turns them off).
  const COIN_ENTRIES = options.coinEntries ?? coins.COIN_ENTRIES;
  const COMPLETED_TTL_MS = options.completedTtlMs ?? 10 * 60_000;
  // Quick matches: when the empty seats are still empty this long after the search
  // started, bots take them and the match begins. 0 or false turns bots off.
  const BOT_FILL_MS = options.botFillMs === false ? 0 : (options.botFillMs ?? 20_000);
  // A bot's pause before it rolls or moves, on top of the apps' animations: [min, max] ms.
  const BOT_ROLL_MS = options.botRollMs ?? [600, 1400];
  const BOT_MOVE_MS = options.botMoveMs ?? [500, 1100];
  const autoTournaments = options.autoTournaments ?? true;
  // Cup matches: when a round opens, both players have this long to press READY.
  // Whoever does not come loses by walkover.
  const CHECKIN_MS = options.checkinMs ?? 5 * 60_000;
  // Admins set up cups from the app: account ids, or emails of accounts that signed in with
  // Google (a verified email; an email typed with a password is never trusted for this).
  const ADMIN_ACCOUNTS = new Set((options.adminAccounts || []).map(String));
  const ADMIN_EMAILS = new Set((options.adminEmails || []).map((e) => String(e).trim().toLowerCase()).filter(Boolean));
  const rateLimits = options.rateLimits ?? true;
  // Set when this server runs one match only (match_room.js): { commands, sockets }. Only its
  // own players get in, and only what a match needs is answered.
  const onlyMatch = options.onlyMatch || null;

  const accounts = new AccountService(store, clock, { passwordHash: options.passwordHash });
  const HISTORY_LIMIT = options.historyLimit ?? 20_000;
  const social = options.social || null;
  // Browser sign-ins (Firebase) waiting to finish: state -> { session_id, poll_hash, link_account_id, created_at, result }
  const socialPending = new Map();
  const players = new Map(); // session id -> session
  const tokens = new Map(); // reconnect token -> session id
  const rooms = new Map();
  const rateBuckets = new Map();
  // What the admin changes for every player without an app update.
  const live = createLiveSettings({ store, clock });
  const coinEntries = () => (live.isOff("coin_tables") ? [] : COIN_ENTRIES);
  const results = createRecords({ store, name: "history", clock, backups: !onlyMatch });
  let history = results.load().map(([, row]) => row);
  const historyMap = () => new Map(history.map((row, i) => [resultKey(row, i), row]));
  if (!onlyMatch && store.loadItem("session", READY) === null) {
    retireDoc(store, "cloud");
    // Accounts made before coins were counted get the coins their past online matches earned.
    let totals = null;
    accounts.prepare((a) => {
      if (!a.stats || a.stats.coins_won !== undefined) return;
      totals ||= coins.coinsFromHistory(history);
      a.stats.coins_won = totals.get(a.id) || 0;
    });
    store.saveItems("session", [[READY, "{}"]], []);
  }
  /** Each signed-in player's saved game and stats: { profile, match, updated_at }. */
  function cloudSave(accountId) {
    try { return JSON.parse(store.loadItem("cloud", accountId)); } catch (_) { console.error("unreadable record: cloud", accountId); return null; }
  }
  /** The daily copy of the match history in one piece, or `now` (see records.js). */
  function backup(now = false) {
    if (now || results.backupDue()) results.backup(historyMap());
  }
  const tournaments = new Map(store.load("tournaments", []).map((t) => [t.id, T.upgrade(t)]));
  let presenceTimer = null, presenceSending = false, presenceAgain = false;
  let presenceNow = null, toldOnline = 0; // the last round: what it said, and to how many

  // --- helpers -----------------------------------------------------------
  function send(ws, obj) { if (ws && ws.readyState === OPEN) ws.send(JSON.stringify(obj)); }
  function fail(ws, reason, extra = {}) {
    if (reason === "RATE_LIMITED") monitor.count("limited");
    send(ws, { type: "ERROR", reason, message: ERROR_TEXT[reason] || "That online action could not be completed.", ...extra });
  }
  const limiter = makeRateLimiter(rateBuckets);
  const consumeRateLimit = (key, limit, windowMs) => limiter(key, limit, windowMs, clock());
  function sendTo(session, obj) { if (session && session.connected) send(session.ws, obj); }
  function sessionForAccount(accountId) {
    for (const p of players.values()) if (p.account_id === accountId) return p;
    return null;
  }
  function newSession(name, accountId = null) {
    const token = crypto.randomBytes(32).toString("hex");
    const session = { id: id(), token, token_hash: sha256(token), name, account_id: accountId, ws: null, connected: false, room_id: null, seat: null, disconnected_at: clock() };
    players.set(session.id, session);
    tokens.set(session.token_hash, session.id);
    return session;
  }
  function dropSession(session) {
    players.delete(session.id);
    tokens.delete(session.token_hash);
  }
  /** Restored sessions only know their token's hash; give them a fresh token to hand out. */
  function ensureToken(session) {
    if (session.token) return;
    tokens.delete(session.token_hash);
    session.token = crypto.randomBytes(32).toString("hex");
    session.token_hash = sha256(session.token);
    tokens.set(session.token_hash, session.id);
  }
  function persistTournaments() { store.save("tournaments", [...tournaments.values()]); }
  function isAdminAccount(account) {
    if (!account) return false;
    return ADMIN_ACCOUNTS.has(account.id) || (!!account.firebase_uid && !!account.email && ADMIN_EMAILS.has(account.email));
  }
  function isAdmin(session) { return !!session.account_id && isAdminAccount(accounts.get(session.account_id)); }
  /** The signed-in player's own account, with their cup prizes to collect and whether they run cups. */
  function accountView(account) {
    const view = AccountService.privateView(account);
    if (!view) return null;
    view.cup_points = (account.stats && account.stats.cup_points) || 0;
    // Entries paid and prizes won that this player's app has not booked yet (COIN_MOVES_DONE).
    view.coin_moves = (account.coin_moves || []).map((x) => ({ ...x }));
    view.cup_prizes_waiting = (account.cup_prize_inbox || []).map((x) => ({ ...x }));
    view.is_admin = isAdminAccount(account);
    view.league_tier = account.league_tier || 0;
    if (account.league_result) view.league_result = { ...account.league_result };
    return view;
  }

  /** Invites on the phones of friends whose app is closed; does nothing without options.pushSend. */
  const push = createPush({ send: options.pushSend || null, accounts, clock, allow: consumeRateLimit });
  const latency = createLatency({ clock });
  const ownLatency = createLatency({ clock });
  const league = createLeague({ store, clock, accounts, addCoinMove, sendAccounts });

  // --- live state (survives restarts) -------------------------------------
  // Sessions in a room, guests' identities and every open room and match in progress
  // are written to the store, so a restart or redeploy does not lose games.
  const saver = createLiveSaver({
    store, rooms, players,
    views: {
      room: ({ action_results, ...room }) => room,
      session: (p) => ({
        id: p.id, token_hash: p.token_hash, name: p.name, account_id: p.account_id, room_id: p.room_id, seat: p.seat,
        ...(p.bot ? { bot: true } : {}),
        ...(p.look ? { look: p.look } : {}),
        ...(p.avatar ? { avatar: p.avatar } : {}),
        ...((p.blocked_players || []).length ? { blocked_players: p.blocked_players } : {}),
        ...(p.chat_muted_until > clock() ? { chat_muted_until: p.chat_muted_until } : {}),
      }),
    },
  });
  function restoreLive() {
    const items = { rooms: saver.load("room"), sessions: saver.load("session") };
    // Servers before 2027 kept everything in one document. When there is one, that server ran last.
    const old = store.load("live", null);
    const saved = old && Array.isArray(old.sessions) && Array.isArray(old.rooms) ? old : items;
    const now = clock();
    for (const s of saved.sessions) {
      if (!s || typeof s.id !== "string" || typeof s.token_hash !== "string") continue;
      const session = { id: s.id, token: null, token_hash: s.token_hash, name: safeDisplayName(s.name), account_id: s.account_id || null, ws: null, connected: false, room_id: s.room_id || null, seat: s.seat ?? null, disconnected_at: now, restored: true };
      if (session.account_id && !accounts.has(session.account_id)) session.account_id = null;
      if (Array.isArray(s.blocked_players)) session.blocked_players = s.blocked_players;
      if (LOOK.test(s.look || "")) session.look = s.look;
      if (AVATARS.includes(s.avatar)) session.avatar = s.avatar;
      if (s.chat_muted_until) session.chat_muted_until = s.chat_muted_until;
      // Bots never go offline: they come back with their room and keep playing.
      if (s.bot) Object.assign(session, { bot: true, account_id: null, connected: true });
      players.set(session.id, session);
      tokens.set(session.token_hash, session.id);
    }
    // Connections that stayed open while a match on its own was asleep.
    for (const { ws, id: playerId } of (onlyMatch && onlyMatch.sockets) || []) {
      const session = players.get(playerId);
      if (session) Object.assign(session, { ws, connected: true, restored: false });
      ws.player = session || null;
    }
    let restarted = false;
    for (const r of saved.rooms) {
      if (!r || typeof r.id !== "string" || !Array.isArray(r.seats)) continue;
      const room = { ...r, action_results: new Map() };
      if (room.status === "PLAYING") {
        // On its own: only its result is waited for. One still being opened never started.
        if (room.own && !room.own.opening && !onlyMatch) { rooms.set(room.id, room); continue; }
        if (!room.state) continue;
        restarted = true;
        // Everyone gets a fresh turn timer and the full reconnect grace after downtime.
        // A match on its own also wakes from sleep: then nobody lost their connection, and
        // the clocks simply go on.
        const cut = room.seats.filter((m) => m && !isBot(m) && !(onlyMatch && (m.absent_since != null || !isAway(room, m) || rules.isOut(room.state, m.seat))));
        if (cut.length || !onlyMatch) setTurnDeadline(room, [], now, true);
        for (const m of cut) m.absent_since = now;
        if (onlyMatch && cut.length) happened(room, "own_restarts");
      }
      rooms.set(room.id, room);
    }
    if (restarted) monitor.count("restarts_in_match");
    // Sessions pointing at a room that did not survive are free again.
    for (const p of players.values()) {
      const room = rooms.get(p.room_id);
      if (p.room_id && (!room || !findMember(room, p.id))) { p.room_id = null; p.seat = null; }
    }
    dropFreeBots();
    saver.saveAll();
    if (old) store.save("live", null);
  }

  // --- presence ----------------------------------------------------------
  function playerStatus(p) {
    const room = rooms.get(p.room_id);
    if (room && room.status === "PLAYING") return room.tournament_id ? "in_tournament" : "playing";
    if (room && room.status === "LOBBY") return "in_room";
    return "online";
  }
  /**
   * Live player counts for the online game picker: connected players who sit in a
   * casual room of each mode right now (waiting, searching or playing). Tournament
   * rooms are left out. Real numbers only; apps show a "be the first" line at zero.
   */
  function modeCounts(online) {
    const counts = { classic: 0, team_up: 0, quick: 0, kill: 0, snakes_ladders: 0 };
    for (const p of online) {
      const room = rooms.get(p.room_id);
      if (!room || room.tournament_id || !["LOBBY", "PLAYING"].includes(room.status) || !findMember(room, p.id)) continue;
      counts[room.snakes_game ? "snakes_ladders" : room.team ? "team_up" : room.quick_game ? "quick" : room.kill_game ? "kill" : "classic"] += 1;
    }
    return counts;
  }
  /**
   * What each player is told about who is online: the counts for everybody, but names only
   * of their friends and the people they played with lately. Returns session -> message.
   */
  function presenceFor() {
    const online = [...players.values()].filter((p) => p.connected && !p.bot);
    const everyone = { type: "PRESENCE", online_count: online.length, modes: modeCounts(online) };
    const visible = friends.visibleTo(online);
    return (session) => ({
      ...everyone,
      players: visible(session).slice(0, 100).map(({ player: p, relation }) => ({ player_id: p.id, display_name: p.name, signed_in: !!p.account_id, status: playerStatus(p), relation })),
    });
  }
  /** Who is online is told to everyone: with many people less often, and so that rolls fit in between. */
  function schedulePresence() {
    if (onlyMatch) return;
    if (presenceSending) { presenceAgain = true; return; }
    if (presenceTimer) return;
    presenceTimer = setTimeout(() => {
      presenceTimer = null;
      presenceSending = true;
      const done = () => { presenceSending = false; if (presenceAgain) { presenceAgain = false; schedulePresence(); } };
      try { broadcastPresence(done); } catch (e) { monitor.error("presence", e); done(); }
    }, options.presenceDelayMs ?? Math.min(PRESENCE_MAX_MS, Math.max(500, toldOnline * 2)));
    if (presenceTimer.unref) presenceTimer.unref();
  }
  function broadcastPresence(done = () => {}) {
    const messageFor = presenceFor(), people = [...players.values()].filter((p) => p.connected && !p.bot);
    toldOnline = people.length;
    presenceNow = messageFor;
    const portion = (from) => {
      for (const p of people.slice(from, from + PRESENCE_PORTION)) {
        // One player's trouble must not end it for the others, or for good.
        try { if (p.connected) sendTo(p, messageFor(p)); } catch (e) { monitor.error("presence", e); }
      }
      if (from + PRESENCE_PORTION < people.length) setTimeout(portion, 5, from + PRESENCE_PORTION); else done();
    };
    portion(0);
  }
  /** Someone new does not wait for the next round. */
  function greetPresence(session) { if (presenceNow && toldOnline > PRESENCE_PORTION) sendTo(session, presenceNow(session)); }

  // --- rooms -------------------------------------------------------------
  function memberView(room, m) {
    const p = players.get(m.id);
    const seatOut = room.state && (room.state.forfeited || []).includes(m.seat);
    const view = { player_id: m.id, display_name: p ? p.name : "Player", seat: m.seat, ready: m.ready, connected: !isAway(room, m) || (!m.arrived && room.join_until > clock()), forfeited: !!seatOut, signed_in: !!((onlyMatch && m.account_id) || (p && p.account_id)), party: !!m.party, bot: !!(p && p.bot), look: (p && p.look) || "classic", ...(p && p.avatar ? { avatar: p.avatar } : {}) };
    // Mid-match: how long a player who lost their connection still has to come back.
    if (room.status === "PLAYING" && !view.connected && !seatOut && m.absent_since != null) {
      view.away_ms_left = Math.max(0, RECONNECT_MS - (clock() - m.absent_since));
    }
    return view;
  }
  /** True when the seat's player is not connected to this room right now. */
  function isAway(room, m) {
    const p = players.get(m.id);
    return !(p && p.connected && p.room_id === room.id);
  }
  function snapshot(room) {
    const now = clock();
    return {
      room_id: room.id, code: room.code, status: room.status, player_count: room.player_count, host_id: room.host_id, quick: !!room.quick,
      team: !!room.team,
      // Quick mode: two pawns each, the first player home wins (see rules.freshState).
      quick_game: !!room.quick_game,
      // 1 Kill Win: the first capture wins the match.
      kill_game: !!room.kill_game,
      // Snakes & Ladders: the board and the pawns' squares are in the state.
      snakes_game: !!room.snakes_game,
      // Team Up with a friend: two partners waiting together before they search for opponents.
      party_lobby: !!room.party_lobby,
      // Coin table: what everyone puts in when the match starts, and what the places win (0: free).
      entry: room.entry || 0,
      prizes: room.entry ? coins.entryPrizes(room.entry, room.player_count) : null,
      // Quick searches: bots take the empty seats after bot_fill_ms (0 = never).
      bot_fill_ms: room.quick && !room.tournament_id ? BOT_FILL_MS : 0,
      bot_fill_ms_left: botFillAt(room) == null ? null : Math.max(0, botFillAt(room) - now),
      players: room.seats.map((m) => (m ? memberView(room, m) : null)),
      match_id: room.match_id, state: room.state ? structuredClone(room.state) : null,
      turn_ms_left: room.status === "PLAYING" && room.turn_deadline ? Math.max(0, room.turn_deadline - now) : null,
      // Full time for the current step (roll or move), without the animation allowance:
      // apps show min(turn_ms_left, turn_timeout_ms) as the countdown.
      turn_timeout_ms: room.state ? phaseMs(room.state) : ROLL_MS,
      roll_timeout_ms: ROLL_MS,
      move_timeout_ms: MOVE_MS,
      rejoin_grace_ms: RECONNECT_MS,
      tournament_id: room.tournament_id || null,
      tournament_name: room.tournament_id && tournaments.get(room.tournament_id) ? tournaments.get(room.tournament_id).name : null,
      tournament_round: room.tournament_round ?? null,
      tournament_rounds: room.tournament_id && tournaments.get(room.tournament_id) ? tournaments.get(room.tournament_id).rounds.length : null,
      // People watching this match live (tournament matches can be watched by anyone).
      viewers: watchers(room).length,
    };
  }
  /** Connected sessions watching this room. */
  function watchers(room) {
    const out = [];
    for (const p of players.values()) if (p.watching === room.id && p.connected) out.push(p);
    return out;
  }
  function broadcast(room, message) {
    saver.roomChanged(room);
    // On its own: the match tells its players everything itself.
    if (own.isOwn(room)) { own.tell(room); return; }
    const payload = { ...message, room: snapshot(room) };
    for (const m of room.seats) if (m) {
      const p = players.get(m.id);
      if (p && p.room_id === room.id) sendTo(p, payload);
    }
    const viewers = watchers(room);
    if (viewers.length) {
      const watched = { ...payload, spectator: true };
      for (const p of viewers) sendTo(p, watched);
    }
  }
  function sendRoom(room) { broadcast(room, { type: "ROOM_SNAPSHOT" }); schedulePresence(); }
  function findMember(room, playerId) { return room.seats.find((m) => m && m.id === playerId) || null; }
  /** Time allowed for the step the match waits on: rolling, or choosing a pawn. */
  function phaseMs(state) { return state && state.phase === 1 ? MOVE_MS : ROLL_MS; }
  /** Starts the countdown for the current step, after the apps have shown `events`. */
  function setTurnDeadline(room, events, now = clock(), fullTime = false) {
    room.turn_deadline = now + turnMs(room, fullTime) + (ANIMATION_GRACE ? animationMs(events) : 0);
  }
  /** Time for the current step: the full timer, or a short one when that player is offline. */
  function turnMs(room, fullTime = false) {
    if (!fullTime && room.state && room.state.phase !== 2) {
      const seat = rules.currentSeat(room.state);
      const member = room.seats.find((m) => m && m.seat === seat);
      if (member && isAway(room, member)) return Math.min(AWAY_TURN_MS, phaseMs(room.state));
    }
    return phaseMs(room.state);
  }
  function currentMember(room) {
    if (!room.state) return null;
    const seat = rules.currentSeat(room.state);
    return room.seats.find((m) => m && m.seat === seat) || null;
  }

  /** Apps from before the six-armed board or online Snakes & Ladders cannot show them, so they never get into such a match. */
  function canShow(session, room) {
    const ws = session.ws || {};
    return (room.player_count <= 4 || !!ws.six_arms) && (!room.snakes_game || !!ws.snakes_ladders);
  }
  /** The room flag of the game a player asked for; none means Classic. */
  function gameFlags(msg, count) {
    if (count > 4) live.requireOn("six_players");
    if (msg.snakes_game) live.requireOn("snakes_online");
    if (msg.snakes_game) {
      if (count > 4) throw Error("INVALID_PLAYER_COUNT");
      return { snakes_game: true };
    }
    if (msg.team && count === 4) return { team: true };
    if (msg.quick_game) return { quick_game: true };
    return msg.kill_game ? { kill_game: true } : {};
  }
  /** The entry a player asked for in a quick match, once they may play for it; 0 is a free match. */
  function checkedEntry(session, msg) {
    const entry = Number(msg.entry || 0);
    if (entry === 0) return 0;
    live.requireOn("coin_tables");
    if (!COIN_ENTRIES.includes(entry) || msg.team) throw Error("INVALID_ENTRY");
    const account = session.account_id && accounts.get(session.account_id);
    if (!account) throw Error("ENTRY_SIGN_IN");
    // The app books every entry and prize before the next one, so none can be skipped.
    if ((account.coin_moves || []).length) {
      sendAccount(account.id);
      throw Error("COINS_NOT_READY");
    }
    return entry;
  }
  /** Coins for the player's app to add or take off, kept in the account until it has. */
  function addCoinMove(accountId, move) {
    const account = accounts.get(accountId);
    if (!account || !move.coins) return;
    account.coin_moves = [...(account.coin_moves || []).filter((x) => x.id !== move.id), move].slice(-50);
  }
  function sendAccount(accountId) {
    const account = accounts.get(accountId);
    if (account) sendTo(sessionForAccount(accountId), { type: "ACCOUNT", account: accountView(account) });
  }
  /** To those of them who are here. */
  function sendAccounts(accountIds) {
    const who = new Set(accountIds);
    if (who.size) for (const p of [...players.values()]) if (who.has(p.account_id) && p.connected) sendAccount(p.account_id);
  }
  function makeRoom(count, extra = {}) {
    if (!rules.PLAYER_COUNTS.includes(count)) throw Error("INVALID_PLAYER_COUNT");
    let joinCode = roomCode();
    while ([...rooms.values()].some((r) => r.code === joinCode)) joinCode = roomCode();
    const room = { id: id(), code: joinCode, status: "LOBBY", player_count: count, host_id: null, seats: Array(count).fill(null), match_id: null, state: null, action_results: new Map(), created_at: clock(), turn_deadline: null, ...extra };
    rooms.set(room.id, room);
    return room;
  }
  function seatPlayer(room, session, ready) {
    const seat = rules.seatsFor(room.player_count).find((s) => !room.seats.some((m) => m && m.seat === s));
    const slot = room.seats.findIndex((m) => m === null);
    if (slot < 0 || seat === undefined) throw Error("ROOM_UNAVAILABLE");
    room.seats[slot] = { id: session.id, account_id: session.account_id, seat, ready, idle_turns: 0 };
    session.room_id = room.id;
    session.watching = null;
    session.seat = seat;
    if (!room.host_id) room.host_id = session.id;
  }
  function removeFromRoom(session, room) {
    const slot = room.seats.findIndex((m) => m && m.id === session.id);
    const member = slot >= 0 ? room.seats[slot] : null;
    if (slot >= 0 && room.status !== "PLAYING") room.seats[slot] = null;
    session.room_id = null;
    session.seat = null;
    if (room.status === "PLAYING") return;
    if (!humans(room).length) { closeBotRoom(room); return; }
    if (room.host_id === session.id) room.host_id = humans(room)[0].id;
    // Team Up: when one of two friends searching together leaves, the other one stops
    // searching and waits for a partner again (the search is for the pair, not one player).
    if (member && member.party && room.quick && room.status === "LOBBY") {
      const left = partyMembers(room, member.party);
      if (left.length) { backToParty(room, left, "PARTNER_LEFT", left[0].id); return; }
    }
    sendRoom(room);
  }

  // --- bots ----------------------------------------------------------------
  // When a quick match has waited BOT_FILL_MS without filling, bots take the empty
  // seats. A bot is a server-side session that is always connected; it rolls and
  // moves after a short pause, choosing pawns with bot.js. Bots never join friends'
  // rooms, parties or tournaments.
  function isBot(m) { const p = m && players.get(m.id); return !!(p && p.bot); }
  function humans(room) { return room.seats.filter((m) => m && !isBot(m)); }
  function pause([min, max]) { return min + (max > min ? randomInt(max - min + 1) : 0); }
  function newBot(room) {
    const used = new Set(room.seats.filter(Boolean).map((m) => (players.get(m.id) || {}).name));
    const free = BOT_NAMES.map((n) => n + " (Bot)").filter((n) => !used.has(n));
    const name = free.length ? free[randomInt(free.length)] : "Bot";
    const session = { id: "bot-" + id(), token: null, token_hash: sha256(crypto.randomBytes(16).toString("hex")), name, account_id: null, ws: null, connected: true, room_id: null, seat: null, disconnected_at: clock(), bot: true, look: BOT_LOOKS[randomInt(BOT_LOOKS.length)], avatar: AVATARS[randomInt(AVATARS.length)] };
    players.set(session.id, session);
    return session;
  }
  /** When bots fill this quick search, or null if they never will. */
  function botFillAt(room) {
    if (!BOT_FILL_MS || room.status !== "LOBBY" || !room.quick || room.tournament_id || room.party_lobby) return null;
    return (room.search_started_at ?? room.created_at) + BOT_FILL_MS;
  }
  /** Bots take every empty seat and the match starts. */
  function fillWithBots(room) {
    while (room.seats.some((m) => !m)) seatPlayer(room, newBot(room), true);
    if (room.team) arrangeTeamSeats(room);
    if (isBot(findMember(room, room.host_id))) room.host_id = humans(room)[0].id;
    for (const m of room.seats) m.ready = true;
    startMatch(room);
  }
  /** A lobby left with only bots closes. */
  function closeBotRoom(room) {
    for (let i = 0; i < room.seats.length; i++) {
      const m = room.seats[i];
      if (!m) continue;
      const p = players.get(m.id);
      if (p && p.bot) dropSession(p);
      room.seats[i] = null;
    }
    rooms.delete(room.id);
  }
  /** Bots whose room is gone or finished with them are forgotten. */
  function dropFreeBots() {
    for (const p of [...players.values()]) {
      if (!p.bot) continue;
      const room = rooms.get(p.room_id);
      if (!room || !findMember(room, p.id)) dropSession(p);
    }
  }
  /** Schedules the bot's next step when the match now waits on a bot. */
  function planBot(room, events, now = clock()) {
    room.bot_due = null;
    if (room.status !== "PLAYING" || !room.state || room.state.phase === 2) return;
    const member = room.seats.find((m) => m && m.seat === rules.currentSeat(room.state));
    if (!isBot(member)) return;
    const shown = ANIMATION_GRACE ? animationMs(events) : 0;
    room.bot_due = now + shown + pause(room.state.phase === 1 ? BOT_MOVE_MS : BOT_ROLL_MS);
  }
  /** Plays the bot's roll or move once its pause is over. */
  function botStep(room, now) {
    if (room.bot_due == null || now < room.bot_due) return;
    const member = room.seats.find((m) => m && m.seat === rules.currentSeat(room.state));
    if (!isBot(member)) { room.bot_due = null; return; }
    member.idle_turns = 0;
    const state = room.state;
    applyEvents(room, state.phase === 0 ? rules.applyRoll(state, rollDie()) : rules.applyMove(state, bot.chooseMove(state)));
  }
  /** True when every player still racing is a bot (the people finished or left). */
  function onlyBotsLeft(room) {
    return room.seats.some(isBot) && !room.seats.some((m) => m && !isBot(m) && !rules.isOut(room.state, m.seat));
  }

  // --- Team Up with a friend ---------------------------------------------
  // Two friends make a party (a private Team Up room for two, joined by code), then search
  // together. They always sit on the same team (opposite seats) and the other team is
  // filled by random players, or by another pair searching the same way.
  const TEAM_SEATS = [[0, 2], [1, 3]];
  function occupants(room) { return room.seats.filter(Boolean); }
  /** True when any of these players and someone seated in the room blocked one another: no random match then. */
  function hasBlocks(sessions, room) {
    return occupants(room).some((m) => { const p = players.get(m.id); return p && sessions.some((s) => friends.blockedBetween(s, p)); });
  }
  function partyMembers(room, partyId) { return partyId ? room.seats.filter((m) => m && m.party === partyId) : []; }
  /** True while every seated player is connected and in this room. */
  function everyoneHere(room) {
    return room.seats.every((m) => { if (!m) return true; const p = players.get(m.id); return !!(p && p.connected && p.room_id === room.id); });
  }
  /** Seats a Team Up lobby so each pair of friends shares a team; solo players take the other seats. */
  function arrangeTeamSeats(room) {
    const members = occupants(room);
    const groups = new Map();
    for (const m of members) if (m.party) groups.set(m.party, [...(groups.get(m.party) || []), m]);
    const together = (pair) => pair[0].seat % 2 === pair[1].seat % 2;
    // A pair that already sits together keeps its team.
    const pairs = [...groups.values()].filter((g) => g.length === 2).sort((a, b) => together(b) - together(a));
    const taken = new Set();
    const seatOf = new Map();
    for (const pair of pairs) {
      let team = together(pair) && !taken.has(TEAM_SEATS[pair[0].seat % 2][0]) ? pair[0].seat % 2 : -1;
      if (team < 0) team = TEAM_SEATS.findIndex((seats) => seats.every((s) => !taken.has(s)));
      if (team < 0) throw Error("ROOM_UNAVAILABLE");
      const seats = TEAM_SEATS[team];
      const first = pair.find((m) => seats.includes(m.seat)) || pair[0];
      const second = pair.find((m) => m !== first);
      const firstSeat = seats.includes(first.seat) ? first.seat : seats[0];
      seatOf.set(first, firstSeat);
      seatOf.set(second, seats.find((s) => s !== firstSeat));
      for (const s of seats) taken.add(s);
    }
    for (const m of members.filter((x) => !seatOf.has(x)).sort((a, b) => a.seat - b.seat)) {
      const seat = taken.has(m.seat) ? rules.seatsFor(room.player_count).find((s) => !taken.has(s)) : m.seat;
      seatOf.set(m, seat);
      taken.add(seat);
    }
    room.seats = rules.seatsFor(room.player_count).map((seat) => {
      const m = members.find((x) => seatOf.get(x) === seat) || null;
      if (m) {
        m.seat = seat;
        const p = players.get(m.id);
        if (p && p.room_id === room.id) p.seat = seat;
      }
      return m;
    });
  }
  /** Moves seated players from one lobby to another, keeping their party. */
  function moveMembers(members, from, to) {
    for (const m of members) {
      const slot = from.seats.indexOf(m);
      if (slot >= 0) from.seats[slot] = null;
      const p = players.get(m.id);
      if (!p) continue;
      seatPlayer(to, p, true);
      findMember(to, p.id).party = m.party;
    }
    if (from.seats.every((m) => !m)) rooms.delete(from.id);
    else if (!findMember(from, from.host_id)) from.host_id = from.seats.find(Boolean).id;
    if (to.team) arrangeTeamSeats(to);
  }
  /** Stops a pair's search: they wait together (or the one left waits for a partner) in a party room. */
  function backToParty(room, members, reason, hostId) {
    let lobby = room;
    if (occupants(room).length === members.length) Object.assign(room, { quick: false, party_lobby: true, created_at: clock() });
    else { lobby = makeRoom(4, { team: true, party_lobby: true }); moveMembers(members, room, lobby); }
    lobby.host_id = findMember(lobby, hostId) ? hostId : occupants(lobby)[0].id;
    arrangeTeamSeats(lobby);
    sendRoom(lobby);
    // Random players who were searching with them keep searching.
    if (lobby !== room && rooms.has(room.id)) sendRoom(room);
    for (const m of members) sendTo(players.get(m.id), { type: "PARTY_UPDATE", reason, room: snapshot(lobby) });
    return lobby;
  }
  /** A finished room no longer blocks joining something new. */
  function releaseFinishedRoom(session) {
    const room = rooms.get(session.room_id);
    if (!room) { session.room_id = null; session.seat = null; return; }
    if (room.status === "COMPLETED") removeFromRoom(session, room);
  }
  function requireCasualFree(session) {
    releaseFinishedRoom(session);
    if (session.room_id) throw Error("ALREADY_IN_ROOM");
    if (session.account_id && [...tournaments.values()].some((t) => T.isBusyFor(t, session.account_id))) throw Error("IN_TOURNAMENT");
  }

  /** What a player who is back gets to see of their room. */
  function resync(ws, session, room) {
    send(ws, { type: "RESYNC", room: snapshot(room), ...(own.isOwn(room) && !room.own.opening ? { own: own.seat(room, session) } : {}) });
  }
  /** Coin table: the entries are paid when the match starts, so a search that is cancelled costs nothing. */
  function takeEntries(room) {
    const paying = room.entry ? room.seats.filter((m) => m && m.account_id).map((m) => m.account_id) : [];
    for (const accountId of paying) addCoinMove(accountId, { id: room.match_id + ":entry", kind: "entry", coins: -room.entry });
    if (paying.length) accounts.saveAccounts(...paying);
    return paying;
  }
  /** Starts the match: on its own when it may be, else here. */
  function startMatch(room) {
    monitor.count("started");
    if (room.quick && room.search_started_at) monitor.waited(clock() - room.search_started_at);
    if (own.takes(room)) own.open(room); else startHere(room);
  }
  function startHere(room) {
    room.status = "PLAYING";
    room.match_id = (onlyMatch && room.match_id) || id();
    room.started_at = clock();
    room.state = rules.freshState(rules.seatsFor(room.player_count), { team: !!room.team, quick: !!room.quick_game, kill: !!room.kill_game, snakes: room.snakes_game ? snakes.BOARDS[pickBoard(snakes.BOARDS.length)] : null });
    // A little extra for the apps to open the board.
    setTurnDeadline(room, [{ type: "ROLLED" }], clock(), !!onlyMatch);
    planBot(room, [{ type: "ROLLED" }]);
    for (const m of room.seats) if (m) {
      m.idle_turns = 0;
      const p = players.get(m.id);
      if (!p || !p.connected) m.absent_since = clock();
    }
    // A match on its own opens before its players arrive: nobody is "reconnecting" yet.
    if (onlyMatch) room.join_until = clock() + JOIN_MS;
    const paying = takeEntries(room);
    saver.saveRoom(room, true);
    broadcast(room, { type: "MATCH_STARTED", match_id: room.match_id, sequence: 0 });
    paying.forEach(sendAccount);
    schedulePresence();
  }

  function applyEvents(room, events, extra = {}) {
    // Once only bots are still racing, the match ends with the places as they stand.
    if (room.state.phase !== 2 && onlyBotsLeft(room)) {
      room.state.phase = 2;
      const order = rules.ranking(room.state);
      events.push({ type: "GAME_OVER", winner: order[0], ranking: order });
    }
    room.state.sequence++;
    const message = { type: "MATCH_EVENT", events, sequence: room.state.sequence, ...extra };
    setTurnDeadline(room, events);
    planBot(room, events);
    // Saved before anyone sees it, so no restart can take back a roll the players saw.
    saver.saveRoom(room);
    broadcast(room, message);
    if (room.state.phase === 2) completeMatch(room);
    return message;
  }

  /** `theirs`: the result of a match that was played on its own. The places come from it, all else is counted here. */
  function completeMatch(room, theirs = null) {
    if (theirs) room.state = theirs.final_state;
    const state = room.state;
    const order = rules.ranking(state);
    const bySeat = new Map(room.seats.filter(Boolean).map((m) => [m.seat, m]));
    const result = {
      result_id: id(), match_id: room.match_id, room_id: room.id, mode: room.snakes_game ? "snakes_ladders" : "classic",
      started_at: room.started_at ? new Date(room.started_at).toISOString() : null,
      completed_at: new Date(clock()).toISOString(),
      status: (state.forfeited || []).length > 0 ? "forfeit" : "completed",
      ranking: order,
      players: [...bySeat.values()].map((m) => {
        const p = players.get(m.id);
        return { player_id: m.id, account_id: m.account_id || (p ? p.account_id : null), display_name: p ? p.name : "Player", seat: m.seat, place: order.indexOf(m.seat) + 1, forfeited: (state.forfeited || []).includes(m.seat), ...(p && p.bot ? { bot: true } : {}) };
      }),
      tournament_id: room.tournament_id || null,
      tournament_round: room.tournament_round ?? null,
      final_state: state,
    };
    // Team Up: both partners of the winning team win.
    if (state.team) {
      const winners = rules.winningTeam(state);
      result.team = true;
      result.winning_team = winners;
      for (const row of result.players) { row.team = state.teams[row.seat]; row.won = row.team === winners; }
    }
    // Matches with bots count as games played, but not as wins, so nobody climbs the
    // leaderboard by beating bots. They pay half the coins.
    const withBots = result.players.some((row) => row.bot);
    if (withBots) result.bots = true;
    if (theirs) Object.assign(result, { started_at: theirs.started_at, completed_at: theirs.completed_at });
    // The coins the players were shown at the end.
    const coinFactor = theirs ? theirs.coin_factor || 1 : live.coinFactor();
    if (coinFactor > 1) result.coin_factor = coinFactor;
    for (const row of result.players) row.coins = row.bot ? 0 : coins.coinsForResult(row, !!state.team, withBots) * coinFactor;
    if (room.entry) {
      result.entry = room.entry;
      for (const row of result.players) {
        row.prize = coins.prizeForRow(row, result.players, room.entry);
        if (row.account_id) addCoinMove(row.account_id, { id: room.match_id + ":prize", kind: "prize", coins: row.prize });
      }
    }
    // First of all: should this stop halfway, the match hands its result in again, maybe
    // when the history no longer has it. Its room here stays until then and remembers.
    if (theirs) { room.own.counted = true; saver.saveRoom(room); }
    monitor.count("finished");
    if (result.status === "forfeit") monitor.count("abandoned");
    if (withBots) monitor.count("with_bots");
    history.push(result);
    results.put(resultKey(result), result);
    if (history.length > HISTORY_LIMIT) {
      results.drop(history.slice(0, -HISTORY_LIMIT).map((row) => resultKey(row)));
      history = history.slice(-HISTORY_LIMIT);
    }
    for (const row of result.players) if (row.account_id) {
      accounts.addStats(row.account_id, { games_played: 1, wins: !withBots && (state.team ? row.won : row.place === 1) ? 1 : 0, coins_won: row.coins });
      if ((room.quick || room.tournament_id) && !live.isOff("league")) league.add(row.account_id, row.coins);
    }
    const signedIn = result.players.map((row) => row.account_id).filter(Boolean);
    if (signedIn.length) accounts.saveAccounts(...signedIn);
    room.status = "COMPLETED";
    room.completed_at = clock();
    room.turn_deadline = null;
    room.bot_due = null;
    // Together with the coins and the history above: a restart never pays a match twice.
    saver.saveRoom(room, true);
    broadcast(room, { type: "MATCH_COMPLETED", result: publicResult(result) });
    for (const row of result.players) if (row.account_id) sendAccount(row.account_id);
    if (room.tournament_id) onTournamentMatchDone(room, result);
    schedulePresence();
  }
  /** A match on its own is over. Called again for the same one it changes nothing. */
  function finishOwn(room, theirs) {
    if (!room.own.counted && !history.some((row) => row.match_id === theirs.match_id)) {
      for (const ms of theirs.roll_ms || []) { ownLatency.add(ms); monitor.ownRoll(ms); }
      for (const what of ["dropped", "back", "errors", "own_restarts"]) if (theirs.counts && theirs.counts[what]) monitor.count(what, theirs.counts[what]);
      monitor.count("own_finished");
      completeMatch(room, theirs);
      return;
    }
    // Counted before a restart, but the room was not saved any more.
    Object.assign(room, { state: theirs.final_state, status: "COMPLETED", completed_at: clock() });
    saver.saveRoom(room, true);
  }
  /** A match on its own that no longer exists and never sent a result: entries go back, everyone is free. */
  function ownLost(room) {
    console.error("match on its own is gone:", room.match_id);
    monitor.count("own_lost");
    dropMatch(room, !room.own.counted);
  }
  /** Ends a match that cannot be finished: everyone is free, and their entries go back. */
  function dropMatch(room, refund) {
    const entered = room.entry && refund ? room.seats.filter((m) => m && m.account_id).map((m) => m.account_id) : [];
    // Stopped while it was being counted: once a prize is out, nothing goes back.
    const prizeOut = entered.some((accountId) => ((accounts.get(accountId) || {}).coin_moves || []).some((x) => x.id === room.match_id + ":prize"));
    const paid = prizeOut ? [] : entered;
    for (const accountId of paid) addCoinMove(accountId, { id: room.match_id + ":back", kind: "refund", coins: room.entry });
    if (paid.length) accounts.saveAccounts(...paid);
    closeRoom(room, "MATCH_LOST");
    paid.forEach(sendAccount);
    schedulePresence();
  }
  function closeRoom(room, reason) {
    for (const m of room.seats) if (m) {
      const p = players.get(m.id);
      if (p && p.room_id === room.id) { p.room_id = null; p.seat = null; sendTo(p, { type: "ROOM_CLOSED", reason }); }
    }
    rooms.delete(room.id);
  }
  function publicResult(result) {
    const { final_state, ...rest } = result;
    return { ...rest, players: rest.players.map(({ account_id, ...p }) => p) };
  }

  /** A player gives up the match, wherever it is played. */
  function leaveMatch(room, playerId) {
    if (own.isOwn(room)) own.leave(room, playerId); else forfeitSeat(room, findMember(room, playerId), "left");
  }
  function forfeitSeat(room, member, reason) {
    if (room.status !== "PLAYING" || room.state.phase === 2) return;
    // A finished player keeps their place; in Team Up a finished partner who is still
    // helping can leave too (they just stop helping).
    if (rules.isOut(room.state, member.seat)) return;
    const events = rules.forfeit(room.state, member.seat);
    events[0].reason = reason;
    applyEvents(room, events);
  }

  // --- tournaments -------------------------------------------------------
  // Cups run on the times their admin set. When a round opens, each match waits for both
  // players to press READY (TOURNAMENT_READY); the room opens once both are ready. A player
  // who has not pressed READY when the check-in time runs out loses by walkover.
  // Prizes are in-game coins the admin set for the cup.
  function ensureQuickCup() {
    if (!autoTournaments) return;
    const open = [...tournaments.values()].some((t) => t.auto && t.status === "REGISTRATION");
    if (open) return;
    const number = [...tournaments.values()].filter((t) => t.auto).length + 1;
    const t = T.createTournament({ name: "Quick Cup #" + number, capacity: 4, auto: true }, clock());
    tournaments.set(t.id, t);
    persistTournaments();
  }
  /** Room id -> how many people are watching it. */
  function viewerCounts() {
    const counts = new Map();
    for (const p of players.values()) if (p.watching && p.connected) counts.set(p.watching, (counts.get(p.watching) || 0) + 1);
    return counts;
  }
  function tournamentDetail(t, accountId, counts = viewerCounts()) {
    return { ...T.detail(t, accountId, counts), unread_messages: accountId ? unreadFor(t, accountId, false) : 0 };
  }
  /** Entrants who are online, and anyone looking at this cup's bracket. */
  function tournamentAudience(t) {
    const out = new Set();
    for (const e of t.entrants) { const p = sessionForAccount(e.account_id); if (p && p.connected) out.add(p); }
    for (const p of players.values()) if (p.connected && p.viewing_tournament === t.id) out.add(p);
    return [...out];
  }
  function notifyTournament(t) {
    const counts = viewerCounts();
    for (const p of tournamentAudience(t)) sendTo(p, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, p.account_id, counts) });
  }
  /** Tells both players that their match is open and they should press READY. */
  function callPlayers(t, match) {
    for (const accountId of match.players) {
      const p = sessionForAccount(accountId);
      if (!p) continue;
      const opponent = match.players.find((x) => x && x !== accountId);
      sendTo(p, {
        type: "TOURNAMENT_CALL", tournament_id: t.id, tournament_name: t.name, round: match.round, rounds: t.rounds.length,
        opponent_name: T.nameOf(t, opponent), checkin_deadline: new Date(match.checkin_deadline).toISOString(),
        checkin_ms_left: Math.max(0, match.checkin_deadline - clock()),
      });
    }
  }
  /** Opens every match whose time has come, plays walkovers, and starts matches where both are ready. */
  function tournamentTick(t, now = clock()) {
    let changed = false;
    for (let guard = 0; guard < 64 && t.status === "IN_PROGRESS"; guard++) {
      const opened = T.openDue(t, now, CHECKIN_MS);
      for (const match of opened) callPlayers(t, match);
      const expired = T.expiredCheckins(t, now);
      for (const match of expired) T.resolveNoShow(t, match, now);
      if (!opened.length && !expired.length) break;
      changed = true;
    }
    if (changed) {
      persistTournaments();
      if (t.status === "COMPLETED") finishTournament(t);
      notifyTournament(t);
    }
  }
  function startTournament(t) {
    T.start(t, clock(), randomInt);
    persistTournaments();
    if (t.status === "COMPLETED") finishTournament(t);
    tournamentTick(t);
    notifyTournament(t);
    ensureQuickCup();
  }
  function cancelTournament(t, reason, by) {
    T.cancel(t, reason, by, clock());
    persistTournaments();
    notifyTournament(t);
  }
  function launchTournamentMatch(t, match) {
    const room = makeRoom(2, { tournament_id: t.id, tournament_round: match.round, tournament_match: match.index });
    for (const accountId of match.players) {
      let session = sessionForAccount(accountId);
      if (!session) session = newSession(T.nameOf(t, accountId) || "Player", accountId);
      if (session.room_id) {
        const old = rooms.get(session.room_id);
        if (old && old.status !== "PLAYING") removeFromRoom(session, old);
        else if (old) continue; // should not happen: a ready player cannot start a casual match
      }
      seatPlayer(room, session, true);
    }
    if (room.seats.some((m) => !m)) {
      for (const m of room.seats) if (m) { const p = players.get(m.id); if (p) { p.room_id = null; p.seat = null; } }
      rooms.delete(room.id);
      return;
    }
    match.status = "PLAYING";
    match.room_id = room.id;
    startMatch(room);
    match.match_id = room.match_id;
    persistTournaments();
  }
  function onTournamentMatchDone(room, result) {
    const t = tournaments.get(room.tournament_id);
    if (!t || t.status !== "IN_PROGRESS") return;
    const winnerRow = result.players.find((p) => p.place === 1);
    const winnerAccount = winnerRow && winnerRow.account_id;
    T.recordResult(t, room.tournament_round, room.tournament_match, winnerAccount, result.status, clock());
    persistTournaments();
    if (t.status === "COMPLETED") finishTournament(t);
    tournamentTick(t);
    notifyTournament(t);
  }
  /** Stats, cup points and prizes once the cup has a result. */
  function finishTournament(t) {
    if (t.finished) return;
    t.finished = true;
    t.points = T.computePoints(t);
    for (const e of t.entrants) {
      accounts.addStats(e.account_id, { tournaments_played: 1, tournament_wins: e.account_id === t.champion ? 1 : 0, cup_points: t.points[e.account_id] || 0 });
    }
    // Coin prizes count on the leaderboard at once and wait in the player's account until
    // their app adds them to their coins (CLAIM_CUP_PRIZES), even if they are offline now.
    t.prizes = T.computePrizes(t);
    for (const [accountId, amount] of Object.entries(t.prizes)) {
      const account = accounts.get(accountId);
      if (!account) continue;
      accounts.addStats(accountId, { coins_won: amount, cup_prizes: amount });
      const place = accountId === t.champion ? "champion" : accountId === t.runner_up ? "runner_up" : "semi_finalist";
      account.cup_prize_inbox = [...(account.cup_prize_inbox || []), { tournament_id: t.id, tournament_name: t.name, coins: amount, place }].slice(-50);
    }
    accounts.saveAccounts(...t.entrants.map((e) => e.account_id), ...Object.keys(t.prizes));
    persistTournaments();
    for (const e of t.entrants) {
      const p = sessionForAccount(e.account_id);
      if (p && p.connected) sendTo(p, { type: "ACCOUNT", account: accountView(accounts.get(e.account_id)) });
    }
  }
  function resumeTournamentsAfterRestart() {
    for (const t of tournaments.values()) {
      if (t.status === "COMPLETED" && !t.finished) finishTournament(t);
      if (t.status !== "IN_PROGRESS") continue;
      for (const round of t.rounds) for (const match of round) if (match.status === "PLAYING") {
        const room = rooms.get(match.room_id);
        if (room && room.status === "PLAYING" && room.tournament_id === t.id) continue; // restored with the server
        // Both had pressed READY: their match starts again.
        match.room_id = null;
        t.audit.push({ at: clock(), action: "MATCH_RESTARTED_AFTER_SERVER_RESTART", round: match.round, index: match.index });
        launchTournamentMatch(t, match);
      }
      tournamentTick(t);
    }
    persistTournaments();
  }

  // --- account binding ---------------------------------------------------
  /** Attaches a signed-in account to this connection, merging with an existing session for it. */
  function bindAccount(ws, session, account) {
    const existing = sessionForAccount(account.id);
    if (existing && existing !== session) {
      if (existing.room_id && session.room_id) throw Error("ACCOUNT_IN_USE");
      if (existing.room_id) {
        // Continue the account's room/match on this device.
        if (existing.ws && existing.ws !== ws) { send(existing.ws, { type: "SESSION_REPLACED" }); existing.ws.close(); }
        existing.ws = ws;
        existing.connected = true;
        ws.player = existing;
        dropSession(session);
        existing.name = account.display_name;
        return existing;
      }
      if (existing.ws && existing.ws !== ws && existing.connected) { send(existing.ws, { type: "SESSION_REPLACED" }); existing.ws.close(); }
      dropSession(existing);
    }
    session.account_id = account.id;
    session.name = account.display_name;
    return session;
  }
  function linkGuestHistory(session, accountId) {
    let changed = false;
    for (const row of history) for (const p of row.players) {
      if (p.player_id === session.id && !p.account_id) {
        p.account_id = accountId;
        accounts.addStats(accountId, { games_played: 1, wins: !row.bots && (row.team ? p.won : p.place === 1) ? 1 : 0, coins_won: coins.coinsForResult(p, !!row.team, !!row.bots) * (row.coin_factor || 1) });
        changed = true;
        results.put(resultKey(row), row);
      }
    }
    if (changed) accounts.saveAccounts(accountId);
  }
  /** Throws when the account cannot be deleted right now. */
  function checkDeletable(accountId) {
    if (!accounts.get(accountId)) throw Error("NOT_SIGNED_IN");
    const session = sessionForAccount(accountId);
    const room = session && rooms.get(session.room_id);
    if (room && room.status === "PLAYING") throw Error("DELETE_IN_MATCH");
  }
  /**
   * Deletes an account for good: sign-in details, sessions, stats, cloud save and cup messages.
   * Matches and cups it shared with other players stay for them, without its name or id.
   * The app that was signed in carries on as a guest.
   */
  function deleteAccount(accountId) {
    checkDeletable(accountId);
    const session = sessionForAccount(accountId);
    if (session) {
      const room = rooms.get(session.room_id);
      if (room) { removeFromRoom(session, room); sendTo(session, { type: "LEFT_ROOM" }); }
    }
    // Guest games played on the same connection (before signing up or after signing out) are theirs too.
    const playerIds = new Set(session ? [session.id] : []);
    for (const row of history) for (const p of row.players) if (p.account_id === accountId) playerIds.add(p.player_id);
    for (const row of history) for (const p of row.players) {
      if (p.account_id !== accountId && (p.account_id || !playerIds.has(p.player_id))) continue;
      p.account_id = null;
      p.player_id = "deleted-" + id();
      p.display_name = DELETED_NAME;
    }
    results.sync(historyMap());
    // A match they left that others still play must not record them when it ends.
    for (const room of rooms.values()) for (const m of room.seats) if (m && m.account_id === accountId) m.account_id = null;
    const ghostId = "deleted-" + id();
    const touched = [];
    for (const [key, t] of tournaments) {
      if (!JSON.stringify(t).includes(accountId)) continue;
      const cleaned = T.removeAccount(t, accountId, ghostId, DELETED_NAME);
      tournaments.set(key, cleaned);
      touched.push(cleaned);
    }
    if (touched.length) persistTournaments();
    if (store.loadItem("cloud", accountId) !== null) store.saveItems("cloud", [], [accountId]);
    for (const [key, p] of socialPending) if (p.link_account_id === accountId || (p.result && p.result.account_id === accountId)) socialPending.delete(key);
    friends.removeAccount(accountId, playerIds, DELETED_NAME);
    league.removeAccount(accountId);
    accounts.remove(accountId);
    backup(true); // They must not live on in yesterday's copy.
    if (session) {
      session.account_id = null;
      session.name = safeDisplayName("");
      sendTo(session, { type: "ACCOUNT_DELETED", player_id: session.id });
    }
    saver.saveAll();
    for (const t of touched) notifyTournament(t);
    schedulePresence();
  }
  function sendAuth(ws, session, token, extra = {}) {
    ensureToken(session);
    const account = accounts.get(session.account_id);
    send(ws, { type: "AUTH_OK", player_id: session.id, reconnect_token: session.token, session_token: token, account: accountView(account), ...extra });
    afterIdentity(ws, session);
  }
  function afterIdentity(ws, session) {
    const room = rooms.get(session.room_id);
    if (own.isOwn(room)) {
      if (ws.match_rooms) resync(ws, session, room);
    } else if (room) {
      const m = findMember(room, session.id);
      if (m) {
        if (room.status === "PLAYING" && m.absent_since != null) {
          latency.count("rejoins");
          if (!onlyMatch || m.arrived) happened(room, "back"); // entering a match on its own for the first time is no return
        }
        m.absent_since = null;
        if (onlyMatch) m.arrived = true;
        // Back on their own turn: a fresh full timer, so they can take it themselves.
        if (room.status === "PLAYING" && room.state.phase !== 2 && currentMember(room) === m) {
          room.turn_deadline = Math.max(room.turn_deadline || 0, clock() + phaseMs(room.state));
        }
      }
      sendRoom(room);
      send(ws, { type: "RESYNC", room: snapshot(room) });
    }
    saver.sessionChanged(session);
    greetPresence(session);
    if (session.account_id) {
      for (const t of tournaments.values()) if (T.isActiveFor(t, session.account_id)) send(ws, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, session.account_id) });
    }
    schedulePresence();
  }

  // --- messages ----------------------------------------------------------
  async function handle(ws, msg) {
    if (!msg || typeof msg.type !== "string") return fail(ws, "BAD_MESSAGE");
    const ip = ws.clientIp || "unknown";
    if (rateLimits) {
      const who = ws.player && !IP_LIMITED.has(msg.type) ? "player:" + ws.player.id : "ip:" + ip;
      // Voice frames are limited per player in chat.js, so they do not use up the shared budgets.
      if (!(ws.player && msg.type === "VOICE_DATA") && !consumeRateLimit(ip + ":ALL", 1200, 10_000)) return fail(ws, "RATE_LIMITED");
      if (ws.player && msg.type !== "VOICE_DATA" && !consumeRateLimit("player:" + ws.player.id + ":ALL", 120, 10_000)) return fail(ws, "RATE_LIMITED");
      // One room cannot keep the server busy for all others. Rolls, moves and keep-alives always pass.
      if (ws.player && ws.player.room_id && !ROOM_FREE.has(msg.type) && !consumeRateLimit("room:" + ws.player.room_id, 300, 10_000)) return fail(ws, "RATE_LIMITED", { request: msg.type });
      const [limit, windowMs] = RATE_WINDOWS[msg.type] || RATE_WINDOWS.DEFAULT;
      if (!consumeRateLimit(who + ":" + msg.type, limit, windowMs)) return fail(ws, "RATE_LIMITED", { request: msg.type });
    }
    try {
      if (msg.type === "HELLO") return hello(ws, msg);
      const session = ws.player;
      if (!session) return fail(ws, "AUTH_REQUIRED");
      const handler = onlyMatch && !onlyMatch.commands.has(msg.type) ? null : COMMANDS[msg.type];
      if (!handler) return fail(ws, "UNKNOWN_COMMAND");
      await handler(ws, session, msg);
    } catch (e) {
      const about = { request: msg.type };
      // Which action it was, so the app can match the answer to the tap it is waiting for.
      if (typeof msg.action_id === "string" && ACTION_ID.test(msg.action_id)) about.action_id = msg.action_id;
      const reason = String((e && e.message) || "");
      // Codes are answers ("not your turn"); anything else is a mistake in here.
      if (/^[A-Z][A-Z0-9_]*$/.test(reason)) return fail(ws, reason, about);
      const room = ws.player && rooms.get(ws.player.room_id);
      if (onlyMatch && room) happened(room, "errors");
      monitor.error("request", e, { ...about, request: Object.hasOwn(COMMANDS, msg.type) ? msg.type : "HELLO", match_id: room ? room.match_id : null });
      fail(ws, "REQUEST_FAILED", about);
    }
  }

  function hello(ws, msg) {
    let session = null;
    let authError = null;
    if (onlyMatch) {
      // The ticket for a seat works like a guest's reconnect token: only its hash is kept here.
      session = players.get(tokens.get(sha256(String(msg.reconnect_token || ""))));
      if (!session || session.bot) {
        fail(ws, "TICKET_INVALID");
        ws.close(4401, "TICKET_INVALID");
        return;
      }
      session.token = msg.reconnect_token;
    } else if (msg.session_token) {
      const account = accounts.resolveSession(msg.session_token);
      if (account) {
        session = sessionForAccount(account.id);
        if (!session) session = newSession(account.display_name, account.id);
        session.name = account.display_name;
      } else authError = "SESSION_EXPIRED";
    }
    if (!session && !onlyMatch && typeof msg.reconnect_token === "string") {
      const existing = players.get(tokens.get(sha256(msg.reconnect_token)));
      if (existing && !existing.account_id) {
        session = existing;
        session.token = msg.reconnect_token;
        session.name = safeDisplayName(msg.display_name || existing.name);
      }
    }
    if (!session) session = newSession(safeDisplayName(msg.display_name));
    ensureToken(session);
    if (session.ws && session.ws !== ws && session.connected) { send(session.ws, { type: "SESSION_REPLACED" }); session.ws.close(); }
    session.ws = ws;
    session.connected = true;
    ws.player = session;
    league.roll();
    ws.six_arms = msg.six_arms === true;
    ws.snakes_ladders = msg.snakes_ladders === true;
    ws.match_rooms = msg.match_rooms === true;
    // An older app, signed in on another device, cannot go to a match on its own.
    const room = rooms.get(session.room_id);
    const reachable = !!room && (ws.match_rooms || !own.isOwn(room));
    send(ws, {
      type: "WELCOME", player_id: session.id, reconnect_token: session.token, protocol_version: PROTOCOL_VERSION,
      account: accountView(accounts.get(session.account_id)), auth_error: authError,
      in_room: reachable,
      // First time back in a match that was taken over from before a restart.
      ...(session.restored && room && room.status === "PLAYING" && !room.own ? { restarted: true } : {}),
      turn_timeout_ms: ROLL_MS, roll_timeout_ms: ROLL_MS, move_timeout_ms: MOVE_MS, rejoin_grace_ms: RECONNECT_MS, coin_entries: coinEntries(), live_settings: live.view(), social_sign_in: social ? social.providers : [], server_time: new Date(clock()).toISOString(),
    });
    session.restored = false;
    afterIdentity(ws, session);
  }

  const COMMANDS = {
    async REGISTER(ws, session, msg) {
      const name = safeDisplayName(msg.display_name || session.name);
      const account = await accounts.register(msg.email, msg.password, name);
      const current = bindAccount(ws, ws.player || session, account);
      linkGuestHistory(current, account.id);
      sendAuth(ws, current, accounts.createSession(account.id));
    },
    async LOGIN(ws, session, msg) {
      const email = String(msg.email || "").trim().toLowerCase();
      if (rateLimits && !consumeRateLimit("login:" + email, 10, 15 * 60_000)) throw Error("RATE_LIMITED");
      const account = await accounts.login(msg.email, msg.password);
      const current = bindAccount(ws, ws.player || session, account);
      sendAuth(ws, current, accounts.createSession(account.id));
    },
    /** Email and password in one step: signs in, or creates the account if the email is new. */
    async EMAIL_CONTINUE(ws, session, msg) {
      const email = String(msg.email || "").trim().toLowerCase();
      if (rateLimits && !consumeRateLimit("login:" + email, 10, 15 * 60_000)) throw Error("RATE_LIMITED");
      const { account, created } = await accounts.continueWithEmail(msg.email, msg.password, safeDisplayName(msg.display_name || session.name));
      const current = bindAccount(ws, ws.player || session, account);
      if (created) linkGuestHistory(current, account.id);
      sendAuth(ws, current, accounts.createSession(account.id), { new_account: created });
    },
    SOCIAL_SIGN_IN_START(ws, session, msg) {
      if (!social) throw Error("SOCIAL_NOT_CONFIGURED");
      // Signing in again with the linked Google account is how its owner confirms deleting it.
      const forDelete = !!msg.delete;
      const link = !!msg.link && !forDelete;
      if ((link || forDelete) && !session.account_id) throw Error("NOT_SIGNED_IN");
      if (forDelete) {
        if (!accounts.get(session.account_id).firebase_uid) throw Error("SOCIAL_NOT_LINKED");
        checkDeletable(session.account_id);
      }
      for (const [key, p] of socialPending) if (p.session_id === session.id) socialPending.delete(key);
      const state = crypto.randomBytes(24).toString("hex");
      // The poll secret goes only to this app over its socket, never into the browser URL,
      // so only this app can collect the result, even after reconnecting as a new session.
      const pollSecret = crypto.randomBytes(24).toString("hex");
      socialPending.set(state, { session_id: session.id, poll_hash: sha256(pollSecret), link_account_id: link ? session.account_id : null, delete_account_id: forDelete ? session.account_id : null, created_at: clock(), result: null });
      send(ws, { type: "SOCIAL_SIGN_IN_URL", url: social.startUrl(state), state, poll_secret: pollSecret, link, providers: social.providers });
    },
    SOCIAL_SIGN_IN_POLL(ws, session, msg) {
      const pending = socialPending.get(String(msg.state || ""));
      const secretOk = pending && typeof msg.poll_secret === "string" && safeEqual(sha256(msg.poll_secret), pending.poll_hash);
      if (!pending || !secretOk || clock() - pending.created_at > SOCIAL_PENDING_TTL_MS) {
        if (pending && secretOk) socialPending.delete(String(msg.state));
        throw Error("SOCIAL_SIGN_IN_EXPIRED");
      }
      if (!pending.result) { send(ws, { type: "SOCIAL_SIGN_IN_WAITING" }); return; }
      socialPending.delete(String(msg.state));
      finishSocialSignIn(ws, session, pending.result);
    },
    UNLINK_SOCIAL(ws, session) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      accounts.unlinkFirebase(session.account_id);
      send(ws, { type: "ACCOUNT", account: accountView(accounts.get(session.account_id)) });
    },
    LOGOUT(ws, session, msg) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      accounts.revokeSession(msg.session_token);
      if (session.phone) push.remove(session.phone);
      session.phone = null;
      session.account_id = null;
      send(ws, { type: "LOGGED_OUT", player_id: session.id });
      const room = rooms.get(session.room_id);
      if (room) sendRoom(room); else schedulePresence();
    },
    /** Deletes a password account. Accounts with Google linked use SOCIAL_SIGN_IN_START { delete: true }. */
    async DELETE_ACCOUNT(ws, session, msg) {
      const accountId = session.account_id;
      if (!accountId) throw Error("NOT_SIGNED_IN");
      const account = accounts.get(accountId);
      if (account.firebase_uid && (social || !account.password_hash)) throw Error("DELETE_WITH_SOCIAL");
      checkDeletable(accountId);
      if (!(await accounts.checkPassword(accountId, msg.password))) throw Error("WRONG_PASSWORD");
      deleteAccount(accountId);
    },
    async CHANGE_PASSWORD(ws, session, msg) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      await accounts.changePassword(session.account_id, msg.old_password, msg.new_password);
      sendAuth(ws, session, accounts.createSession(session.account_id));
    },
    UPDATE_PROFILE(ws, session, msg) {
      const name = safeDisplayName(msg.display_name);
      if (!String(msg.display_name || "").trim()) throw Error("INVALID_NAME");
      session.name = name;
      if (session.account_id) accounts.setDisplayName(session.account_id, name);
      send(ws, { type: "PROFILE_UPDATED", display_name: name, account: accountView(accounts.get(session.account_id)) });
      const room = rooms.get(session.room_id);
      if (room) sendRoom(room); else schedulePresence();
    },
    /** How the player's pawns look to everyone. Only a name: the apps draw the ones they know. */
    SET_LOOK(ws, session, msg) {
      const look = String(msg.look || "");
      if (!LOOK.test(look)) throw Error("INVALID_LOOK");
      // Apps from before avatars send none.
      const avatar = AVATARS.includes(msg.avatar) ? msg.avatar : null;
      if ((session.look || "classic") === look && (session.avatar || null) === avatar) return;
      session.look = look;
      session.avatar = avatar;
      const room = rooms.get(session.room_id);
      if (room) sendRoom(room);
    },
    CLOUD_LOAD(ws, session) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      send(ws, { type: "CLOUD_DATA", save: cloudSave(session.account_id) });
    },
    /** Stores the given slots ("profile", "match"); a slot set to null is cleared. */
    CLOUD_SAVE(ws, session, msg) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      const incoming = msg.save;
      if (!incoming || typeof incoming !== "object" || Array.isArray(incoming)) throw Error("INVALID_SAVE");
      const current = { ...(cloudSave(session.account_id) || {}) };
      let changed = false;
      for (const slot of CLOUD_SLOTS) {
        if (!(slot in incoming)) continue;
        const value = incoming[slot];
        if (value !== null && (typeof value !== "object" || Array.isArray(value))) throw Error("INVALID_SAVE");
        if (value === null) delete current[slot]; else current[slot] = value;
        changed = true;
      }
      if (!changed) throw Error("INVALID_SAVE");
      current.updated_at = new Date(clock()).toISOString();
      if (Buffer.byteLength(JSON.stringify(current)) > CLOUD_SAVE_MAX) throw Error("SAVE_TOO_LARGE");
      store.saveItems("cloud", [[session.account_id, JSON.stringify(current)]], []);
      send(ws, { type: "CLOUD_SAVED", updated_at: current.updated_at, slots: CLOUD_SLOTS.filter((slot) => slot in incoming), request_id: typeof msg.request_id === "string" ? msg.request_id.slice(0, 64) : null });
    },
    ACCOUNT(ws, session) {
      send(ws, { type: "ACCOUNT", account: accountView(accounts.get(session.account_id)) });
    },
    ONLINE_PLAYERS(ws, session) { send(ws, presenceFor()(session)); },
    /**
     * Ranked by coins won online. scope "friends": you and everyone you have finished an
     * online match with. `me` is your own entry and rank (signed-in players on the board).
     */
    LEADERBOARD(ws, session, msg) {
      const meId = session.account_id || null;
      const scope = msg && msg.scope === "friends" ? "friends" : "all";
      let board;
      if (scope === "friends") {
        const people = meId ? [meId, ...coins.playedWith(history, meId)].map((x) => accounts.get(x)).filter(Boolean) : [];
        people.sort((a, b) => String(a.created_at || "").localeCompare(String(b.created_at || "")));
        board = coins.buildLeaderboard(people, meId, 20);
      } else {
        const { top, place, total } = accounts.ranks.byCoins(meId, 20), row = (x, rank) => coins.entry(accounts.get(x) || { id: x, display_name: "Player" }, rank);
        board = { entries: top.map((x, i) => row(x, i + 1)), me: place ? row(meId, place) : null, total };
      }
      send(ws, { type: "LEADERBOARD", scope, entries: board.entries, me: board.me, total: board.total, signed_in: !!meId });
    },
    /** This week's league group. */
    LEAGUE(ws, session) {
      live.requireOn("league");
      send(ws, { type: "LEAGUE", ...league.view(session.account_id || null) });
    },
    LEAGUE_SEEN(ws, session) {
      if (session.account_id) league.seen(session.account_id);
    },
    MY_HISTORY(ws, session) {
      const mine = (p) => p.player_id === session.id || (session.account_id && p.account_id === session.account_id);
      const rows = history.filter((row) => row.players.some(mine)).slice(-20).reverse().map((row) => {
        const me = row.players.find(mine);
        return { match_id: row.match_id, completed_at: row.completed_at, status: row.status, place: me.place, won: me.place === 1, tournament_id: row.tournament_id, players: row.players.map((p) => ({ display_name: p.display_name, place: p.place, forfeited: p.forfeited })) };
      });
      send(ws, { type: "MY_HISTORY", matches: rows });
    },

    CREATE_ROOM(ws, session, msg) {
      requireCasualFree(session);
      const count = Number(msg.player_count || 2);
      // Team Up (2 vs 2) needs four players; Quick mode and 1 Kill Win are everyone for themselves.
      const room = makeRoom(count, gameFlags(msg, count));
      seatPlayer(room, session, true);
      sendRoom(room);
      send(ws, { type: "ROOM_CREATED", room: snapshot(room) });
    },
    JOIN_ROOM(ws, session, msg) {
      requireCasualFree(session);
      const joinCode = String(msg.code || "").trim().toUpperCase();
      if (!/^[A-F0-9]{8}$/.test(joinCode)) throw Error("INVALID_ROOM_CODE");
      const room = [...rooms.values()].find((r) => r.code === joinCode);
      if (!room || room.status !== "LOBBY" || room.tournament_id || room.entry || room.seats.every(Boolean)) throw Error("ROOM_UNAVAILABLE");
      if (!canShow(session, room)) throw Error("UPDATE_NEEDED");
      if (room.party_lobby) {
        // A Team Up party takes one partner, who sits opposite on the same team.
        const host = occupants(room);
        if (host.length !== 1) throw Error("ROOM_UNAVAILABLE");
        seatPlayer(room, session, true);
        findMember(room, session.id).party = host[0].party || room.id;
        arrangeTeamSeats(room);
      } else seatPlayer(room, session, false);
      sendRoom(room);
    },
    QUICK_MATCH(ws, session, msg) {
      requireCasualFree(session);
      const count = Number(msg.player_count || 2);
      if (!rules.PLAYER_COUNTS.includes(count)) throw Error("INVALID_PLAYER_COUNT");
      // Only join a search whose players are all still connected, so nobody is matched with someone who left.
      // Each game (Classic, Team Up, Quick mode, 1 Kill Win, Snakes & Ladders) only matches with players of the same game.
      const flags = gameFlags(msg, count);
      const entry = checkedEntry(session, msg);
      let room = [...rooms.values()].find((r) => r.status === "LOBBY" && r.quick && r.player_count === count && (r.entry || 0) === entry && ["team", "quick_game", "kill_game", "snakes_game"].every((flag) => !!r[flag] === !!flags[flag]) && r.seats.some(Boolean) && r.seats.some((m) => !m) && everyoneHere(r) && !hasBlocks([session], r));
      if (!room) { room = makeRoom(count, { quick: true, search_started_at: clock(), ...flags, ...(entry ? { entry } : {}) }); seatPlayer(room, session, true); }
      else seatPlayer(room, session, true);
      // Quick-match rooms start themselves as soon as every seat is taken.
      if (room.seats.every(Boolean)) {
        for (const m of room.seats) m.ready = true;
        send(ws, { type: "MATCHMAKING_STATUS", status: "MATCH_FOUND", room: snapshot(room) });
        startMatch(room);
        return;
      }
      sendRoom(room);
      send(ws, { type: "MATCHMAKING_STATUS", status: "SEARCHING", room: snapshot(room) });
    },
    /** Team Up with a friend: a private party; the partner joins with its code. */
    CREATE_PARTY(ws, session) {
      requireCasualFree(session);
      const room = makeRoom(4, { team: true, party_lobby: true });
      seatPlayer(room, session, true);
      findMember(room, session.id).party = room.id;
      sendRoom(room);
      send(ws, { type: "ROOM_CREATED", room: snapshot(room) });
    },
    /** Both partners are here: find two opponents (random players, or another pair). */
    PARTY_SEARCH(ws, session) {
      const room = rooms.get(session.room_id);
      const me = room && findMember(room, session.id);
      if (!room || room.status !== "LOBBY" || !room.party_lobby || !me || !me.party) throw Error("NOT_IN_PARTY");
      const pair = partyMembers(room, me.party);
      if (pair.length !== 2 || !everyoneHere(room)) throw Error("PARTNER_NOT_HERE");
      // Join a Team Up search that still has a whole team free (two solo players, or another pair).
      const target = [...rooms.values()].find((r) => r !== room && r.status === "LOBBY" && r.quick && r.team && r.player_count === 4 && !r.tournament_id && occupants(r).length > 0 && occupants(r).length <= 2 && everyoneHere(r) && !hasBlocks(pair.map((m) => players.get(m.id)), r));
      let live = room;
      if (target) { moveMembers(pair, room, target); live = target; }
      else { Object.assign(room, { party_lobby: false, quick: true, search_started_at: clock() }); arrangeTeamSeats(room); }
      if (live.seats.every(Boolean)) {
        for (const m of live.seats) m.ready = true;
        for (const m of pair) sendTo(players.get(m.id), { type: "MATCHMAKING_STATUS", status: "MATCH_FOUND", room: snapshot(live) });
        startMatch(live);
        return;
      }
      sendRoom(live);
      for (const m of pair) sendTo(players.get(m.id), { type: "MATCHMAKING_STATUS", status: "SEARCHING", room: snapshot(live), party: true });
    },
    /** Stops the pair's search; both go back to waiting together. */
    PARTY_CANCEL(ws, session) {
      const room = rooms.get(session.room_id);
      const me = room && findMember(room, session.id);
      if (!room || room.status !== "LOBBY" || !room.quick || !me || !me.party) throw Error("NOT_IN_PARTY");
      backToParty(room, partyMembers(room, me.party), "SEARCH_STOPPED", session.id);
    },
    SET_READY(ws, session, msg) {
      const room = rooms.get(session.room_id);
      if (!room || room.status !== "LOBBY") throw Error("ROOM_NOT_FOUND");
      const member = findMember(room, session.id);
      if (!member) throw Error("ROOM_NOT_FOUND");
      member.ready = !!msg.ready;
      sendRoom(room);
    },
    START_MATCH(ws, session) {
      const room = rooms.get(session.room_id);
      if (!room || room.status !== "LOBBY") throw Error("ROOM_NOT_FOUND");
      if (room.host_id !== session.id) throw Error("HOST_ONLY");
      if (room.seats.some((m) => !m || !m.ready)) throw Error("PLAYERS_NOT_READY");
      startMatch(room);
    },
    /** The phone app may show invites while it is closed: `token` is where Firebase finds it. */
    PUSH_ON(ws, session, msg) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      if (!push.enabled) return;
      push.add(accounts.get(session.account_id), msg.token);
      session.phone = String(msg.token);
    },
    PUSH_OFF(ws, session, msg) {
      // Whoever has the token is that phone, signed in or not.
      push.remove(String(msg.token || ""));
      session.phone = null;
    },
    async INVITE_PLAYER(ws, session, msg) {
      const room = rooms.get(session.room_id);
      if (!room || room.status !== "LOBBY" || room.tournament_id) throw Error("ROOM_NOT_FOUND");
      if (room.seats.every(Boolean) || (room.party_lobby && occupants(room).length >= 2)) throw Error("ROOM_FULL");
      const target = players.get(String(msg.player_id || "")) || (msg.account_id ? sessionForAccount(String(msg.account_id)) : null);
      const invite = { from_name: session.name, room_code: room.code, party: !!room.party_lobby };
      if (!target || !target.connected) {
        const me = accounts.get(session.account_id);
        const friend = accounts.get(target ? target.account_id : String(msg.account_id || ""));
        // Only friends, who both said yes to each other: blocking ends that.
        if (!me || !friend || !(me.friends || []).includes(friend.id) || !push.reaches(friend)) throw Error("PLAYER_OFFLINE");
        const theirRoom = target && rooms.get(target.room_id);
        if (theirRoom && theirRoom.status === "PLAYING") throw Error("PLAYER_BUSY");
        if (!push.mayInvite(me, friend)) throw Error("INVITED_JUST_NOW");
        if (!(await push.invite(friend, invite))) throw Error("INVITE_NOT_DELIVERED");
        send(ws, { type: "INVITE_SENT", player_id: target ? target.id : null, display_name: friend.display_name, on_phone: true });
        return;
      }
      if (target.bot || target === session) throw Error("PLAYER_OFFLINE");
      if (friends.hasBlocked(session, target)) throw Error("UNBLOCK_FIRST");
      if (!friends.relation(session, target)) throw Error("INVITE_FRIENDS_ONLY");
      // They blocked this player: the invite goes nowhere, and the sender is not told.
      if (friends.hasBlocked(target, session)) { send(ws, { type: "INVITE_SENT", player_id: target.id, display_name: target.name }); return; }
      const targetRoom = rooms.get(target.room_id);
      if (targetRoom && targetRoom.status !== "COMPLETED") throw Error("PLAYER_BUSY");
      if (!canShow(target, room)) throw Error("PLAYER_NEEDS_UPDATE");
      sendTo(target, { type: "INVITE", from_player_id: session.id, from_name: session.name, room_code: room.code, player_count: room.player_count, party: !!room.party_lobby });
      send(ws, { type: "INVITE_SENT", player_id: target.id, display_name: target.name });
      // A phone in someone's pocket can stay connected for a while: the app shows the
      // notification only when it is not on the screen.
      if (target.phone && target.account_id && session.account_id && friends.relation(session, target) === "friend"
        && push.mayInvite({ id: session.account_id }, { id: target.account_id })) push.invite(accounts.get(target.account_id), invite, target.phone);
    },
    DECLINE_INVITE(ws, session, msg) {
      const inviter = players.get(String(msg.player_id || ""));
      if (inviter) sendTo(inviter, { type: "INVITE_DECLINED", display_name: session.name });
    },
    /** Keep-alive from the app; the reply lets it notice a dead connection quickly. */
    PING(ws, session, msg) { send(ws, { type: "PONG", t: typeof msg.t === "number" ? msg.t : null }); },
    ROLL_REQUEST(ws, session, msg) { matchAction(ws, session, msg, (state) => rules.applyRoll(state, rollDie())); },
    MOVE_REQUEST(ws, session, msg) { matchAction(ws, session, msg, (state) => rules.applyMove(state, Number(msg.pawn_index))); },
    RESYNC_REQUEST(ws, session) {
      if (!session.room_id && session.watching && rooms.has(session.watching)) {
        send(ws, { type: "RESYNC", room: snapshot(rooms.get(session.watching)), spectator: true });
        return;
      }
      const room = rooms.get(session.room_id);
      if (!room) throw Error("ROOM_NOT_FOUND");
      resync(ws, session, room);
    },
    FORFEIT(ws, session) {
      const room = rooms.get(session.room_id);
      if (!room || room.status !== "PLAYING") throw Error("MATCH_NOT_ACTIVE");
      leaveMatch(room, session.id);
      send(ws, { type: "LEFT_ROOM" });
      session.room_id = null;
      session.seat = null;
      schedulePresence();
    },
    LEAVE_ROOM(ws, session) {
      const room = rooms.get(session.room_id);
      if (room && room.status === "PLAYING") {
        leaveMatch(room, session.id);
        session.room_id = null;
        session.seat = null;
      } else if (room) removeFromRoom(session, room);
      else { session.room_id = null; session.seat = null; }
      send(ws, { type: "LEFT_ROOM" });
      schedulePresence();
    },
    REMATCH(ws, session) {
      const room = rooms.get(session.room_id);
      if (!room || room.status !== "COMPLETED" || room.tournament_id) throw Error("ROOM_NOT_FOUND");
      for (let i = 0; i < room.seats.length; i++) {
        const m = room.seats[i];
        if (!m) continue;
        const p = players.get(m.id);
        if (!p || !p.connected || p.room_id !== room.id) room.seats[i] = null;
        else m.ready = m.id === session.id || !!p.bot;
      }
      if (!findMember(room, room.host_id) || isBot(findMember(room, room.host_id))) room.host_id = session.id;
      Object.assign(room, { status: "LOBBY", state: null, match_id: null, turn_deadline: null, created_at: clock(), action_results: new Map(), quick: false, entry: 0, own: null }); // a rematch is free
      sendRoom(room);
    },

    TOURNAMENT_LIST(ws, session) {
      ensureQuickCup();
      const counts = viewerCounts();
      const list = [...tournaments.values()]
        .filter((t) => t.status !== "CANCELLED" || clock() - (t.completed_at || 0) < 24 * 60 * 60_000)
        .sort((a, b) => (a.status === "COMPLETED") - (b.status === "COMPLETED") || b.created_at - a.created_at)
        .slice(0, 30)
        .map((t) => ({ ...T.summary(t, session.account_id), unread_messages: session.account_id ? unreadFor(t, session.account_id, false) : 0 }));
      // Cup matches being played right now: anyone can watch them.
      const live = [...rooms.values()]
        .filter((r) => r.status === "PLAYING" && r.tournament_id && tournaments.has(r.tournament_id))
        .map((r) => {
          const t = tournaments.get(r.tournament_id);
          return {
            room_id: r.id, tournament_id: t.id, tournament_name: t.name, round: r.tournament_round ?? 0, rounds: t.rounds.length,
            players: r.seats.filter(Boolean).map((m) => { const p = players.get(m.id); return p ? p.name : "Player"; }),
            viewers: counts.get(r.id) || 0,
          };
        });
      send(ws, { type: "TOURNAMENT_LIST", tournaments: list, live, is_admin: isAdmin(session) });
    },
    TOURNAMENT_DETAIL(ws, session, msg) {
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      // Updates to this bracket now reach this player too, until they look at another one.
      session.viewing_tournament = t.id;
      send(ws, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, session.account_id) });
    },
    TOURNAMENT_REGISTER(ws, session, msg) {
      if (!session.account_id) throw Error("ACCOUNT_REQUIRED");
      live.requireOn("cups");
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      if (t.status !== "REGISTRATION") throw Error("REGISTRATION_CLOSED");
      if (T.isEntrant(t, session.account_id)) throw Error("ALREADY_REGISTERED");
      if (t.entrants.length >= t.capacity) throw Error("TOURNAMENT_FULL");
      if (t.approval) {
        // The admin decides who plays.
        T.requestJoin(t, { account_id: session.account_id, display_name: session.name }, clock());
        persistTournaments();
        send(ws, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, session.account_id) });
        notifyAdmins(t);
        return;
      }
      T.register(t, { account_id: session.account_id, display_name: session.name }, clock());
      persistTournaments();
      if (t.entrants.length >= t.capacity && !t.starts_at) startTournament(t);
      else notifyTournament(t);
    },
    TOURNAMENT_WITHDRAW(ws, session, msg) {
      if (!session.account_id) throw Error("ACCOUNT_REQUIRED");
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      if (T.requestStatus(t, session.account_id) === "pending") {
        T.cancelRequest(t, session.account_id, clock());
        persistTournaments();
        send(ws, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, session.account_id) });
        notifyAdmins(t);
        return;
      }
      T.withdraw(t, session.account_id, clock());
      persistTournaments();
      send(ws, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, session.account_id) });
      notifyTournament(t);
    },
    /** READY for an open cup match. The match starts once both players are ready. */
    TOURNAMENT_READY(ws, session, msg) {
      if (!session.account_id) throw Error("ACCOUNT_REQUIRED");
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      if (!T.openMatchFor(t, session.account_id)) throw Error("NO_MATCH_OPEN");
      releaseFinishedRoom(session);
      const room = rooms.get(session.room_id);
      if (room && room.status === "PLAYING") throw Error("ALREADY_IN_ROOM");
      if (room) removeFromRoom(session, room); // a waiting casual room or search is left
      if (session.room_id) { session.room_id = null; session.seat = null; }
      session.watching = null;
      const match = T.checkIn(t, session.account_id, clock());
      if (T.bothCheckedIn(match)) launchTournamentMatch(t, match);
      persistTournaments();
      notifyTournament(t);
      schedulePresence();
    },
    /** The app has booked these entries and prizes in the player's coins. */
    COIN_MOVES_DONE(ws, session, msg) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      const account = accounts.get(session.account_id);
      const done = new Set((Array.isArray(msg.ids) ? msg.ids : []).map(String));
      const left = (account.coin_moves || []).filter((x) => !done.has(x.id));
      if (left.length === (account.coin_moves || []).length) return;
      account.coin_moves = left;
      accounts.saveAccounts(account.id);
    },
    /** The app adds the cup prizes waiting in the account to the player's coins. */
    CLAIM_CUP_PRIZES(ws, session) {
      if (!session.account_id) throw Error("NOT_SIGNED_IN");
      const account = accounts.get(session.account_id);
      const prizes = account.cup_prize_inbox || [];
      account.cup_prize_inbox = [];
      accounts.saveAccounts(account.id);
      send(ws, { type: "CUP_PRIZES", prizes, coins: prizes.reduce((sum, x) => sum + (x.coins || 0), 0) });
      send(ws, { type: "ACCOUNT", account: accountView(account) });
    },
    /**
     * Messages between the admin and one player about a cup. A player writes to the admin;
     * an admin writes to a player who asked to join or plays (account_id).
     */
    CUP_MESSAGE_SEND(ws, session, msg) {
      if (!session.account_id) throw Error("ACCOUNT_REQUIRED");
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      const fromAdmin = isAdmin(session) && !!msg.account_id && msg.account_id !== session.account_id;
      const playerId = fromAdmin ? String(msg.account_id) : session.account_id;
      if (!cupMember(t, playerId)) throw Error("NOT_IN_CUP");
      const text = cleanText(msg.text);
      if (!text) throw Error("EMPTY_MESSAGE");
      const message = {
        id: id(), account_id: playerId, from: fromAdmin ? "admin" : "player",
        display_name: fromAdmin ? "Admin" : session.name, text, at: new Date(clock()).toISOString(),
        read_by_admin: fromAdmin, read_by_player: !fromAdmin,
      };
      t.messages.push(message);
      // Keep the latest messages of each cup.
      if (t.messages.length > 2000) t.messages = t.messages.slice(-2000);
      persistTournaments();
      const out = { type: "CUP_MESSAGE", tournament_id: t.id, tournament_name: t.name, message: publicCupMessage(message) };
      const player = sessionForAccount(playerId);
      if (player && player.connected) sendTo(player, out);
      for (const p of players.values()) if (p.connected && isAdmin(p) && p !== player) sendTo(p, out);
      if (!fromAdmin) notifyAdmins();
    },
    /** One player's messages with the admin about a cup; reading them marks them read. */
    CUP_MESSAGES(ws, session, msg) {
      if (!session.account_id) throw Error("ACCOUNT_REQUIRED");
      const t = tournaments.get(String(msg.tournament_id || ""));
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      const asAdmin = isAdmin(session) && !!msg.account_id && msg.account_id !== session.account_id;
      const playerId = asAdmin ? String(msg.account_id) : session.account_id;
      const thread = t.messages.filter((m) => m.account_id === playerId);
      let changed = false;
      for (const m of thread) {
        if (asAdmin && !m.read_by_admin) { m.read_by_admin = true; changed = true; }
        if (!asAdmin && !m.read_by_player) { m.read_by_player = true; changed = true; }
      }
      if (changed) persistTournaments();
      send(ws, { type: "CUP_MESSAGES", tournament_id: t.id, account_id: playerId, messages: thread.slice(-100).map(publicCupMessage) });
      if (changed && asAdmin) notifyAdmins();
    },
    /** Cup points of every signed-in player, best first. */
    TOURNAMENT_POINTS(ws, session) {
      const { top, place } = accounts.ranks.byPoints(session.account_id || null, 20);
      const row = (accountId, rank) => {
        const a = accounts.get(accountId) || { id: accountId, display_name: "Player", stats: { cup_points: 0 } };
        return { rank, player_id: a.id, display_name: a.display_name, points: a.stats.cup_points, cups: a.stats.tournament_wins || 0 };
      };
      send(ws, { type: "TOURNAMENT_POINTS", entries: top.map((x, i) => row(x, i + 1)), me: place ? row(session.account_id, place) : null });
    },
    /** Watch a cup match live. Anyone can, guests too; watchers only see the board. */
    SPECTATE(ws, session, msg) {
      const room = rooms.get(String(msg.room_id || ""));
      if (!room || !room.tournament_id || room.status !== "PLAYING") throw Error("NOT_WATCHABLE");
      releaseFinishedRoom(session);
      if (session.room_id) throw Error("ALREADY_IN_ROOM");
      session.watching = room.id;
      send(ws, { type: "SPECTATING", room: snapshot(room), spectator: true });
      sendRoom(room); // the players see the new viewer count
    },
    STOP_SPECTATING(ws, session) {
      const room = rooms.get(session.watching);
      session.watching = null;
      send(ws, { type: "STOPPED_SPECTATING" });
      if (room && room.status === "PLAYING") sendRoom(room);
    },
    ADMIN_CREATE_TOURNAMENT(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      const t = createCup(msg, "admin:" + session.account_id);
      send(ws, { type: "ADMIN_TOURNAMENT_CREATED", tournament: tournamentDetail(t, session.account_id) });
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
    /** Every open cup with its waiting join requests (and each player's cup coins). */
    /** Live settings: changes are checked, kept and sent to everyone who is connected. */
    ADMIN_LIVE_SETTINGS(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      if (msg.changes !== undefined) {
        const settings = live.change(msg.changes, session.account_id);
        for (const p of players.values()) if (p !== session) sendTo(p, { type: "LIVE_SETTINGS", settings, coin_entries: coinEntries() });
        own.tellSettings();
      }
      send(ws, { type: "LIVE_SETTINGS", settings: live.view(), coin_entries: coinEntries(), saved: msg.changes !== undefined });
    },
    /** How the server is doing (monitor.js). */
    ADMIN_HEALTH(ws, session) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      send(ws, { type: "ADMIN_HEALTH", ...monitor.report(), ...busy(), own_matches: [...rooms.values()].filter(own.isOwn).length, server_time: clock() });
    },
    ADMIN_TOURNAMENTS(ws, session) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
    ADMIN_APPROVE_REQUEST(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      admin.approveRequest(String(msg.tournament_id || ""), String(msg.account_id || ""), "admin:" + session.account_id);
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
    ADMIN_DECLINE_REQUEST(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      admin.declineRequest(String(msg.tournament_id || ""), String(msg.account_id || ""), "admin:" + session.account_id);
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
    ADMIN_START_TOURNAMENT(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      admin.startTournament(String(msg.tournament_id || ""), "admin:" + session.account_id);
      send(ws, { type: "ADMIN_DONE", action: "start" });
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
    ADMIN_CANCEL_TOURNAMENT(ws, session, msg) {
      if (!isAdmin(session)) throw Error("ADMIN_ONLY");
      admin.cancelTournament(String(msg.tournament_id || ""), msg.reason, "admin:" + session.account_id);
      send(ws, { type: "ADMIN_DONE", action: "cancel" });
      send(ws, { type: "ADMIN_TOURNAMENTS", tournaments: adminList() });
    },
  };

  /** Applies a completed browser sign-in (or its error) to the waiting connection. */
  // Text chat, emoji reactions and voice chat between players in the same room.
  const chat = createMatchChat({
    rooms, players, findMember, sendTo, send, clock,
    blockedBetween: (a, b) => friends.blockedBetween(a, b), chatMuted: (session) => friends.chatMuted(session),
    isOff: (feature) => live.isOff(feature),
  });
  Object.assign(COMMANDS, chat.commands);
  const friends = createFriends({
    store, clock, players, rooms, accounts, send, sendTo, sessionForAccount, playerStatus, isAdmin, accountView, reachable: push.reaches,
    schedulePresence, persistLive: saver.saveAll, tellMatches() { for (const room of rooms.values()) own.tell(room); }, roomChanged: sendRoom, history: () => history,
    chatHistory: (room, playerId) => (room.own ? own.chatOf(room, playerId) : chat._history.get(room.id)),
  });
  Object.assign(COMMANDS, friends.commands);
  const own = createOwnMatches({
    matches: options.matches || null, openMs: options.matchOpenMs, share: options.matchRoomsShare, store, clock, players, rooms, live, friends: () => friends, sendTo, randomInt, startHere,
    started(room) { const paying = takeEntries(room); saver.saveRoom(room, true); paying.forEach(sendAccount); schedulePresence(); },
    forfeit: leaveMatch, finish: finishOwn, lost: ownLost, failed() { monitor.count("own_failed"); },
  });

  function finishSocialSignIn(ws, session, result) {
    if (result.error) { fail(ws, result.error, { request: "SOCIAL_SIGN_IN" }); return; }
    if (result.deleted) { send(ws, { type: "ACCOUNT_DELETED", player_id: session.id }); return; }
    const account = accounts.get(result.account_id);
    if (!account) { fail(ws, "ACCOUNT_NOT_FOUND"); return; }
    if (result.linked) {
      send(ws, { type: "SOCIAL_LINKED", account: accountView(account) });
      return;
    }
    const current = bindAccount(ws, session, account);
    if (result.created) linkGuestHistory(current, account.id);
    sendAuth(ws, current, accounts.createSession(account.id));
  }

  function livePending(state) {
    const pending = socialPending.get(String(state || ""));
    if (!social || !pending || pending.result || clock() - pending.created_at > SOCIAL_PENDING_TTL_MS) return null;
    return pending;
  }

  const socialAuth = {
    /** Whether the sign-in page may be shown for this state. */
    pageAllowed(state) { return !!livePending(state); },
    config(state) {
      if (!social) return null;
      const pending = livePending(state);
      return { firebase: social.webConfig, providers: social.providers, purpose: pending && pending.delete_account_id ? "delete" : "sign_in" };
    },
    /** Player closed or cancelled the sign-in page. */
    cancel(state) {
      const pending = livePending(state);
      if (!pending) return { ok: false };
      socialPending.delete(String(state));
      const session = players.get(pending.session_id);
      if (session && session.connected) fail(session.ws, "SOCIAL_SIGN_IN_CANCELLED", { request: "SOCIAL_SIGN_IN" });
      return { ok: true };
    },
    /** The sign-in page posts the Firebase ID token here. Returns what the page shows. */
    async complete(state, idToken) {
      const pending = livePending(state);
      if (!pending) return { ok: false, message: "This sign-in link has expired. Return to RsLUDO and try again." };
      let result;
      try {
        const claims = await social.verify(idToken);
        if (pending.delete_account_id) {
          const account = accounts.get(pending.delete_account_id);
          // The wrong Google account can be corrected from the same page.
          if (account && account.firebase_uid !== String(claims.sub)) return { ok: false, retry: true, message: ERROR_TEXT.SOCIAL_WRONG_ACCOUNT };
          deleteAccount(pending.delete_account_id);
          pending.result = { deleted: true };
          return { ok: true, deleted: true, message: "Your RS Ludo account was deleted." };
        }
        const outcome = accounts.signInWithFirebase(claims, providerName(claims), pending.link_account_id);
        result = { account_id: outcome.account.id, created: outcome.created, linked: outcome.linked };
      } catch (e) {
        const reason = String((e && e.message) || "SIGN_IN_TOKEN_INVALID");
        // A bad token can be retried from the same page; account conflicts are final.
        if (reason.startsWith("SIGN_IN_TOKEN") || reason === "SIGN_IN_UNAVAILABLE") return { ok: false, message: ERROR_TEXT[reason] || "Sign-in could not be verified." };
        result = { error: reason };
      }
      // Keep the result until the app collects it: a phone that switched to the browser
      // may hold a socket that looks open but is already dead.
      pending.result = result;
      const session = players.get(pending.session_id);
      if (session && session.connected && session.ws) {
        try { finishSocialSignIn(session.ws, session, result); } catch (e) { fail(session.ws, String(e.message || "REQUEST_FAILED")); }
      }
      if (result.error) return { ok: false, message: ERROR_TEXT[result.error] || "Sign-in failed. Return to RsLUDO and try again." };
      return { ok: true, message: result.linked ? "Linked to your RsLUDO account. You can return to the game." : "You are signed in. You can close this tab and return to RsLUDO." };
    },
  };

  function matchAction(ws, session, msg, apply) {
    const room = rooms.get(session.room_id);
    const actionId = String(msg.action_id || "");
    const actionKey = session.id + ":" + actionId;
    // Asked again: the same answer, also when that roll already ended the turn or the match.
    if (room && room.action_results.has(actionKey)) {
      latency.count("retries");
      send(ws, { ...room.action_results.get(actionKey), room: snapshot(room), duplicate: true });
      return;
    }
    if (!room || room.status !== "PLAYING" || own.isOwn(room)) throw Error("MATCH_NOT_ACTIVE");
    const member = findMember(room, session.id);
    if (!member || member.seat !== rules.currentSeat(room.state)) throw Error("NOT_YOUR_TURN");
    if (!ACTION_ID.test(actionId)) throw Error("INVALID_ACTION_ID");
    // Sent again without an answer: only good for the step it was meant for. Without this,
    // a roll from before a restart could roll the player's next turn.
    if (msg.sequence !== undefined && msg.sequence !== room.state.sequence) { latency.count("stale"); throw Error("STALE_ACTION"); }
    const events = apply(room.state);
    member.idle_turns = 0;
    latency.add(msg.last_ms);
    monitor.roll(msg.last_ms, ws.region);
    // Told to the hub with the result: this match forgets its counts when it sleeps.
    if (onlyMatch && Number.isInteger(msg.last_ms)) room.roll_ms = [...(room.roll_ms || []), msg.last_ms].slice(-300);
    const accepted = applyEvents(room, events, { action_id: actionId });
    room.action_results.set(actionKey, { type: accepted.type, events: accepted.events, sequence: accepted.sequence, action_id: actionId });
    if (room.action_results.size > 5000) room.action_results.delete(room.action_results.keys().next().value);
  }

  // --- connection lifecycle ---------------------------------------------
  /** `region`: the continent the connection comes from, when known. */
  function connect(ws, ip, region = null) {
    ws.clientIp = ip || "unknown";
    ws.region = region;
    monitor.count("connects");
    ws.lastRx = clock();
    return {
      message(raw) {
        ws.lastRx = clock();
        monitor.count("messages");
        let parsed;
        try { parsed = JSON.parse(String(raw)); } catch (_) { return fail(ws, "BAD_JSON"); }
        if (parsed && parsed.type === "PING") ws.sendsPings = true;
        return handle(ws, parsed);
      },
      close() {
        const p = ws.player;
        if (!p || p.ws !== ws) return;
        playerGone(p);
      },
    };
  }

  /** A player's connection ended (closed, or silent too long): their seat is held for them. */
  function playerGone(p) {
    const now = clock();
    p.connected = false;
    p.ws = null;
    p.disconnected_at = now;
    if (p.room_id) chat.playerGone(p, p.room_id);
    const room = rooms.get(p.room_id);
    if (room && !own.isOwn(room)) {
      const m = findMember(room, p.id);
      if (m && room.status === "PLAYING") {
        if (room.state.phase !== 2 && !rules.isOut(room.state, m.seat)) happened(room, "dropped");
        if (m.absent_since == null) m.absent_since = now;
        // Their turn now: it plays itself shortly instead of making everyone wait it out.
        if (room.state.phase !== 2 && currentMember(room) === m && room.turn_deadline) {
          room.turn_deadline = Math.min(room.turn_deadline, now + Math.min(AWAY_TURN_MS, phaseMs(room.state)));
        }
      }
      sendRoom(room);
    }
    schedulePresence();
  }

  /** Told once and not every second. What stays broken is closed, so its players can go on. */
  function roomBroken(room, e) {
    room.tick_failures = (room.tick_failures || 0) + 1;
    if (room.tick_failures === 1) monitor.error("room", e, { match_id: room.match_id });
    // A match on its own waits longer before every new try, and then gives up (match_room.js).
    if (onlyMatch) throw e;
    // A cup's bracket waits for its match: that is for the admin to decide.
    if (room.tick_failures < BROKEN_TICKS || room.tournament_id) return;
    console.error(JSON.stringify({ event: "room_closed", match_id: room.match_id, build: options.build || null }));
    try { dropMatch(room, room.status === "PLAYING"); } finally { rooms.delete(room.id); }
  }

  /** One room's timers: forfeits, bots, turns that ran out, and cleaning up. */
  function tickRoom(room, now) {
    if (own.isOwn(room)) own.watch(room, now);
    else if (room.status === "PLAYING") {
      // Players gone longer than the reconnect grace forfeit their seat.
      for (const m of room.seats) {
        if (!m || room.status !== "PLAYING") continue;
        const p = players.get(m.id);
        const here = p && p.connected && p.room_id === room.id;
        if (here) { m.absent_since = null; continue; }
        if (p && p.room_id !== room.id) continue; // already left (and forfeited)
        if (m.absent_since == null) m.absent_since = now;
        if (now - m.absent_since >= RECONNECT_MS) forfeitSeat(room, m, "disconnected");
      }
      if (room.status === "PLAYING") botStep(room, now);
      if (room.status === "PLAYING" && room.turn_deadline && now >= room.turn_deadline) {
        // Time is up: the server rolls or moves for the player. Online matches cannot be paused.
        const seat = rules.currentSeat(room.state);
        const member = room.seats.find((m) => m && m.seat === seat);
        const missedRoll = room.state.phase === 0 && !isBot(member);
        // A player who lost their connection is covered by the rejoin grace instead.
        if (missedRoll && !isAway(room, member)) member.idle_turns = (member.idle_turns || 0) + 1;
        if (missedRoll && member.idle_turns > MAX_IDLE_TURNS) forfeitSeat(room, member, "idle");
        else applyEvents(room, rules.autoAction(room.state, rollDie), { auto: true, auto_seat: seat, auto_step: missedRoll ? "roll" : "move" });
      }
    } else if (room.status === "LOBBY" && now - room.created_at <= LOBBY_TTL_MS) {
      // Free the seats of players who went offline while waiting (searching or in a friends' room).
      const grace = room.quick ? QUICK_LOBBY_GRACE_MS : LOBBY_GRACE_MS;
      for (const m of [...room.seats]) {
        if (!m || !rooms.has(room.id)) continue;
        const p = players.get(m.id);
        if (p && p.connected && p.room_id === room.id) continue;
        if (p && now - (p.disconnected_at ?? now) < grace) continue;
        if (p && p.room_id === room.id) removeFromRoom(p, room);
        else {
          const slot = room.seats.indexOf(m);
          if (slot >= 0) room.seats[slot] = null;
          if (room.seats.every((x) => !x)) rooms.delete(room.id);
          else { if (room.host_id === m.id) room.host_id = room.seats.find(Boolean).id; sendRoom(room); }
        }
      }
      // Nobody else came: bots take the empty seats, as long as everyone searching is still here.
      const fillAt = rooms.has(room.id) ? botFillAt(room) : null;
      if (fillAt != null && now >= fillAt && humans(room).length && room.seats.some((m) => !m) && everyoneHere(room)) fillWithBots(room);
    } else if (room.status === "LOBBY" && now - room.created_at > LOBBY_TTL_MS) {
      closeRoom(room, "LOBBY_EXPIRED");
    } else if (room.status === "COMPLETED" && now - (room.completed_at || now) > COMPLETED_TTL_MS) {
      for (const m of room.seats) if (m) {
        const p = players.get(m.id);
        if (p && p.room_id === room.id) { p.room_id = null; p.seat = null; }
      }
      rooms.delete(room.id);
    }
  }

  /** Turn timers, disconnect forfeits, scheduled tournaments and cleanup. Call about once a second. */
  function tick() {
    const now = clock();
    // Apps that send keep-alives and then fall silent lost their network without closing.
    for (const p of [...players.values()]) {
      const ws = p.ws;
      if (!p.connected || !ws || !ws.sendsPings || now - (ws.lastRx ?? now) < SILENCE_MS) continue;
      playerGone(p);
      try { if (typeof ws.terminate === "function") ws.terminate(); else ws.close(1001, "No keep-alive"); } catch (_) { /* already gone */ }
    }
    // One broken room must not stop the clocks of all others.
    for (const room of [...rooms.values()]) {
      try {
        tickRoom(room, now);
        if (room.tick_failures) room.tick_failures = 0;
      } catch (e) { roomBroken(room, e); }
    }
    for (const t of [...tournaments.values()]) {
      if (t.status === "REGISTRATION" && t.starts_at && now >= t.starts_at) {
        if (t.entrants.length >= 2) startTournament(t);
        else cancelTournament(t, "NOT_ENOUGH_PLAYERS", "system");
      }
      if (t.status === "IN_PROGRESS") tournamentTick(t, now);
    }
    league.roll();
    // Watchers of a room that is gone stop watching.
    for (const p of players.values()) if (p.watching && !rooms.has(p.watching)) p.watching = null;
    // Forget guest sessions that have been offline for a day and hold nothing.
    for (const p of [...players.values()]) {
      if (!p.connected && !p.room_id && now - p.disconnected_at > 24 * 60 * 60_000) dropSession(p);
    }
    dropFreeBots();
    for (const [key, bucket] of rateBuckets) if (now - bucket.started_at > 60 * 60_000) rateBuckets.delete(key);
    for (const [key, pending] of socialPending) if (now - pending.created_at > SOCIAL_PENDING_TTL_MS) socialPending.delete(key);
    friends.tick();
    saver.tick();
    backup();
    accounts.trim();
    const { connected_players, active_matches } = busy();
    monitor.tick({ players: connected_players, matches: active_matches });
  }

  // --- admin ---------------------------------------------------------------
  // Cups are set up from the app's Admin screen (admin accounts) or the HTTP admin API.
  function createCup(body, by) {
    const t = T.createTournament({
      name: body.name, capacity: body.capacity, starts_at: body.starts_at, round_times: body.round_times,
      prize_coins: body.prize_coins, created_by: by,
      // Cups the admin sets up take join requests; the admin approves each player.
      approval: body.approval === undefined ? true : !!body.approval,
    }, clock());
    tournaments.set(t.id, t);
    persistTournaments();
    return t;
  }
  /** A player who asked to join this cup or plays in it. */
  function cupMember(t, accountId) {
    return T.isEntrant(t, accountId) || (t.requests || []).some((r) => r.account_id === accountId);
  }
  function publicCupMessage(m) { return { id: m.id, from: m.from, display_name: m.display_name, text: m.text, at: m.at, account_id: m.account_id }; }
  function unreadFor(t, accountId, asAdmin) {
    return (t.messages || []).filter((m) => m.account_id === accountId && (asAdmin ? !m.read_by_admin : !m.read_by_player)).length;
  }
  /** Open and recent cups for the Admin screen, with join requests. */
  function adminList() {
    return [...tournaments.values()]
      .filter((t) => t.status === "REGISTRATION" || t.status === "IN_PROGRESS" || clock() - (t.completed_at || 0) < 7 * 24 * 60 * 60_000)
      .sort((a, b) => (a.status === "COMPLETED" || a.status === "CANCELLED") - (b.status === "COMPLETED" || b.status === "CANCELLED") || b.created_at - a.created_at)
      .slice(0, 30)
      .map((t) => ({
        ...T.summary(t, null),
        round_times: (t.round_times || []).map((ms) => new Date(ms).toISOString()),
        entrants: t.entrants.map((e) => ({ player_id: e.account_id, display_name: e.display_name, unread: unreadFor(t, e.account_id, true) })),
        unread_messages: (t.messages || []).filter((m) => !m.read_by_admin).length,
        requests: (t.requests || []).filter((r) => r.status === "PENDING").map((r) => ({
          unread: unreadFor(t, r.account_id, true),
          account_id: r.account_id, display_name: r.display_name, requested_at: new Date(r.requested_at).toISOString(),
          ...(() => { const a = accounts.get(r.account_id); const st = (a && a.stats) || {}; return { wins: st.wins || 0, games_played: st.games_played || 0, cups: st.tournament_wins || 0 }; })(),
        })),
      }));
  }
  /** Tells the admins who are online that a cup's join requests changed. */
  function notifyAdmins() {
    let list = null;
    for (const p of players.values()) {
      if (!p.connected || !isAdmin(p)) continue;
      list = list || adminList();
      sendTo(p, { type: "ADMIN_TOURNAMENTS", tournaments: list });
    }
  }
  const admin = {
    createTournament(body) { return T.detail(createCup(body || {}, "admin"), null); },
    listTournaments() { return [...tournaments.values()].map((t) => ({ ...T.detail(t, null), audit: t.audit })); },
    startTournament(tournamentId, by = "admin") {
      const t = tournaments.get(tournamentId);
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      if (t.status !== "REGISTRATION") throw Error("ALREADY_STARTED");
      if (t.entrants.length < 2) throw Error("NOT_ENOUGH_PLAYERS");
      t.audit.push({ at: clock(), action: "STARTED_BY_ADMIN", by });
      startTournament(t);
      return T.detail(t, null);
    },
    /** Approves a join request: the player is in the cup. */
    approveRequest(tournamentId, accountId, by = "admin") {
      const t = tournaments.get(tournamentId);
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      if (t.entrants.length >= t.capacity) throw Error("TOURNAMENT_FULL");
      T.approve(t, accountId, by, clock());
      persistTournaments();
      const p = sessionForAccount(accountId);
      if (p && p.connected) sendTo(p, { type: "TOURNAMENT_REQUEST_ANSWERED", tournament_id: t.id, tournament_name: t.name, approved: true });
      if (t.entrants.length >= t.capacity && !t.starts_at) startTournament(t);
      else notifyTournament(t);
      notifyAdmins();
      return T.detail(t, null);
    },
    declineRequest(tournamentId, accountId, by = "admin") {
      const t = tournaments.get(tournamentId);
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      T.decline(t, accountId, by, clock());
      persistTournaments();
      const p = sessionForAccount(accountId);
      if (p && p.connected) {
        sendTo(p, { type: "TOURNAMENT_REQUEST_ANSWERED", tournament_id: t.id, tournament_name: t.name, approved: false });
        sendTo(p, { type: "TOURNAMENT_UPDATE", tournament: tournamentDetail(t, accountId) });
      }
      notifyAdmins();
      return T.detail(t, null);
    },
    cancelTournament(tournamentId, reason, by = "admin") {
      const t = tournaments.get(tournamentId);
      if (!t) throw Error("TOURNAMENT_NOT_FOUND");
      cancelTournament(t, String(reason || "CANCELLED_BY_ADMIN").slice(0, 80), by);
      return T.detail(t, null);
    },
  };

  function busy() {
    let connected_players = 0, active_matches = 0;
    for (const p of players.values()) if (p.connected && !p.bot) connected_players++;
    for (const r of rooms.values()) if (r.status === "PLAYING") active_matches++;
    return { active_matches, connected_players };
  }
  function health() {
    return {
      ok: true, service: "rsludo-online", protocol: PROTOCOL_VERSION, rooms: rooms.size, ...busy(),
      // What is wrong now or was within the last hour (docs/RUNBOOK.md).
      alerts: monitor.warnings(),
      open_tournaments: [...tournaments.values()].filter((t) => t.status === "REGISTRATION" || t.status === "IN_PROGRESS").length,
      phone_invites: push.enabled,
      roll_response: latency.view(),
      // Matches on their own (docs/MATCH_ROOMS.md); their roll times arrive with the result.
      own_matches: [...rooms.values()].filter(own.isOwn).length,
      own_roll_response: ownLatency.view(),
      live_cup_matches: [...rooms.values()].filter((r) => r.status === "PLAYING" && r.tournament_id).length,
    };
  }

  restoreLive();
  // Tournament rooms whose bracket no longer expects them are not resumed.
  for (const room of [...rooms.values()]) {
    if (!room.tournament_id) continue;
    const t = tournaments.get(room.tournament_id);
    const match = t && t.status === "IN_PROGRESS" && (t.rounds[room.tournament_round] || [])[room.tournament_match];
    if (room.status === "PLAYING" && !(match && match.status === "PLAYING" && match.room_id === room.id)) {
      rooms.delete(room.id);
      for (const p of players.values()) if (p.room_id === room.id) { p.room_id = null; p.seat = null; }
    }
  }
  ensureQuickCup();
  resumeTournamentsAfterRestart();
  saver.saveAll();

  /** Writes everything to the store now (call before the process exits). */
  function flush() {
    saver.saveAll();
    persistTournaments();
    accounts.saveAccounts();
    backup(true);
    monitor.save();
  }

  return { connect, tick, monitor, flush, admin, health, socialAuth, socialEnabled: !!social, broadcastPresence, liveSettings: () => live.view(), ownMatchResult: own.result, _internals: { players, rooms, saver, chat, live, snapshot, sendRoom, startMatch, leaveMatch, tournaments, accounts, history: () => history } };
}

module.exports = { createGameServer, safeDisplayName, makeRateLimiter, PROTOCOL_VERSION };
