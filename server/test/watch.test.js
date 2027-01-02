"use strict";
// The check from outside (tools/watch.js): when it writes to the owner, and when not.
const test = require("node:test");
const assert = require("node:assert/strict");
const { look, problems, plan } = require("../tools/watch");

const about = { repo: "me/game", owner: "me", build: "abc1234" };
const well = { value: { ok: true, alerts: [] } }, site = { value: 200 };
const busy = (now = true) => ({ value: { ok: true, alerts: [{ id: "server_busy", text: "Could not keep up.", now }] } });

test("all well: nothing is written", () => {
  assert.deepEqual(problems(well, site), []);
  assert.equal(plan([], null, about), null);
  assert.deepEqual(problems({ value: { ok: true } }, site), [], "a server from before the warnings");
});

test("a problem opens one issue, a new one adds to it, and it closes when all is well", () => {
  const first = plan(problems(busy(), site), null, about);
  assert.match(first.open.title, /Could not keep up/);
  assert.match(first.open.body, /@me[^]*RUNBOOK\.md#server_busy[^]*abc1234/);
  const issue = { number: 7, body: first.open.body };
  assert.equal(plan(problems(busy(), site), issue, about), null, "the same problem is told once");
  assert.equal(plan(problems(busy(false), site), issue, about), null);
  const more = plan(problems(busy(), { problem: "no answer" }), issue, about);
  assert.equal(more.update, 7);
  assert.match(more.comment, /website/);
  assert.ok(!more.comment.includes("keep up"));
  assert.equal(plan(problems(busy(), { problem: "no answer" }), { number: 7, body: more.body }, about), null);
  assert.equal(plan([], issue, about).close, 7);
});

test("something that is over already opens nothing", () => assert.equal(plan(problems(busy(false), site), null, about), null));

test("a server that is down is only believed after three tries", async () => {
  let n = 0;
  const flaky = async () => { if (++n < 3) throw Error("x"); return { ok: true, json: async () => ({ ok: true }) }; };
  assert.deepEqual(await look("http://x", (r) => r.json(), { fetchImpl: flaky, wait: 0 }), { value: { ok: true } });
  const down = await look("http://x", (r) => r.json(), { fetchImpl: async () => ({ ok: false, status: 503 }), wait: 0 });
  assert.match(down.problem, /503/);
  assert.equal(problems(down, site)[0].id, "server_down");
});
