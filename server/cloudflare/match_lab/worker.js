// TEST Worker for matches on their own (docs/MATCH_ROOMS.md). Not the live server.
//
//   POST /lab/play {"matches":6,"seconds":36}  plays made-up matches and reports (../../tools/match_lab.js)
//   POST /lab/matches {"count":2,"players":4}  opens matches; answers with a ticket per seat
//   WS   /match/<id>                           a seat in one match: HELLO with the ticket
//
// Everything but /match needs the header "Authorization: Bearer <LAB_KEY>".
import { DurableObject } from "cloudflare:workers";
import crypto from "node:crypto";
import rules from "../../src/rules.js";
import { playMatches } from "../../tools/match_lab.js";
import { MatchRoom } from "../match_room.js";

export class LabMatch extends MatchRoom {
  constructor(ctx, env) {
    super(ctx, env);
    // How often it started: once, and again after each sleep or restart.
    if (this.match.exists) ctx.storage.kv.put("starts", (ctx.storage.kv.get("starts") || 1) + 1);
  }
  async starts() { return this.ctx.storage.kv.get("starts") || 1; }
  async deliver(result) { await this.env.KEEPER.getByName("main").matchDone(result); }
  /** Stops without a warning, as a restart does. */
  async crash() { this.ctx.abort("lab: restarted on purpose"); }
  /** Keeps this one match busy, to see whether others notice. */
  async burn(ms) { const end = performance.now() + ms; let n = 0; for (let i = 0; i < ms * 20_000 && performance.now() <= end; i++) n += crypto.randomInt(3); return n; }
}

/** Counts each result once, however often it arrives. Rolls and moves never pass here. */
export class LabKeeper extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS results (match_id TEXT PRIMARY KEY, winner TEXT, at INTEGER, again INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID");
    ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS days (day TEXT PRIMARY KEY, matches INTEGER NOT NULL) WITHOUT ROWID");
  }
  async reserve(count) {
    const sql = this.ctx.storage.sql, day = new Date().toISOString().slice(0, 10);
    const [row] = sql.exec("SELECT matches FROM days WHERE day = ?", day).toArray();
    if (((row && row.matches) || 0) + count > Number(this.env.LAB_MATCHES_PER_DAY)) return false;
    sql.exec("INSERT INTO days VALUES (?, ?) ON CONFLICT (day) DO UPDATE SET matches = matches + excluded.matches", day, count);
    return true;
  }
  async matchDone(result) {
    const winner = result.players.find((p) => p.place === 1);
    this.ctx.storage.sql.exec("INSERT INTO results (match_id, winner, at) VALUES (?, ?, ?) ON CONFLICT (match_id) DO UPDATE SET again = again + 1", result.match_id, winner ? winner.player_id : null, Date.now());
  }
  async results() { return this.ctx.storage.sql.exec("SELECT * FROM results ORDER BY at DESC LIMIT 200").toArray(); }
}

function allowed(request, env) {
  const got = crypto.createHash("sha256").update(request.headers.get("Authorization") || "").digest();
  const want = crypto.createHash("sha256").update("Bearer " + env.LAB_KEY).digest();
  return !!env.LAB_KEY && crypto.timingSafeEqual(got, want);
}

/** Where made-up players live, and where their matches do: apart, so one cannot hold up the other. */
const PLAYERS_IN = "weur", MATCHES_IN = "enam";

export class LabPlayers extends DurableObject {
  async play(matches, seconds) {
    const { env } = this, match = (id) => env.MATCH.getByName(id);
    return playMatches({
      open: (count) => openMatches(env, { count }),
      connect: async (id) => {
        const { webSocket } = await match(id).fetch("https://lab/match/" + id, { headers: { Upgrade: "websocket" } });
        webSocket.accept();
        return webSocket;
      },
      crash: (id) => match(id).crash().catch(() => {}),
      burn: (id, ms) => match(id).burn(ms),
      starts: (id) => match(id).starts(),
      results: () => env.KEEPER.getByName("main").results(),
    }, matches, seconds);
  }
}

async function openMatches(env, { count = 1, players = 4 }) {
  if (!(count >= 1 && count <= 50) || !rules.PLAYER_COUNTS.includes(players)) throw Error("count 1 to 50, players 2 to 6");
  if (!(await env.KEEPER.getByName("main").reserve(count))) throw Error("enough matches for today");
  return Promise.all(Array.from({ length: count }, async () => {
    const match_id = crypto.randomUUID();
    const seats = rules.seatsFor(players).map((seat, i) => ({ id: crypto.randomUUID(), name: "Test " + (i + 1), seat, ticket: crypto.randomBytes(32).toString("hex") }));
    await env.MATCH.getByName(match_id, { locationHint: MATCHES_IN }).create({
      match_id,
      players: seats.map(({ ticket, ...p }) => ({ ...p, ticket_hash: crypto.createHash("sha256").update(ticket).digest("hex") })),
    });
    return { match_id, seats };
  }));
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const [, area, id] = url.pathname.split("/");
    // Straight to the match: nothing shared is asked on the way.
    if (area === "match" && /^[0-9a-f-]{36}$/.test(id || "") && (request.headers.get("Upgrade") || "").toLowerCase() === "websocket") return env.MATCH.getByName(id).fetch(request);
    if (!allowed(request, env)) return new Response("Not found", { status: 404 });
    if (request.method === "POST" && area === "lab") {
      const body = await request.json().catch(() => ({}));
      try {
        if (id === "matches") return Response.json({ matches: await openMatches(env, body) });
        if (id === "play") return new Response((await env.PLAYERS.getByName("main", { locationHint: PLAYERS_IN }).play(Math.min(20, body.matches || 6), Math.min(60, body.seconds || 36))).join("\n") + "\n");
      } catch (e) { return new Response("Failed: " + e.message + "\n", { status: 500 }); }
    }
    return new Response("Not found", { status: 404 });
  },
};
