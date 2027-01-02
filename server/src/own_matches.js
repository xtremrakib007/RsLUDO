"use strict";
// Matches on their own, seen from the hub (docs/MATCH_ROOMS.md). The hub makes the match,
// hands out the seats and counts the result; rolls, moves, chat and voice never pass here.
//
// On the hub such a room is PLAYING with `own` set and no state: { opening, left } until the
// match has answered, then { opened_at, look_at }.
const crypto = require("node:crypto");

/** A match that has not opened after this long is played on the hub instead. */
const OPEN_MS = 4_000;
/** After a failure new matches stay on the hub for this long. */
const REST_MS = 60_000;
/** How often to ask after a match that has not sent its result. */
const LOOK_MS = 10 * 60_000;

/**
 * `hooks`: { store, clock, players, rooms, live, friends(), sendTo, randomInt, openMs, share (fixed, for tests),
 *   startHere(room): plays it on the hub, started(room): takes the entries and saves,
 *   forfeit(room, playerId), finish(room, result), lost(room) }.
 * `matches` opens and reaches them, each call for one match id and returning a promise:
 *   open(setup) => { room }, leave(id, playerId), tell(id, news), chat(id, playerId) => messages, look(id) => { exists }.
 */
function createOwnMatches({ matches, ...hooks }) {
  const { store, clock, players, rooms, live, sendTo } = hooks;
  const told = new WeakMap();
  let key = null;
  let restUntil = 0;

  const isOwn = (room) => !!(room && room.own && room.status === "PLAYING");
  const people = (room) => room.seats.filter(Boolean).map((m) => players.get(m.id)).filter((p) => p && !p.bot);
  const problem = (what) => (e) => console.error("match on its own:", what, String((e && e.message) || e));

  /** A seat's ticket. Worked out again when asked, so it is kept nowhere. */
  function ticket(room, playerId) {
    if (!key) {
      key = store.load("match_key", null);
      if (!key) store.save("match_key", key = crypto.randomBytes(32).toString("hex"));
    }
    return crypto.createHmac("sha256", key).update(room.match_id + ":" + playerId).digest("hex");
  }
  /** What a player's app needs to find its match. */
  function seat(room, session) { return { match_id: room.match_id, ticket: ticket(room, session.id) }; }

  /** True when this new match may be played on its own. Cups stay here: people watch them. */
  function takes(room) {
    if (!matches || room.tournament_id || clock() < restUntil) return false;
    const share = hooks.share ?? live.view().match_rooms;
    if (!share || hooks.randomInt(100) >= share) return false;
    return room.seats.every((m) => { const p = m && players.get(m.id); return p && (p.bot || (p.connected && p.room_id === room.id && p.ws && p.ws.match_rooms)); });
  }

  /** What may change about the players while they play. */
  function about(room) {
    const here = people(room), friends = hooks.friends();
    return here.map((p) => ({
      id: p.id, name: p.name, look: p.look, avatar: p.avatar, chat_muted_until: friends.mutedUntil({ account_id: p.account_id, player_id: p.id }),
      blocked_players: here.filter((q) => q !== p && friends.hasBlocked(p, q)).map((q) => ({ player_id: q.id })),
    }));
  }

  function open(room) {
    const own = { opening: true, left: [] };
    Object.assign(room, { status: "PLAYING", match_id: crypto.randomUUID(), started_at: clock(), own });
    const info = new Map(about(room).map((p) => [p.id, p]));
    const setup = {
      match_id: room.match_id, code: room.code, host_id: room.host_id, live_settings: live.view(),
      players: room.seats.map((m) => {
        const p = players.get(m.id);
        return {
          ...(info.get(m.id) || { id: p.id, name: p.name, look: p.look, avatar: p.avatar, bot: true }),
          ticket_hash: crypto.createHash("sha256").update(p.bot ? crypto.randomBytes(32).toString("hex") : ticket(room, m.id)).digest("hex"),
          account_id: m.account_id || null, seat: m.seat, ...(m.party ? { party: m.party } : {}),
        };
      }),
    };
    for (const flag of ["quick", "team", "quick_game", "kill_game", "snakes_game", "entry"]) if (room[flag]) setup[flag] = room[flag];
    let timer;
    const late = new Promise((_, no) => { timer = setTimeout(() => no(Error("NO_ANSWER")), hooks.openMs ?? OPEN_MS); });
    let given_up = false;
    const opening = Promise.resolve().then(() => matches.open(setup));
    // Open after all, but it is played on the hub by now: everyone leaves, so it ends at once.
    opening.then(() => { if (given_up) for (const p of setup.players) if (!p.bot) matches.leave(setup.match_id, p.id).catch(problem("close")); }, () => {});
    return Promise.race([opening, late]).then((answer) => {
      clearTimeout(timer);
      if (rooms.get(room.id) !== room || room.own !== own) return;
      room.own = { opened_at: clock(), look_at: clock() + LOOK_MS };
      hooks.started(room);
      for (const p of people(room)) if (p.room_id === room.id) sendTo(p, { type: "MATCH_STARTED", match_id: room.match_id, sequence: 0, room: answer.room, own: seat(room, p) });
      for (const playerId of own.left) leave(room, playerId);
    }, (e) => {
      given_up = true;
      clearTimeout(timer);
      problem("played on the hub instead")(e);
      hooks.failed();
      restUntil = clock() + REST_MS;
      if (rooms.get(room.id) !== room || room.own !== own) return;
      room.own = null;
      hooks.startHere(room);
      for (const playerId of own.left) hooks.forfeit(room, playerId);
    }).catch(problem("start"));
  }

  /** The player gives up. When this does not arrive, the match notices that they are gone. */
  function leave(room, playerId) {
    if (room.own.opening) room.own.left.push(playerId);
    else matches.leave(room.match_id, playerId).catch(problem("leave"));
  }
  /** Names, looks, blocks or a chat pause may have changed. */
  function tell(room) {
    if (!isOwn(room) || room.own.opening) return;
    const news = { players: about(room) };
    const text = JSON.stringify(news);
    if (told.get(room) === text) return;
    told.set(room, text);
    matches.tell(room.match_id, news).catch((e) => { told.delete(room); problem("news")(e); });
  }
  function tellSettings() {
    for (const room of rooms.values()) if (isOwn(room) && !room.own.opening) matches.tell(room.match_id, { live_settings: live.view() }).catch(problem("settings"));
  }
  /** What a player wrote in this match, for a report. */
  async function chatOf(room, playerId) {
    try { return await matches.chat(room.match_id, playerId); } catch (e) { problem("chat")(e); return []; }
  }

  /**
   * A match hands in its result; again and again until this returns. Counted once: after
   * that no room here waits for it.
   */
  function result(theirs) {
    const room = [...rooms.values()].find((r) => r.match_id === theirs.match_id && isOwn(r));
    if (!room) return { counted: false };
    if (room.own.opening) throw Error("NOT_STARTED_YET");
    hooks.finish(room, theirs);
    return { counted: true };
  }

  /** Once a second, for every match on its own: asks after one that has been quiet for long. */
  function watch(room, now) {
    if (room.own.opening || now < room.own.look_at) return;
    room.own.look_at = now + LOOK_MS;
    matches.look(room.match_id).then((found) => {
      if (!found.exists && rooms.get(room.id) === room && isOwn(room)) hooks.lost(room);
    }).catch(problem("look"));
  }

  return { isOwn, takes, open, seat, leave, tell, tellSettings, chatOf, result, watch };
}

module.exports = { createOwnMatches };
