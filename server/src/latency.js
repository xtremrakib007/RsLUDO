"use strict";
// How long players wait between tapping the dice and the server's answer. The apps time
// it themselves (tap to answer, so it includes their network) and send the last time with
// their next roll. Only counts are kept, in memory, for this hour and the last one:
// nothing here says whose roll it was.

const LIMITS_MS = [50, 100, 150, 200, 300, 400, 500, 750, 1000, 1500, 2000, 3000, 5000, 10_000, 60_000];
const HOUR = 3_600_000;

function createLatency({ clock }) {
  const fresh = (hour) => ({ hour, counts: LIMITS_MS.map(() => 0), total: 0, retries: 0, stale: 0, rejoins: 0 });
  let now = fresh(Math.floor(clock() / HOUR));
  let before = null;
  function current() {
    const hour = Math.floor(clock() / HOUR);
    if (hour !== now.hour) { before = hour === now.hour + 1 ? now : null; now = fresh(hour); }
    return now;
  }
  /** An app's own timing; anything that is not a sensible time is ignored. */
  function add(ms) {
    if (!Number.isInteger(ms) || ms < 0 || ms > 60_000) return;
    const hour = current();
    hour.counts[LIMITS_MS.findIndex((limit) => ms <= limit)]++;
    hour.total++;
  }
  /** "retries": answered again for the same action. "stale": came too late to count.
   *  "rejoins": players back in their match after losing the connection. */
  function count(what) { current()[what]++; }
  /** Percentiles as "at most this many ms" (the end of the step they fall in). */
  function summary(hour) {
    if (!hour) return null;
    const at = (q) => {
      let seen = 0;
      for (let i = 0; i < LIMITS_MS.length; i++) { seen += hour.counts[i]; if (hour.total && seen >= hour.total * q) return LIMITS_MS[i]; }
      return null;
    };
    return { rolls: hour.total, p50_ms: at(0.5), p95_ms: at(0.95), p99_ms: at(0.99), retries: hour.retries, stale: hour.stale, rejoins: hour.rejoins };
  }
  return { add, count, view: () => { const hour = current(); return { this_hour: summary(hour), last_hour: summary(before) }; } };
}

module.exports = { createLatency };
