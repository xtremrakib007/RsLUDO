// TEST Worker for load tests (docs/CAPACITY.md): the live server's own code with a storage
// and an address of its own, and made-up players. Not the live server.
//
//   WS   /  and /match/<id>   as the live server, but only with the lab's key; "X-Lab-Address"
//                             stands in for the player's network address
//   GET  /health
//   POST /lab/start {"players":100,"seconds":60,...}  a crowd that lives in this Worker
//   GET  /lab/report          what it saw so far
//   POST /lab/stop
//
// Everything needs the header "Authorization: Bearer <LAB_KEY>".
import { DurableObject } from "cloudflare:workers";
import crypto from "node:crypto";
import live, { GameHub, LiveMatch } from "../worker.js";
import crowds from "../../tools/crowd.js";

export { GameHub, LiveMatch };

const PER_CROWD = 100;

function allowed(request, env) {
  const hash = (text) => crypto.createHash("sha256").update(text).digest();
  return !!env.LAB_KEY && crypto.timingSafeEqual(hash(request.headers.get("Authorization") || ""), hash("Bearer " + env.LAB_KEY));
}
function asPlayer(request, address) {
  const headers = new Headers(request.headers);
  headers.set("CF-Connecting-IP", address || "10.0.0.1");
  return new Request(request, { headers });
}

/** Up to 100 of the made-up players, in an object of their own, as far away as it is told. */
export class Crowd extends DurableObject {
  async start({ first, players, seconds, perSecond, mix }) {
    await this.stop();
    this.last = null;
    this.crowd = crowds.createCrowd({
      mix, prefix: "Lab " + first,
      address: (i) => `10.${(first + i) >> 16}.${((first + i) >> 8) & 255}.${(first + i) & 255}`,
      connect: async (path, address) => {
        const { webSocket } = await live.fetch(asPlayer(new Request("https://lab" + path, { headers: { Upgrade: "websocket" } }), address), this.env);
        if (!webSocket) throw Error("refused");
        webSocket.accept();
        return webSocket;
      },
    });
    this.crowd.grow(players, perSecond);
    // An object that nobody talks to is put to sleep: its own alarm keeps it up.
    this.until = Date.now() + seconds * 1000;
    await this.ctx.storage.setAlarm(Date.now() + 5000);
  }
  async alarm() {
    if (!this.crowd) return;
    if (!(Date.now() < this.until)) { this.stop(); return; }
    await this.ctx.storage.setAlarm(Date.now() + 5000);
  }
  /** What nobody has asked for yet; after the end still once more. */
  async report() { const last = this.last; this.last = null; return this.crowd ? this.crowd.take() : last; }
  async stop() { if (this.crowd) { this.last = this.crowd.take(); this.crowd.stop(); } this.crowd = null; }
}

export default {
  async fetch(request, env) {
    if (!allowed(request, env)) return new Response("Not found", { status: 404 });
    const { pathname } = new URL(request.url);
    if (!pathname.startsWith("/lab/")) return live.fetch(asPlayer(request, request.headers.get("X-Lab-Address")), env);
    const body = request.method === "POST" ? await request.json().catch(() => ({})) : {};
    const most = Number(env.LAB_MOST_PLAYERS);
    const numbers = Array.from({ length: Math.ceil(most / PER_CROWD) }, (_, n) => n);
    const crowd = (n) => env.CROWD.getByName("crowd " + n, { locationHint: env.LAB_PLAYERS_IN || "apac" });
    if (pathname === "/lab/start") {
      const players = Math.floor(body.players || 0), seconds = Math.min(Number(env.LAB_MOST_SECONDS), Number(body.seconds ?? 60));
      if (!(seconds > 0)) return new Response("seconds must be a number above 0\n", { status: 400 });
      if (!(players >= 1 && players <= most)) return new Response(`1 to ${most} players\n`, { status: 400 });
      const used = numbers.slice(0, Math.ceil(players / PER_CROWD));
      await Promise.all(used.map((n) => crowd(n).start({ first: n * PER_CROWD, players: Math.min(PER_CROWD, players - n * PER_CROWD), seconds, perSecond: (body.per_second || 20) / used.length, mix: body.mix || {} })));
      return Response.json({ players, seconds });
    }
    if (pathname === "/lab/report") {
      const parts = (await Promise.all(numbers.map((n) => crowd(n).report()))).filter(Boolean);
      const now = {};
      for (const p of parts) for (const [k, v] of Object.entries(p.now)) now[k] = (now[k] || 0) + v;
      return Response.json({ ...crowds.total(parts), now });
    }
    if (pathname === "/lab/stop") { await Promise.all(numbers.map((n) => crowd(n).stop())); return Response.json({ stopped: true }); }
    return new Response("Not found", { status: 404 });
  },
};
