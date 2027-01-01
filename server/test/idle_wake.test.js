"use strict";

const test = require("node:test");
const assert = require("node:assert");
const { nextIdleWake, IDLE_WAKE_MS } = require("../src/idle_wake");

const NOW = 1_000_000, SOON = NOW + IDLE_WAKE_MS, MIN = 60_000;
const wake = (rooms, tournaments = []) => nextIdleWake({ rooms: new Map(rooms.entries()), tournaments: new Map(tournaments.entries()) }, NOW);

test("with nobody connected, the hub sleeps when nothing waits for it", () => {
  assert.equal(wake([]), null);
  assert.equal(wake([{ status: "COMPLETED" }], [{ status: "REGISTRATION" }]), null);
});

test("lobbies, matches on the hub and cups wake it soon", () => {
  assert.equal(wake([{ status: "LOBBY" }]), SOON);
  assert.equal(wake([{ status: "PLAYING", own: null }]), SOON);
  assert.equal(wake([], [{ status: "REGISTRATION", starts_at: NOW }]), SOON);
  assert.equal(wake([], [{ status: "IN_PROGRESS" }]), SOON);
});

test("a match on its own wakes it when it is time to ask after it", () => {
  const own = (look_at) => ({ status: "PLAYING", own: { opened_at: 1, look_at } });
  assert.equal(wake([own(NOW + 10 * MIN), own(NOW + 4 * MIN)]), NOW + 4 * MIN);
  assert.equal(wake([own(NOW - MIN)]), SOON, "overdue");
  assert.equal(wake([own(NOW + 10 * MIN), { status: "LOBBY" }]), SOON);
});

test("the last player leaves while a match is still opening: the hub wakes to see how it went", () => {
  assert.equal(wake([{ status: "PLAYING", own: { opening: true, left: [] } }]), SOON);
});
