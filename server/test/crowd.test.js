"use strict";
// The made-up players of the load tests (tools/crowd.js): "0 problems" only means something
// when they really notice them.
const test = require("node:test");
const assert = require("node:assert/strict");
const { createCrowd, total, Times } = require("../tools/crowd");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");

/** Eight of them play until `enough(report)`; `deliver(text, n, give)` is the line from the server. */
async function play(deliver, enough) {
  const game = createGameServer({ store: new MemoryStore(), rateLimits: false, autoTournaments: false, botFillMs: false, animationGrace: false });
  let steps = 0;
  const connect = async (_path, address) => {
    const on = { message: [], close: [], error: [] };
    const ours = {
      addEventListener: (name, job) => on[name].push(job),
      send: (text) => setImmediate(() => conn.message(text)),
      close: () => setImmediate(() => { conn.close(); on.close.forEach((job) => job({})); }),
    };
    const give = (data) => on.message.forEach((job) => job({ data }));
    const theirs = { readyState: 1, send: (text) => { if (text.includes('"MATCH_EVENT"')) deliver(text, ++steps, give); else give(text); }, close() { this.readyState = 3; } };
    const conn = game.connect({ ...theirs, send: (text) => setImmediate(() => theirs.send(text)) }, address);
    return ours;
  };
  const crowd = createCrowd({ connect, address: (i) => "10.0.0." + i, mix: { lobby: 0, think: [1, 5], between: [1, 20], cutEverySeconds: 1e6, matchSeconds: 1e6 } });
  await crowd.grow(8, 1000);
  let report = crowd.take();
  for (const end = Date.now() + 20_000; !enough(report) && Date.now() < end;) {
    await new Promise((r) => setTimeout(r, 50));
    report = total([report, crowd.take()]);
  }
  crowd.stop();
  return report;
}

test("made-up players play, and notice a step that is missing or comes twice", async () => {
  const [good, missing, twice] = await Promise.all([
    play((text, _n, give) => give(text), (r) => r.counts.steps > 200),
    play((text, n, give) => { if (n % 50) give(text); }, (r) => r.problems["a step is missing"]),
    play((text, n, give) => { give(text); if (n % 50 === 0) give(text); }, (r) => r.problems["a step came twice"]),
  ]);
  assert.ok(good.counts.steps > 200, JSON.stringify(good.counts));
  assert.deepEqual(good.problems, {});
  assert.ok(missing.problems["a step is missing"] > 0, JSON.stringify(missing.problems));
  assert.ok(twice.problems["a step came twice"] > 0, JSON.stringify(twice.problems));
});

test("times of many players add up to the right percentiles", () => {
  const a = new Times(), b = new Times();
  for (let i = 1; i <= 50; i++) { a.add(i); b.add(50 + i); }
  const all = new Times().merge(a.buckets).merge(b.buckets);
  assert.equal(all.count, 100);
  for (const [q, ms] of [[0.5, 50], [0.95, 95], [0.99, 99]]) assert.ok(Math.abs(all.at(q) - ms) <= ms * 0.05, `${q}: ${all.at(q)}`);
  assert.equal(new Times().at(0.5), null);
});
