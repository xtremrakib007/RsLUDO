"use strict";

const IDLE_WAKE_MS = 30 * 1000;

/** When the hub has to wake up with nobody connected; null when nothing waits for it. */
function nextIdleWake({ rooms, tournaments }, now) {
  const soon = now + IDLE_WAKE_MS, times = [];
  for (const r of rooms.values()) {
    if (r.status === "LOBBY") times.push(soon);
    // A match on its own sends its result by itself and is only asked after now and then.
    // While it opens, look again soon: only then is it known when to ask.
    if (r.status === "PLAYING") times.push((r.own && r.own.look_at) || soon);
  }
  for (const t of tournaments.values()) if ((t.status === "REGISTRATION" && t.starts_at) || t.status === "IN_PROGRESS") times.push(soon);
  return times.length ? Math.max(soon, times.reduce((a, b) => Math.min(a, b))) : null;
}

module.exports = { nextIdleWake, IDLE_WAKE_MS };
