"use strict";
const http = require("node:http");
const path = require("node:path");
const { WebSocketServer } = require("ws");
const rules = require("./rules");
const { parseEntries } = require("./coins");
const { createGameServer, safeDisplayName } = require("./game_server");
const { createMatchHost } = require("./match_host");
const { JsonStore } = require("./store");
const fs = require("node:fs");
const { createFirebaseAuth } = require("./firebase");
const { createFcmSender, readServiceAccount } = require("./push");
const { makeRateLimiter } = require("./game_server");
const { createRoutes } = require("./http_routes");

const SIGN_IN_TEMPLATE = fs.readFileSync(path.join(__dirname, "pages", "sign_in.html"), "utf8");
const MAX_FRAME = 16 * 1024;

function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    let body = "";
    req.on("data", (chunk) => {
      body += chunk;
      if (body.length > limit) { reject(Error("BODY_TOO_LARGE")); req.destroy(); }
    });
    req.on("end", () => resolve(body));
    req.on("error", reject);
  });
}

/** Node adapter for the shared HTTP routes. */
function createHttpHandler(game, adminKey) {
  const route = createRoutes(game, { adminKey, signInTemplate: SIGN_IN_TEMPLATE, uptimeSeconds: () => Math.floor(process.uptime()), build: process.env.RSLUDO_BUILD || null });
  return async (req, res) => {
    const out = await route({
      method: req.method, url: new URL(req.url, "http://localhost"), ip: req.socket.remoteAddress || "unknown",
      authorization: req.headers.authorization, readBody: (limit) => readBody(req, limit),
    });
    res.writeHead(out.status, out.headers);
    res.end(out.body);
  };
}

/** Firebase web config: FIREBASE_WEB_CONFIG (JSON) if set, else server/firebase-web-config.json. */
function loadFirebaseConfig() {
  if (process.env.FIREBASE_WEB_CONFIG) return JSON.parse(process.env.FIREBASE_WEB_CONFIG);
  try { return JSON.parse(fs.readFileSync(path.join(__dirname, "..", "firebase-web-config.json"), "utf8")); } catch (_) { return null; }
}

function boot() {
  const port = Number(process.env.PORT || 8787);
  const dataDir = process.env.RSLUDO_DATA_DIR || path.join(__dirname, "..", "data");
  const common = {
    rollTimeoutMs: Number(process.env.RSLUDO_ROLL_SECONDS || process.env.RSLUDO_TURN_SECONDS || 10) * 1000,
    moveTimeoutMs: Number(process.env.RSLUDO_MOVE_SECONDS || process.env.RSLUDO_TURN_SECONDS || 15) * 1000,
    // Only for local end-to-end tests, where every test player shares one address.
    rateLimits: process.env.RSLUDO_RATE_LIMITS !== "0",
  };
  // Matches on their own, each with a folder of its own (docs/MATCH_ROOMS.md).
  const matchDir = path.join(dataDir, "matches");
  const host = createMatchHost({
    ...common, deliver: (result) => game.ownMatchResult(result),
    stores: {
      ids: () => { try { return fs.readdirSync(matchDir); } catch (_) { return []; } },
      open: (id) => new JsonStore(path.join(matchDir, id)),
      drop: (id) => fs.rmSync(path.join(matchDir, id), { recursive: true, force: true }),
    },
  });
  const game = createGameServer({
    store: new JsonStore(dataDir),
    build: process.env.RSLUDO_BUILD || null,
    ...common,
    matches: host.matches,
    // Only for tests: every new match on its own, whatever the admin set.
    matchRoomsShare: process.env.RSLUDO_MATCH_ROOMS ? Number(process.env.RSLUDO_MATCH_ROOMS) : undefined,
    autoTournaments: process.env.RSLUDO_AUTO_TOURNAMENTS !== "0",
    // Seconds a quick match waits before bots take its empty seats (0 turns bots off).
    botFillMs: Number(process.env.RSLUDO_BOT_SECONDS ?? 20) * 1000,
    // Coin tables: the entries players can pick, comma-separated ("" turns them off).
    coinEntries: parseEntries(process.env.RSLUDO_COIN_ENTRIES),
    // Cup matches: minutes both players get to press READY before a walkover.
    checkinMs: Number(process.env.RSLUDO_CHECKIN_MINUTES ?? 5) * 60_000,
    // Who may set up cups in the app: Google sign-in emails and/or account ids, comma-separated.
    adminEmails: String(process.env.RSLUDO_ADMIN_EMAILS || "").split(",").map((e) => e.trim()).filter(Boolean),
    adminAccounts: String(process.env.RSLUDO_ADMIN_ACCOUNTS || "").split(",").map((e) => e.trim()).filter(Boolean),
    // Invites on friends' phones (docs/PUSH_SETUP.md).
    pushSend: createFcmSender({ serviceAccount: readServiceAccount(process.env.FIREBASE_SERVICE_ACCOUNT) }),
    social: createFirebaseAuth({
      webConfig: loadFirebaseConfig(),
      providers: String(process.env.RSLUDO_SIGN_IN_PROVIDERS || "google").split(",").map((p) => p.trim().toLowerCase()).filter(Boolean),
      publicUrl: process.env.RSLUDO_PUBLIC_URL,
    }),
  });
  if (!game.socialEnabled) process.stdout.write("Google/Firebase sign-in disabled (set RSLUDO_PUBLIC_URL and the Firebase web config to enable)\n");
  const server = http.createServer(createHttpHandler(game, process.env.RSLUDO_ADMIN_KEY || ""));
  const wss = new WebSocketServer({ server, maxPayload: MAX_FRAME });
  wss.on("connection", (ws, request) => {
    const ip = request.socket.remoteAddress || "unknown";
    const { pathname } = new URL(request.url, "http://localhost");
    const conn = pathname.startsWith("/match/") ? host.connect(pathname, ws, ip) : game.connect(ws, ip);
    if (!conn) { ws.close(4404, "No such match"); return; }
    ws.on("message", (raw) => conn.message(raw.toString()));
    ws.on("close", () => conn.close());
  });
  setInterval(() => { try { game.tick(); } catch (e) { game.monitor.error("tick", e); } }, 1000).unref();
  setInterval(() => host.tick().catch((e) => process.stderr.write("match: " + e.message + "\n")), 250).unref();
  server.listen(port, "0.0.0.0", () => process.stdout.write("RsLUDO online listening on " + port + "\n"));
  // Save rooms and matches in progress before a restart or redeploy, so players carry on afterwards.
  let stopping = false;
  for (const signal of ["SIGTERM", "SIGINT"]) {
    process.on(signal, () => {
      if (stopping) return;
      stopping = true;
      try { game.flush(); } catch (e) { process.stderr.write("Could not save state: " + e.message + "\n"); }
      for (const client of wss.clients) client.close(1012, "Server restarting");
      server.close();
      setTimeout(() => process.exit(0), 500).unref();
    });
  }
  return server;
}

if (require.main === module) boot();

// Rules are re-exported for the existing unit tests.
module.exports = { ...rules, safeDisplayName, createHttpHandler, consumeRateLimit: makeRateLimiter() };
