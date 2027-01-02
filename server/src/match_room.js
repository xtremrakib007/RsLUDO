"use strict";
// One match on its own: the same game server (rules, bots, timers, chat, voice), but with a
// single room, its own store and its own clock. The hub opens it and counts its result
// (own_matches.js). The design is in docs/MATCH_ROOMS.md.
//
// It may lose its memory at any moment: put to sleep between two actions while the players
// stay connected, or restarted, which cuts them off. Everything it needs is in the store
// before a player sees it, and it never keeps a timer running: `nextDue()` says when it
// wants to be woken.
const { createGameServer } = require("./game_server");
const { readAll } = require("./records");

const COMMANDS = new Set([
  "ROLL_REQUEST", "MOVE_REQUEST", "RESYNC_REQUEST", "FORFEIT", "LEAVE_ROOM", "PING",
  "CHAT_SEND", "CHAT_HISTORY", "EMOTE", "VOICE_STATE", "VOICE_DATA",
]);
/** These change nothing that has to be kept. */
const KEEPS_NOTHING = new Set(["PING", "VOICE_DATA", "EMOTE", "CHAT_HISTORY", "RESYNC_REQUEST"]);
const RECONNECT_MS = 90_000;
const SILENCE_MS = 40_000;
/** How long a finished match can still be looked at. */
const COMPLETED_TTL_MS = 10 * 60_000;
/** Waits between tries to hand over the result. */
/** Failed tries in a row (about three minutes) after which a broken match is given up. */
const GIVE_UP_TRIES = 8;
const RETRY_MS = [2_000, 5_000, 15_000, 60_000, 5 * 60_000];

/** Only this match's own documents reach the store; the game server's other ones stay empty. */
function matchStore(store, live) {
  return {
    load(name, fallback) {
      return name === "live_settings" ? live || fallback : fallback;
    },
    save() {},
    loadItems: (kind) => store.loadItems(kind),
    // Nobody has an account here.
    loadItem: () => null, itemIds: () => [], itemsAfter: () => [], countItems: () => 0,
    saveItems: (kind, puts, gone) => store.saveItems(kind, puts, gone),
  };
}

/**
 * `store`: this match's own. `deliver(result)`: hands the result to whoever counts wins and
 * coins; resolves once it is safely there, and may be called again with the same result.
 * `sockets`: [{ ws, id, last_rx, pings }] that stayed connected while it was asleep. Only
 * those that send pings can be noticed to have fallen silent.
 */
