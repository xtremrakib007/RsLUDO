"use strict";
const http = require("node:http");
const crypto = require("node:crypto");
const path = require("node:path");
const { WebSocketServer } = require("ws");
const rules = require("./rules");
const { createGameServer, safeDisplayName, makeRateLimiter } = require("./game_server");
const { JsonStore } = require("./store");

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

function createHttpHandler(game, adminKey) {
  const json = (res, status, value) => {
    res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
    res.end(JSON.stringify(value));
  };
  return async (req, res) => {
    const url = new URL(req.url, "http://localhost");
    if (url.pathname === "/health") return json(res, 200, { ...game.health(), uptime_seconds: Math.floor(process.uptime()) });
    if (url.pathname === "/") { res.writeHead(200, { "content-type": "text/plain" }); return res.end("RsLUDO online server"); }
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

function boot() {
  const port = Number(process.env.PORT || 8787);
  const dataDir = process.env.RSLUDO_DATA_DIR || path.join(__dirname, "..", "data");
  const game = createGameServer({
    store: new JsonStore(dataDir),
    turnTimeoutMs: Number(process.env.RSLUDO_TURN_SECONDS || 30) * 1000,
    autoTournaments: process.env.RSLUDO_AUTO_TOURNAMENTS !== "0",
  });
  const server = http.createServer(createHttpHandler(game, process.env.RSLUDO_ADMIN_KEY || ""));
  const wss = new WebSocketServer({ server, maxPayload: MAX_FRAME });
  wss.on("connection", (ws, request) => {
    const conn = game.connect(ws, request.socket.remoteAddress || "unknown");
    ws.on("message", (raw) => conn.message(raw.toString()));
    ws.on("close", () => conn.close());
  });
  setInterval(() => game.tick(), 1000).unref();
  server.listen(port, "0.0.0.0", () => process.stdout.write("RsLUDO online listening on " + port + "\n"));
  return server;
}

if (require.main === module) boot();

// Rules are re-exported for the existing unit tests.
module.exports = { ...rules, safeDisplayName, createHttpHandler, consumeRateLimit: makeRateLimiter() };
