"use strict";
const http = require("node:http");
const crypto = require("node:crypto");
const path = require("node:path");
const { WebSocketServer } = require("ws");
const rules = require("./rules");
const { createGameServer, safeDisplayName } = require("./game_server");
const { JsonStore } = require("./store");
const fs = require("node:fs");
const { createFirebaseAuth } = require("./firebase");
const { makeRateLimiter } = require("./game_server");

const FIREBASE_SDK_VERSION = "13.5.0";
const SIGN_IN_TEMPLATE = fs.readFileSync(path.join(__dirname, "pages", "sign_in.html"), "utf8");
const STATE_RE = /^[a-f0-9]{48}$/;

const MAX_FRAME = 16 * 1024;
const MAX_ADMIN_BODY = 8 * 1024;

function adminAuthorized(req, adminKey) {
  if (!adminKey || adminKey.length < 16) return false;
  const header = String(req.headers.authorization || "");
  const given = Buffer.from(header.startsWith("Bearer ") ? header.slice(7) : "");
  const expected = Buffer.from(adminKey);
  return given.length === expected.length && crypto.timingSafeEqual(given, expected);
}

function readJson(req) {
  return new Promise((resolve, reject) => {
    let body = "";
    req.on("data", (chunk) => {
      body += chunk;
      if (body.length > MAX_ADMIN_BODY) { reject(Error("BODY_TOO_LARGE")); req.destroy(); }
    });
    req.on("end", () => { try { resolve(body ? JSON.parse(body) : {}); } catch (_) { reject(Error("BAD_JSON")); } });
    req.on("error", reject);
  });
}

const escapeHtml = (text) => String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** Small page for expired or invalid sign-in links. */
function messagePage(title, message) {
  return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>RsLUDO sign-in</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0d1333;color:#eef3ff;font:18px system-ui,sans-serif;text-align:center}main{max-width:420px;padding:32px}h1{font-size:26px;color:#ff9b9b}</style>
</head><body><main><h1>${escapeHtml(title)}</h1><p>${escapeHtml(message)}</p></main></body></html>`;
}

/** The Firebase sign-in page, with its config embedded as JSON that cannot break out of the script tag. */
function signInPage(config, state) {
  const json = JSON.stringify({ ...config, state }).replace(/</g, "\\u003c").replace(/>/g, "\\u003e").replace(/&/g, "\\u0026");
  return SIGN_IN_TEMPLATE.replace("__CONFIG__", json).replaceAll("__SDK__", FIREBASE_SDK_VERSION);
}

function createHttpHandler(game, adminKey) {
  const json = (res, status, value) => {
    res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
    res.end(JSON.stringify(value));
  };
  const limiter = makeRateLimiter();
  const html = (res, status, body) => {
    res.writeHead(status, {
      "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "no-referrer",
      "x-frame-options": "DENY", "content-security-policy": "frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
      "x-content-type-options": "nosniff",
    });
    res.end(body);
  };
  return async (req, res) => {
    const url = new URL(req.url, "http://localhost");
    if (url.pathname === "/health") return json(res, 200, { ...game.health(), uptime_seconds: Math.floor(process.uptime()) });
    if (url.pathname === "/") { res.writeHead(200, { "content-type": "text/plain" }); return res.end("RsLUDO online server"); }
    if (url.pathname.startsWith("/auth/")) {
      const ip = req.socket.remoteAddress || "unknown";
      if (!limiter(ip + ":" + url.pathname, 30, 60_000)) return json(res, 429, { ok: false, message: "Too many attempts. Please wait a minute." });
      const auth = game.socialAuth;
      if (url.pathname === "/auth/start" && req.method === "GET") {
        const state = url.searchParams.get("state") || "";
        if (!STATE_RE.test(state) || !auth.pageAllowed(state)) return html(res, 400, messagePage("Link expired", "This sign-in link has expired. Return to RsLUDO and try again."));
        return html(res, 200, signInPage(auth.config(), state));
      }
      if ((url.pathname === "/auth/complete" || url.pathname === "/auth/cancel") && req.method === "POST") {
        let body;
        try { body = await readJson(req); } catch (_) { return json(res, 400, { ok: false, message: "Invalid request." }); }
        const state = String(body.state || "");
        if (!STATE_RE.test(state)) return json(res, 400, { ok: false, message: "This sign-in link has expired. Return to RsLUDO and try again." });
        if (url.pathname === "/auth/cancel") return json(res, 200, auth.cancel(state));
        const outcome = await auth.complete(state, String(body.id_token || ""));
        return json(res, outcome.ok ? 200 : 400, outcome);
      }
    }
    if (url.pathname.startsWith("/admin/")) {
      if (!adminAuthorized(req, adminKey)) return json(res, 401, { error: "UNAUTHORIZED" });
      try {
        if (url.pathname === "/admin/tournaments" && req.method === "GET") return json(res, 200, { tournaments: game.admin.listTournaments() });
        if (url.pathname === "/admin/tournaments" && req.method === "POST") return json(res, 201, { tournament: game.admin.createTournament(await readJson(req)) });
        const match = url.pathname.match(/^\/admin\/tournaments\/([a-f0-9-]{36})\/(start|cancel)$/);
        if (match && req.method === "POST") {
          const body = await readJson(req);
          const result = match[2] === "start" ? game.admin.startTournament(match[1]) : game.admin.cancelTournament(match[1], body.reason);
          return json(res, 200, { tournament: result });
        }
      } catch (e) {
        return json(res, 400, { error: String(e.message || "REQUEST_FAILED") });
      }
    }
    res.writeHead(404);
    res.end();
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
    turnTimeoutMs: Number(process.env.RSLUDO_TURN_SECONDS || 30) * 1000,
    autoTournaments: process.env.RSLUDO_AUTO_TOURNAMENTS !== "0",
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