function createMatchRoom({ store, deliver, clock = Date.now, sockets = [], ...options }) {
  const reconnectMs = options.reconnectMs ?? RECONNECT_MS;
  const silenceMs = options.silenceMs ?? SILENCE_MS;
  const completedTtlMs = options.completedTtlMs ?? COMPLETED_TTL_MS;
  let setup = store.load("setup", null);
  let trouble = store.load("trouble", { tries: 0, next_at: 0 });
  let handover = store.load("handover", { done: false, tries: 0, next_at: 0 });
  let delivering = false;
  let game = null;

  function run() {
    game = createGameServer({
      ...options, reconnectMs, silenceMs, completedTtlMs, clock,
      store: matchStore(store, setup.live_settings),
      autoTournaments: false, social: null, pushSend: null,
      onlyMatch: { commands: COMMANDS, sockets },
    });
    const { players, chat } = game._internals;
    for (const { ws, last_rx, pings } of sockets) Object.assign(ws, { lastRx: (pings && last_rx) || clock(), sendsPings: !!pings });
    chat.restore(setup.match_id, store.load("chat", {}), (id) => !!(players.get(id) || {}).connected);
  }
  /** Its room, without waiting for a player to ask. */
  function view() { const room = theRoom(); return room ? game._internals.snapshot(room) : null; }
  const theRoom = () => (game ? game._internals.rooms.get(setup.match_id) : null);

  /**
   * Opens the match. Asked again for the same match it changes nothing, so whoever opens
   * matches can safely retry. `players`: [{ id, name, ticket_hash, account_id, seat, look, avatar, party, bot, blocked_players, chat_muted_until }].
   * Answers with the room as the players see it.
   */
  function create(next) {
    if (setup) {
      if (setup.match_id !== next.match_id) throw Error("OTHER_MATCH");
      return { created: false, room: view() };
    }
    const { players, live_settings, ...room } = next;
    setup = { match_id: next.match_id, live_settings: live_settings || null };
    store.saveItems("session", players.map((p) => [p.id, JSON.stringify({
      id: p.id, token_hash: p.ticket_hash, name: p.name, account_id: null, room_id: next.match_id, seat: p.seat,
      look: p.look, avatar: p.avatar, bot: p.bot, blocked_players: p.blocked_players, chat_muted_until: p.chat_muted_until,
    })]), []);
    const seats = players.map((p) => ({ id: p.id, account_id: p.account_id || null, seat: p.seat, ready: true, idle_turns: 0, ...(p.party ? { party: p.party } : {}) }));
    store.saveItems("room", [[next.match_id, JSON.stringify({
      code: "", host_id: players[0].id, ...room, id: next.match_id, status: "LOBBY", player_count: seats.length, seats, state: null, created_at: clock(), turn_deadline: null,
    })]], []);
    run();
    game._internals.startMatch(theRoom());
    game._internals.saver.tick();
    // Last: stopped before this, the match was never opened and can be opened again.
    store.save("setup", setup);
    return { created: true, room: view() };
  }

  /** The hub says this player gave up. */
  async function leave(playerId) {
    const room = theRoom();
    if (!room || room.status !== "PLAYING" || !room.seats.some((m) => m.id === playerId)) return;
    game._internals.leaveMatch(room, playerId);
    game._internals.saver.tick();
    await handOver();
  }
  /** The hub says what changed: { players: [{ id, name, look, avatar, blocked_players, chat_muted_until }] } or { live_settings }. */
  function tell(news) {
    if (!game) return;
    const { players, live, saver, sendRoom } = game._internals;
    if (news.live_settings) {
      setup = { ...setup, live_settings: news.live_settings };
      store.save("setup", setup);
      live.replace(news.live_settings);
    }
    for (const { id, ...change } of news.players || []) {
      const p = players.get(id);
      if (p && !p.bot) { Object.assign(p, change); saver.sessionChanged(p); }
    }
    if (news.players && theRoom()) sendRoom(theRoom());
    saver.tick();
  }
  /** What one player wrote, for a report. */
  function chat(playerId) { return game ? (game._internals.chat._history.get(setup.match_id) || []).filter((m) => m.player_id === playerId) : []; }

  /** The finished match, until it is handed over. With how long its players waited for their rolls. */
  function result() {
    const finished = setup && !handover.done ? readAll(store, "history")[0] : null;
    return finished ? { ...finished, roll_ms: (theRoom() || {}).roll_ms || [], counts: (theRoom() || {}).counts || {} } : null;
  }
  function saveHandover(change) { handover = { ...handover, ...change }; store.save("handover", handover); }
  async function handOver() {
    const finished = result();
    if (!finished || delivering || clock() < handover.next_at) return;
    delivering = true;
    // Written first: if this stops halfway, the next wake-up tries again.
    saveHandover({ tries: handover.tries + 1, next_at: clock() + RETRY_MS[Math.min(handover.tries, RETRY_MS.length - 1)] });
    try {
      await deliver(finished);
      saveHandover({ done: true });
    } catch (e) {
      console.error("result not handed over yet:", String((e && e.message) || e));
    } finally { delivering = false; }
  }

  function connect(ws, ip) {
    const conn = game.connect(ws, ip);
    return {
      async message(raw) {
        await conn.message(raw);
        const type = (/"type"\s*:\s*"([A-Z_]+)"/.exec(String(raw).slice(0, 4000)) || [])[1];
        if (KEEPS_NOTHING.has(type)) return;
        if (type === "CHAT_SEND" || type === "VOICE_STATE") store.save("chat", game._internals.chat.dump(setup.match_id));
        game._internals.saver.tick();
        await handOver();
      },
      close() { conn.close(); game._internals.saver.tick(); },
    };
  }

  function saveTrouble(next) {
    trouble = next;
    try { store.save("trouble", next); } catch (_) { /* kept in memory */ }
  }

  /** Plays whatever is due: bots, time that ran out, players gone too long. */
  async function tick() {
    if (!game) return;
    try {
      game.tick();
      if (trouble.tries) saveTrouble({ tries: 0, next_at: 0 });
    } catch (_) { // told by the game server already
      const tries = trouble.tries + 1;
      saveTrouble({ tries, next_at: clock() + Math.min(30_000, 5000 * tries) });
    }
    await handOver();
  }

  /** When to wake up next, or null when there is nothing left to do. */
  function nextDue() {
    if (trouble.tries) return result() ? Math.min(handover.next_at, trouble.next_at) : trouble.next_at;
    const room = theRoom();
    const due = [];
    if (result()) due.push(handover.next_at);
    if (room && room.status === "PLAYING") {
      due.push(room.turn_deadline);
      if (room.bot_due != null) due.push(room.bot_due);
      for (const m of room.seats) {
        const p = game._internals.players.get(m.id);
        if (!p || p.bot || (room.state.forfeited || []).includes(m.seat)) continue;
        if (m.absent_since != null) due.push(m.absent_since + reconnectMs);
        if (p.connected && p.ws && p.ws.sendsPings) due.push(p.ws.lastRx + silenceMs);
      }
    } else if (room) due.push(room.completed_at + completedTtlMs + 1);
    return due.length ? Math.min(...due) : null;
  }

  if (setup) run();
  return {
    create, connect, tick, nextDue, result, leave, tell, chat,
    get _game() { return game; }, // for tests
    get exists() { return !!setup; },
    /** True once nothing is left to play, show or hand over: the store can be emptied. */
    // One that stays broken is given up: the hub finds it gone and gives the entries back.
    get over() { return !!setup && !result() && (!theRoom() || trouble.tries >= GIVE_UP_TRIES); },
    get game() { return game; },
  };
}

module.exports = { createMatchRoom, COMMANDS };
