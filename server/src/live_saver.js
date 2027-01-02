"use strict";
// Keeps rooms, matches and sessions in the store, so a restart does not lose them.
// Cloudflare restarts a server without telling it first, so there is no "save on the way
// out": every roll and move is written before the players see it (saveRoom). Everything
// else is written within a second, or by a slow round over all items as a safety net.
//
// Each room and session is its own item, and only those that changed are written.

/** Items looked at per second besides the ones known to have changed. */
const SWEEP = 500;

/**
 * A "session" that only says: the server that ran last keeps the records of account_index.js
 * up to date. Servers from before that do not know it and remove it as soon as they start.
 */
const READY = "~accounts-by-key-1";

/** 53-bit hash of a text (cyrb53): remembers what was saved without keeping it twice. */
function hash(text) {
  let a = 0xdeadbeef, b = 0x41c6ce57;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    a = Math.imul(a ^ c, 2654435761);
    b = Math.imul(b ^ c, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return 4294967296 * (2097151 & b) + (a >>> 0);
}

/** `rooms` and `players` are the server's Maps; `views` turn an entry into what is kept. */
function createLiveSaver({ store, rooms, players, views }) {
  const kinds = {
    room: { map: rooms, view: views.room, saved: new Map(), changed: new Set(), round: null },
    session: { map: players, view: views.session, saved: new Map(), changed: new Set(), round: null },
  };

  /** What the last run left: [{...}] of a kind. */
  function load(kind) {
    const out = [];
    for (const [id, text] of store.loadItems(kind)) {
      if (id === READY) continue;
      kinds[kind].saved.set(id, hash(text));
      try { out.push(JSON.parse(text)); } catch (_) { /* removed at the next full save */ }
    }
    return out;
  }
  /** Adds the item to `puts` when it differs from what is saved. */
  function check(k, id, puts) {
    const item = k.map.get(id);
    if (!item) return;
    const text = JSON.stringify(k.view(item));
    const sum = hash(text);
    if (k.saved.get(id) === sum) return;
    k.saved.set(id, sum);
    puts.push([id, text]);
  }
  function write(kind, ids) {
    const k = kinds[kind], puts = [], gone = [];
    for (const id of ids) check(k, id, puts);
    for (const id of k.saved.keys()) if (!k.map.has(id)) gone.push(id);
    for (const id of gone) k.saved.delete(id);
    k.changed.clear();
    if (puts.length || gone.length) store.saveItems(kind, puts, gone);
  }
  function* nextInRound(k, count) {
    for (let i = 0; i < Math.min(count, k.map.size); i++) {
      let step = k.round && k.round.next();
      if (!step || step.done) { k.round = k.map.keys(); step = k.round.next(); }
      if (step.done) return;
      yield step.value;
    }
  }

  /** Writes a room at once. `withPlayers`: also who sits in it (when that has changed). */
  function saveRoom(room, withPlayers = false) {
    const puts = [];
    check(kinds.room, room.id, puts);
    if (puts.length) store.saveItems("room", puts, []);
    if (!withPlayers) return;
    const people = [];
    for (const m of room.seats) if (m) check(kinds.session, m.id, people);
    if (people.length) store.saveItems("session", people, []);
  }
  /** Something about this room or player may have changed: looked at within a second. */
  function roomChanged(room) {
    kinds.room.changed.add(room.id);
    for (const m of room.seats) if (m) kinds.session.changed.add(m.id);
  }
  function sessionChanged(session) { kinds.session.changed.add(session.id); }
  /** Once a second. */
  function tick() {
    for (const kind of ["session", "room"]) {
      const k = kinds[kind];
      write(kind, new Set([...k.changed, ...nextInRound(k, SWEEP)]));
    }
  }
  /** Compares and writes everything. */
  function saveAll() { for (const kind of ["session", "room"]) write(kind, [...kinds[kind].map.keys()]); }

  return { load, saveRoom, roomChanged, sessionChanged, tick, saveAll };
}

module.exports = { createLiveSaver, hash, READY };
