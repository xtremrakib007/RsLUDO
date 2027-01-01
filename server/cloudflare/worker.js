// RsLUDO online server on Cloudflare Workers.
//
// Every request (WebSocket or HTTP) goes to one Durable Object, "GameHub", which
// runs the same game server as the Node version (../src/game_server.js): presence,
// rooms, accounts and tournaments all live in one place, which is what lets
// players anywhere see and invite each other. Its state is kept in the object's
// SQLite storage, so restarts and redeploys keep accounts, saved games and matches
// in progress.
//
// As many new matches as the admin chose are played in a "LiveMatch" each instead
// (/match/<id>, docs/MATCH_ROOMS.md): their rolls and moves never pass the hub.
import { DurableObject } from "cloudflare:workers";
import { createGameServer } from "../src/game_server.js";
import { parseEntries } from "../src/coins.js";
import { createFirebaseAuth } from "../src/firebase.js";
import { createFcmSender, readServiceAccount } from "../src/push.js";
import { createRoutes } from "../src/http_routes.js";
import signInTemplate from "../src/pages/sign_in.html";
import firebaseWebConfig from "../firebase-web-config.json";
import { SqlStore } from "./sql_store.js";
import { MatchRoom } from "./match_room.js";

const MAX_FRAME = 16 * 1024;
const HUB = "main";
/** While nobody is connected, wake up this often if something is waiting on a timer. */
const IDLE_WAKE_MS = 30_000;

const MATCH_PATH = /^\/match\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/;

/** One match. Its result goes to the hub. */
export class LiveMatch extends MatchRoom {
  async deliver(result) { await this.env.GAME_HUB.getByName(HUB).matchResult(result); }
}

/** How the hub opens and reaches a match. */
function liveMatches(env) {
  const match = (id) => env.LIVE_MATCH.getByName(id);
  return {
    open: (setup) => match(setup.match_id).create(setup),
    leave: (id, playerId) => match(id).leave(playerId),
    tell: (id, news) => match(id).tell(news),
    chat: (id, playerId) => match(id).chat(playerId),
    look: (id) => match(id).look(),
  };
}

