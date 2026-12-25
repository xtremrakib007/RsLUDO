"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { createGameServer } = require("../src/game_server");
const { MemoryStore } = require("../src/store");
const { cleanText, EMOTES } = require("../src/chat");

class FakeSocket {
  constructor() { this.readyState = 1; this.inbox = []; }
  send(text) { this.inbox.push(JSON.parse(text)); }
  close() { this.readyState = 3; }
  last(type) { for (let i = this.inbox.length - 1; i >= 0; i--) if (this.inbox[i].type === type) return this.inbox[i]; return null; }
  all(type) { return this.inbox.filter((m) => m.type === type); }
}

function setup(extra = {}) {
  let now = 1_000_000;
  const game = createGameServer({ store: new MemoryStore(), clock: () => now, rateLimits: true, turnTimeoutMs: 30_000, presenceDelayMs: 0, autoTournaments: false, ...extra });
  let ipCounter = 0;
  const client = async (name, ip) => {
    const ws = new FakeSocket();
    const conn = game.connect(ws, ip || "10.0.0." + ++ipCounter);
    const c = { ws, conn, send: (msg) => conn.message(JSON.stringify(msg)), get id() { return ws.last("WELCOME").player_id; } };
    await c.send({ type: "HELLO", display_name: name });
    return c;
  };
  return { game, client, advance: (ms) => { now += ms; } };
}

/** Two players in a started quick match, plus a third player who is not in it. */
async function match(env) {
  const a = await env.client("Alice");
  const b = await env.client("Bob");
  const outsider = await env.client("Eve");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  assert.ok(a.ws.last("MATCH_STARTED") && b.ws.last("MATCH_STARTED"), "match started");
  return { a, b, outsider };
}

const frame = (bytes = 2000) => Buffer.alloc(bytes, 7).toString("base64");

test("chat reaches everyone in the match and nobody outside it", async () => {
  const env = setup();
  const { a, b, outsider } = await match(env);
  await a.send({ type: "CHAT_SEND", text: "  Good luck!  " });
  const got = b.ws.last("CHAT");
  assert.equal(got.message.text, "Good luck!");
  assert.equal(got.message.display_name, "Alice");
  assert.equal(got.message.player_id, a.id);
  assert.equal(typeof got.message.seat, "number");
  assert.equal(got.room, undefined, "chat does not carry a room snapshot");
  assert.ok(a.ws.last("CHAT"), "the sender sees their own message");
  assert.equal(outsider.ws.last("CHAT"), null);

  await b.send({ type: "CHAT_HISTORY" });
  assert.deepEqual(b.ws.last("CHAT_HISTORY").messages.map((m) => m.text), ["Good luck!"]);
});

test("chat needs a room, is filtered and is rate limited", async () => {
  const env = setup();
  const lone = await env.client("Solo");
  await lone.send({ type: "CHAT_SEND", text: "hi" });
  assert.equal(lone.ws.last("ERROR").reason, "ROOM_NOT_FOUND");

  const { a, b } = await match(env);
  await a.send({ type: "CHAT_SEND", text: "what the FUCK, visit www.scam.example now" });
  assert.equal(b.ws.last("CHAT").message.text, "what the ****, visit [link] now");
  await a.send({ type: "CHAT_SEND", text: "   " });
  assert.equal(b.ws.all("CHAT").length, 1, "empty messages are dropped");
  for (let i = 0; i < 6; i++) await a.send({ type: "CHAT_SEND", text: "msg " + i });
  assert.equal(a.ws.last("ERROR").reason, "CHAT_TOO_FAST");
  env.advance(16_000);
  await a.send({ type: "CHAT_SEND", text: "later" });
  assert.equal(b.ws.last("CHAT").message.text, "later");
});

test("cleanText trims, limits length and masks disguised words", () => {
  assert.equal(cleanText("sh1t happens"), "**** happens");
  assert.equal(cleanText("class assignment"), "class assignment", "only whole words are masked");
  assert.equal(cleanText("a\u0000b\nc"), "a b c");
  assert.equal(Array.from(cleanText("x".repeat(500))).length, 120);
  assert.equal(cleanText("nice 😀👍"), "nice 😀👍");
});

test("emoji reactions are relayed and unknown ones rejected", async () => {
  const env = setup();
  const { a, b, outsider } = await match(env);
  await a.send({ type: "EMOTE", emote: "thumbs_up" });
  assert.equal(b.ws.last("EMOTE").emote, "thumbs_up");
  assert.equal(b.ws.last("EMOTE").player_id, a.id);
  assert.equal(outsider.ws.last("EMOTE"), null);
  await a.send({ type: "EMOTE", emote: "<script>" });
  assert.equal(a.ws.last("ERROR").reason, "UNKNOWN_EMOTE");
  assert.ok(EMOTES.length >= 8);
});

