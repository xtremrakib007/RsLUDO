"use strict";
const http = require("node:http");
const path = require("node:path");
const { WebSocketServer } = require("ws");
const rules = require("./rules");
const { parseEntries } = require("./coins");
const { createGameServer, safeDisplayName } = require("./game_server");
const { JsonStore } = require("./store");
const fs = require("node:fs");
const { createFirebaseAuth } = require("./firebase");
const { makeRateLimiter } = require("./game_server");
const { createRoutes } = require("./http_routes");
const { createPlayVerifier } = require("./play_billing");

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
  const game = createGameServer({
    store: new JsonStore(dataDir),
    rollTimeoutMs: Number(process.env.RSLUDO_ROLL_SECONDS || process.env.RSLUDO_TURN_SECONDS || 10) * 1000,
    moveTimeoutMs: Number(process.env.RSLUDO_MOVE_SECONDS || process.env.RSLUDO_TURN_SECONDS || 15) * 1000,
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
    // Only for local end-to-end tests, where every test player shares one address.
    rateLimits: process.env.RSLUDO_RATE_LIMITS !== "0",
    // Google Play coin packs: a service account key (JSON) that can read this app's orders.
    playVerifier: createPlayVerifier({ serviceAccount: process.env.RSLUDO_PLAY_SERVICE_ACCOUNT, packageName: process.env.RSLUDO_PLAY_PACKAGE || "com.rsludo.game" }),
    social: createFirebaseAuth({
      webConfig: loadFirebaseConfig(),
      providers: String(process.env.RSLUDO_SIGN_IN_PROVIDERS || "google").split(",").map((p) => p.trim().toLowerCase()).filter(Boolean),
      publicUrl: process.env.RSLUDO_PUBLIC_URL,
    }),
  });
  if (!process.env.RSLUDO_PLAY_SERVICE_ACCOUNT) process.stdout.write("Coin packs disabled (set RSLUDO_PLAY_SERVICE_ACCOUNT to check Google Play purchases)\n");
  if (!game.socialEnabled) process.stdout.write("Google/Firebase sign-in disabled (set RSLUDO_PUBLIC_URL and the Firebase web config to enable)\n");
  const server = http.createServer(createHttpHandler(game, process.env.RSLUDO_ADMIN_KEY || ""));
  const wss = new WebSocketServer({ server, maxPayload: MAX_FRAME });
  wss.on("connection", (ws, request) => {
    const conn = game.connect(ws, request.socket.remoteAddress || "unknown");
    ws.on("message", (raw) => conn.message(raw.toString()));
    ws.on("close", () => conn.close());
  });
  setInterval(() => game.tick(), 1000).unref();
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