export class GameHub extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.store = new SqlStore(ctx.storage.sql);
    this.game = null;
    this.sockets = new Set();
    this.timer = null;
    this.started = Date.now();
  }

  /** Creates the game server on first use; the public address comes from the first request. */
  ensureGame(origin) {
    if (this.game) return this.game;
    const env = this.env;
    const publicUrl = env.RSLUDO_PUBLIC_URL || origin || this.store.get("origin");
    if (origin && origin !== this.store.get("origin")) this.store.set("origin", origin);
    let webConfig = firebaseWebConfig;
    if (env.FIREBASE_WEB_CONFIG) {
      try { webConfig = JSON.parse(env.FIREBASE_WEB_CONFIG); } catch (_) { /* keep the bundled config */ }
    }
    this.game = createGameServer({
      store: this.store,
      matches: env.LIVE_MATCH ? liveMatches(env) : null,
      // Only for tests: this share of the new matches on their own, whatever the admin set.
      matchRoomsShare: env.RSLUDO_MATCH_ROOMS ? Number(env.RSLUDO_MATCH_ROOMS) : undefined,
      rollTimeoutMs: Number(env.RSLUDO_ROLL_SECONDS || 10) * 1000,
      moveTimeoutMs: Number(env.RSLUDO_MOVE_SECONDS || 15) * 1000,
      autoTournaments: env.RSLUDO_AUTO_TOURNAMENTS !== "0",
      // Seconds a quick match waits before bots take its empty seats (0 turns bots off).
      botFillMs: Number(env.RSLUDO_BOT_SECONDS ?? 20) * 1000,
      // Coin tables: the entries players can pick, comma-separated ("" turns them off).
      coinEntries: parseEntries(env.RSLUDO_COIN_ENTRIES),
      // Cup matches: minutes both players get to press READY before a walkover.
      checkinMs: Number(env.RSLUDO_CHECKIN_MINUTES ?? 5) * 60_000,
      // Who may set up cups in the app: Google sign-in emails and/or account ids, comma-separated.
      adminEmails: String(env.RSLUDO_ADMIN_EMAILS || "").split(",").map((e) => e.trim()).filter(Boolean),
      adminAccounts: String(env.RSLUDO_ADMIN_ACCOUNTS || "").split(",").map((e) => e.trim()).filter(Boolean),
      passwordHash: "pbkdf2",
      // Invites on friends' phones: the secret FIREBASE_SERVICE_ACCOUNT (docs/PUSH_SETUP.md).
      pushSend: createFcmSender({ serviceAccount: readServiceAccount(env.FIREBASE_SERVICE_ACCOUNT) }),
      historyLimit: 5000,
      social: publicUrl ? createFirebaseAuth({
        webConfig,
        providers: String(env.RSLUDO_SIGN_IN_PROVIDERS || "google").split(",").map((p) => p.trim().toLowerCase()).filter(Boolean),
        publicUrl,
      }) : null,
    });
    this.routes = createRoutes(this.game, {
      adminKey: env.RSLUDO_ADMIN_KEY || "",
      signInTemplate,
      uptimeSeconds: () => Math.floor((Date.now() - this.started) / 1000),
      build: env.RSLUDO_BUILD || null,
    });
    return this.game;
  }

  /** From a match on its own, again and again until this answers; counted once. */
  async matchResult(result) { return this.ensureGame(null).ownMatchResult(result); }

  async fetch(request) {
    const url = new URL(request.url);
    const game = this.ensureGame(url.origin);
    const ip = request.headers.get("CF-Connecting-IP") || "unknown";
    if ((request.headers.get("Upgrade") || "").toLowerCase() === "websocket") {
      const [client, server] = Object.values(new WebSocketPair());
      server.accept();
      const conn = game.connect(server, ip);
      this.sockets.add(server);
      server.addEventListener("message", (event) => {
        const text = typeof event.data === "string" ? event.data : new TextDecoder().decode(event.data);
        if (text.length > MAX_FRAME) { server.close(1009, "Message too large"); return; }
        Promise.resolve(conn.message(text)).catch(() => {});
      });
      const closed = () => {
        if (!this.sockets.delete(server)) return;
        conn.close();
        this.updateTimers();
      };
      server.addEventListener("close", closed);
      server.addEventListener("error", closed);
      this.updateTimers();
      return new Response(null, { status: 101, webSocket: client });
    }
    const out = await this.routes({
      method: request.method, url, ip, authorization: request.headers.get("Authorization"),
      readBody: async (limit) => {
        const text = await request.text();
        if (text.length > limit) throw Error("BODY_TOO_LARGE");
        return text;
      },
    });
    return new Response(out.body || null, { status: out.status, headers: out.headers });
  }

  /** Turn timers, forfeits and tournaments: every second while players are connected. */
  updateTimers() {
    if (this.sockets.size > 0 && !this.timer) {
      this.timer = setInterval(() => {
        try { this.game.tick(); } catch (e) { console.error("tick failed", e); }
      }, 1000);
    } else if (this.sockets.size === 0 && this.timer) {
      clearInterval(this.timer);
      this.timer = null;
      try { this.game.tick(); } catch (_) { /* saved on the next wake */ }
      this.scheduleIdleWake();
    }
  }

  /** With nobody connected, only wake for matches waiting on forfeits or scheduled tournaments. */
  scheduleIdleWake() {
    const { rooms, tournaments } = this.game._internals;
    const waiting = [...rooms.values()].some((r) => (r.status === "PLAYING" && !r.own) || r.status === "LOBBY")
      || [...tournaments.values()].some((t) => (t.status === "REGISTRATION" && t.starts_at) || t.status === "IN_PROGRESS");
    // A match on its own sends its result by itself; it is only asked after now and then.
    const looks = [...rooms.values()].filter((r) => r.status === "PLAYING" && r.own && r.own.look_at).map((r) => r.own.look_at);
    if (waiting || looks.length) this.ctx.storage.setAlarm(Math.max(Date.now() + IDLE_WAKE_MS, waiting ? 0 : Math.min(...looks)));
  }

  async alarm() {
    this.ensureGame(null);
    if (this.sockets.size > 0) return;
    this.game.tick();
    this.scheduleIdleWake();
  }
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname.startsWith("/match/")) {
      const id = (MATCH_PATH.exec(pathname) || [])[1];
      return id ? env.LIVE_MATCH.getByName(id).fetch(request) : new Response("No such match", { status: 404 });
    }
    return env.GAME_HUB.getByName(HUB).fetch(request);
  },
};