test("voice frames go only to players who listen, never back to the sender", async () => {
  const env = setup();
  const { a, b, outsider } = await match(env);
  await a.send({ type: "VOICE_DATA", seq: 1, data: frame() });
  assert.equal(b.ws.last("VOICE_DATA"), null, "nothing is sent before the mic is on");

  await a.send({ type: "VOICE_STATE", listening: true, mic: true });
  const state = b.ws.last("VOICE_STATE");
  assert.deepEqual(state.players.map((p) => [p.player_id, p.mic]), [[a.id, true]]);
  await a.send({ type: "VOICE_DATA", seq: 2, data: frame() });
  assert.equal(b.ws.last("VOICE_DATA"), null, "Bob has not turned voice on");

  await b.send({ type: "VOICE_STATE", listening: true, mic: false });
  await a.send({ type: "VOICE_DATA", seq: 3, data: frame() });
  const got = b.ws.last("VOICE_DATA");
  assert.equal(got.seq, 3);
  assert.equal(got.player_id, a.id);
  assert.equal(got.rate, 16000);
  assert.equal(a.ws.last("VOICE_DATA"), null, "the sender does not hear themselves");
  assert.equal(outsider.ws.last("VOICE_DATA"), null);

  // Bob cannot send without his mic on; bad frames are dropped.
  await b.send({ type: "VOICE_DATA", seq: 1, data: frame() });
  assert.equal(a.ws.last("VOICE_DATA"), null);
  await a.send({ type: "VOICE_DATA", seq: 4, data: "not base64!!" });
  await a.send({ type: "VOICE_DATA", seq: 5, data: frame(6000) });
  assert.equal(b.ws.last("VOICE_DATA").seq, 3);
});

test("voice is rate limited per player, not per network", async () => {
  const env = setup();
  // Two players on the same home network talk at the same time.
  const a = await env.client("Alice", "192.168.1.5");
  const b = await env.client("Bob", "192.168.1.5");
  await a.send({ type: "QUICK_MATCH", player_count: 2 });
  await b.send({ type: "QUICK_MATCH", player_count: 2 });
  await a.send({ type: "VOICE_STATE", listening: true, mic: true });
  await b.send({ type: "VOICE_STATE", listening: true, mic: true });
  // The app sends the short pieces the server asks for, about 12 a second.
  await a.send({ type: "CHAT_HISTORY" });
  const pieceMs = a.ws.last("CHAT_HISTORY").voice.piece_ms;
  assert.equal(pieceMs, 80);
  const pieces = Math.ceil(10_000 / pieceMs);
  for (let i = 1; i <= pieces; i++) {
    await a.send({ type: "VOICE_DATA", seq: i, data: frame() });
    await b.send({ type: "VOICE_DATA", seq: i, data: frame() });
    env.advance(pieceMs);
  }
  assert.equal(b.ws.all("VOICE_DATA").length, pieces);
  assert.equal(a.ws.all("VOICE_DATA").length, pieces);
  // Flooding is cut off without error messages.
  for (let i = 0; i < 100; i++) await a.send({ type: "VOICE_DATA", seq: 100 + i, data: frame(100) });
  assert.ok(b.ws.all("VOICE_DATA").length <= pieces + 40);
  assert.equal(a.ws.last("ERROR"), null);
});

test("turning voice off after the room is gone is not an error", async () => {
  const env = setup();
  const lone = await env.client("Solo");
  await lone.send({ type: "VOICE_STATE", listening: false, mic: false });
  assert.equal(lone.ws.last("ERROR"), null);
  await lone.send({ type: "VOICE_STATE", listening: true, mic: true });
  assert.equal(lone.ws.last("ERROR").reason, "ROOM_NOT_FOUND");
});

test("a player who disconnects is shown with voice off", async () => {
  const env = setup();
  const { a, b } = await match(env);
  await a.send({ type: "VOICE_STATE", listening: true, mic: true });
  await b.send({ type: "VOICE_STATE", listening: true, mic: false });
  assert.equal(b.ws.last("VOICE_STATE").players.length, 2);
  a.conn.close();
  assert.deepEqual(b.ws.last("VOICE_STATE").players.map((p) => p.player_id), [b.id]);
});
