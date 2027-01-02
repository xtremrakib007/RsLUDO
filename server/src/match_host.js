"use strict";
// Matches on their own inside one Node process, as Cloudflare runs them in objects of their
// own (../cloudflare/match_room.js): the same addresses, the same calls, one store each.
const { createMatchRoom } = require("./match_room");

const ID = /^[0-9a-f-]{8,64}$/;

/**
 * `stores`: { ids(): saved matches, open(id): that match's store, drop(id) }.
 * `deliver(result)`: the hub's ownMatchResult. Other options go to the matches.
 */
function createMatchHost({ stores, deliver, clock = Date.now, ...options }) {
  const open = new Map();
  const load = (id) => createMatchRoom({ ...options, clock, store: stores.open(id), deliver: async (result) => deliver(result) });
  for (const id of stores.ids()) open.set(id, load(id));

  /** The hub's side, each answering with a promise as over a network. */
  const matches = {
    async open(setup) {
      if (!open.has(setup.match_id)) open.set(setup.match_id, load(setup.match_id));
      return open.get(setup.match_id).create(setup);
    },
    async leave(id, playerId) { await open.get(id)?.leave(playerId); },
    async tell(id, news) { open.get(id)?.tell(news); },
    async chat(id, playerId) { return open.get(id)?.chat(playerId) || []; },
    async look(id) { return { exists: !!open.get(id)?.exists }; },
  };
  /** A player's connection to /match/<id>, or null when there is no such match. */
  function connect(path, ws, ip) {
    const id = (/^\/match\/([^/]+)$/.exec(path) || [])[1];
    const match = id && ID.test(id) ? open.get(id) : null;
    return match ? match.connect(ws, ip) : null;
  }
  async function tick() {
    for (const [id, match] of open) {
      try {
        const due = match.nextDue();
        if (due !== null && due <= clock()) await match.tick();
      } catch (e) { console.error("match:", id, String((e && e.message) || e)); } // the others go on
      if (match.over) { open.delete(id); stores.drop(id); }
    }
  }
  return { matches, connect, tick, _open: open };
}

module.exports = { createMatchHost };
