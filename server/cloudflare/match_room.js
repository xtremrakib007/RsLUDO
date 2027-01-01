// One Durable Object per match, named by its match id (../src/match_room.js, docs/MATCH_ROOMS.md).
// Used by the live server (LiveMatch in worker.js) and the test Worker in match_lab.
import { DurableObject } from "cloudflare:workers";
import { createMatchRoom } from "../src/match_room.js";
import { SqlStore } from "./sql_store.js";

const MAX_FRAME = 16 * 1024;

export class MatchRoom extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.alarmAt = null;
    this.open();
  }

  /** Where results go; the Worker that uses this class says so. */
  async deliver(result) { throw Error("NO_RESULT_KEEPER"); }

  open() {
    // Newest connection last: a player who came back twice is on that one.
    const sockets = this.ctx.getWebSockets().filter((ws) => ws.readyState === 1)
      .map((ws) => ({ ws, ...ws.deserializeAttachment() })).filter((s) => s.id).sort((a, b) => a.since - b.since);
    this.match = createMatchRoom({
      store: new SqlStore(this.ctx.storage.sql, { later: true }), sockets, deliver: (result) => this.deliver(result),
      rollTimeoutMs: Number(this.env.RSLUDO_ROLL_SECONDS || 10) * 1000,
      moveTimeoutMs: Number(this.env.RSLUDO_MOVE_SECONDS || 15) * 1000,
    });
    this.conns = new Map(sockets.map((s) => [s.ws, this.match.connect(s.ws, s.ip)]));
    for (const s of sockets) if (s.pings && s.last_rx) s.ws.lastRx = s.last_rx;
  }

  /** Opens the match (called by whoever makes matches, never by an app). */
  async create(setup) {
    const answer = this.match.create(setup);
    this.wakeWhenDue();
    return answer;
  }

  // The hub's other calls (own_matches.js). A match that is over answers them with nothing.
  async leave(playerId) { await this.match.leave(playerId); this.wakeWhenDue(); }
  async tell(news) { this.match.tell(news); this.wakeWhenDue(); }
  async chat(playerId) { return this.match.chat(playerId); }
  async look() { return { exists: this.match.exists }; }

  async fetch(request) {
    if ((request.headers.get("Upgrade") || "").toLowerCase() !== "websocket") return new Response("Not found", { status: 404 });
    // Any id can be asked for: one that was never opened leaves nothing behind.
    if (!this.match.exists) return new Response("No such match", { status: 404 });
    const [client, server] = Object.values(new WebSocketPair());
    // Lets Cloudflare put the match to sleep, unpaid, while the players stay connected.
    this.ctx.acceptWebSocket(server);
    this.conns.set(server, this.match.connect(server, request.headers.get("CF-Connecting-IP") || "unknown"));
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, data) {
    const text = typeof data === "string" ? data : new TextDecoder().decode(data);
    if (text.length > MAX_FRAME) { ws.close(1009, "Message too large"); return; }
    let conn = this.conns.get(ws);
    if (!conn) this.conns.set(ws, conn = this.match.connect(ws, "unknown"));
    const known = !!ws.player;
    const work = conn.message(text);
    // Who this is, for after a sleep. Pings refresh when they were last heard.
    if (ws.player && (!known || ws.sendsPings)) {
      this.since = Math.max(Date.now(), (this.since || 0) + 1);
      const was = known ? ws.deserializeAttachment() : null;
      if (!was || !was.pings !== !ws.sendsPings || Date.now() - was.last_rx > 5000) ws.serializeAttachment({ pings: !!ws.sendsPings, id: ws.player.id, ip: ws.clientIp, since: was ? was.since : this.since, last_rx: Date.now() });
    }
    this.wakeWhenDue();
    await work;
    this.wakeWhenDue();
  }

  async webSocketClose(ws) { this.gone(ws); try { ws.close(); } catch (_) { /* closed already */ } }
  async webSocketError(ws) { this.gone(ws); }
  gone(ws) {
    const conn = this.conns.get(ws);
    if (!conn) return;
    this.conns.delete(ws);
    conn.close();
    this.wakeWhenDue();
  }

  /** An alarm that comes too early only looks and sets the next one, which costs less than moving it. */
  wakeWhenDue() {
    const due = this.match.nextDue();
    if (due === null) return;
    const at = Math.max(due, Date.now() + 5);
    if (this.alarmAt !== null && this.alarmAt <= at) return;
    this.alarmAt = at;
    this.ctx.storage.setAlarm(at);
  }

  async alarm() {
    this.alarmAt = null;
    const work = this.match.tick();
    this.wakeWhenDue();
    await work;
    if (this.match.over) {
      for (const ws of this.ctx.getWebSockets()) try { ws.close(1000, "Match over"); } catch (_) { /* closed already */ }
      await this.ctx.storage.deleteAll();
      this.open();
      return;
    }
    this.wakeWhenDue();
  }
}
