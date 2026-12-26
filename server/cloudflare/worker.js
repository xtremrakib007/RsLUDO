// RsLUDO online server on Cloudflare Workers.
//
// Every request (WebSocket or HTTP) goes to one Durable Object, "GameHub", which
// runs the same game server as the Node version (../src/game_server.js): presence,
// rooms, matches, accounts and tournaments all live in one place, which is what
// lets players anywhere see and invite each other. Its state is kept in the
// object's SQLite storage, so restarts and redeploys keep accounts, saved games
// and matches in progress.
import { DurableObject } from "cloudflare:workers";
import { createGameServer } from "../src/game_server.js";
import { parseEntries } from "../src/coins.js";
import { createFirebaseAuth } from "../src/firebase.js";
import { createRoutes } from "../src/http_routes.js";
import { createPlayVerifier } from "../src/play_billing.js";
import signInTemplate from "../src/pages/sign_in.html";
import firebaseWebConfig from "../firebase-web-config.json";
import { SqlStore } from "./sql_store.js";

const MAX_FRAME = 16 * 1024;
const HUB = "main";
/** While nobody is connected, wake up this often if something is waiting on a timer. */
const IDLE_WAKE_MS = 30_000;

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
      historyLimit: 5000,
      // Google Play coin packs: the secret RSLUDO_PLAY_SERVICE_ACCOUNT holds a service account
      // key (JSON) that can read this app's orders. Without it, coin packs are not on sale.
      playVerifier: createPlayVerifier({ serviceAccount: env.RSLUDO_PLAY_SERVICE_ACCOUNT, packageName: env.RSLUDO_PLAY_PACKAGE || "com.rsludo.game" }),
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
    const waiting = [...rooms.values()].some((r) => r.status === "PLAYING" || r.status === "LOBBY")
      || [...tournaments.values()].some((t) => (t.status === "REGISTRATION" && t.starts_at) || t.status === "IN_PROGRESS");
    if (waiting) this.ctx.storage.setAlarm(Date.now() + IDLE_WAKE_MS);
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
    return env.GAME_HUB.getByName(HUB).fetch(request);
  },
};
