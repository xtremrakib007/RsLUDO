"use strict";
// HTTP routes shared by the Node server (index.js) and the Cloudflare Worker:
// health, the Firebase sign-in page and its callbacks, and the admin API.
// Requests and responses are plain objects so each platform adapts them.
const { makeRateLimiter } = require("./game_server");

const FIREBASE_SDK_VERSION = "13.5.0";
const STATE_RE = /^[a-f0-9]{48}$/;
const MAX_BODY = 8 * 1024;
const HTML_HEADERS = {
  "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "no-referrer",
  "x-frame-options": "DENY", "content-security-policy": "frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
  "x-content-type-options": "nosniff",
};

const escapeHtml = (text) => String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** Small page for expired or invalid sign-in links. */
function messagePage(title, message) {
  return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>RsLUDO sign-in</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0d1333;color:#eef3ff;font:18px system-ui,sans-serif;text-align:center}main{max-width:420px;padding:32px}h1{font-size:26px;color:#ff9b9b}</style>
</head><body><main><h1>${escapeHtml(title)}</h1><p>${escapeHtml(message)}</p></main></body></html>`;
}

/** The Firebase sign-in page, with its config embedded as JSON that cannot break out of the script tag. */
function signInPage(template, config, state) {
  const json = JSON.stringify({ ...config, state }).replace(/</g, "\\u003c").replace(/>/g, "\\u003e").replace(/&/g, "\\u0026");
  return template.replace("__CONFIG__", json).replaceAll("__SDK__", FIREBASE_SDK_VERSION);
}

/** Constant-time comparison of the Bearer token with the admin key (at least 16 characters). */
function adminAuthorized(authorization, adminKey) {
  if (!adminKey || adminKey.length < 16) return false;
  const header = String(authorization || "");
  const given = Buffer.from(header.startsWith("Bearer ") ? header.slice(7) : "");
  const expected = Buffer.from(adminKey);
  return given.length === expected.length && require("node:crypto").timingSafeEqual(given, expected);
}

/**
 * Returns a handler: (request) => Promise<{status, headers, body}>, where request is
 * { method, url (URL), ip, authorization, readBody: () => Promise<string> }.
 */
function createRoutes(game, { adminKey = "", signInTemplate, uptimeSeconds = () => 0, build = null }) {
  const limiter = makeRateLimiter();
  const json = (status, value) => ({ status, headers: { "content-type": "application/json", "cache-control": "no-store" }, body: JSON.stringify(value) });
  const html = (status, body) => ({ status, headers: HTML_HEADERS, body });
  async function readJson(req) {
    const text = await req.readBody(MAX_BODY);
    if (text.length > MAX_BODY) throw Error("BODY_TOO_LARGE");
    return text ? JSON.parse(text) : {};
  }
  return async (req) => {
    const url = req.url;
    // `build` names the deployed commit, so a deploy can be checked from outside.
    if (url.pathname === "/health") return json(200, { ...game.health(), uptime_seconds: uptimeSeconds(), build: build || null });
    // Live settings for apps that are not connected, such as someone playing offline.
    // Public, and read by the web game from another address.
    if (url.pathname === "/settings" && req.method === "GET") {
      if (!limiter(req.ip + ":/settings", 60, 60_000)) return json(429, { ok: false });
      const out = json(200, game.liveSettings());
      return { ...out, headers: { ...out.headers, "access-control-allow-origin": "*" } };
    }
    if (url.pathname === "/") return { status: 200, headers: { "content-type": "text/plain" }, body: "RsLUDO online server" };
    if (url.pathname.startsWith("/auth/")) {
      if (!limiter(req.ip + ":" + url.pathname, 30, 60_000)) return json(429, { ok: false, message: "Too many attempts. Please wait a minute." });
      const auth = game.socialAuth;
      if (url.pathname === "/auth/start" && req.method === "GET") {
        const state = url.searchParams.get("state") || "";
        if (!STATE_RE.test(state) || !auth.pageAllowed(state)) return html(400, messagePage("Link expired", "This sign-in link has expired. Return to RsLUDO and try again."));
        return html(200, signInPage(signInTemplate, auth.config(state), state));
      }
      if ((url.pathname === "/auth/complete" || url.pathname === "/auth/cancel") && req.method === "POST") {
        let body;
        try { body = await readJson(req); } catch (_) { return json(400, { ok: false, message: "Invalid request." }); }
        const state = String(body.state || "");
        if (!STATE_RE.test(state)) return json(400, { ok: false, message: "This sign-in link has expired. Return to RsLUDO and try again." });
        if (url.pathname === "/auth/cancel") return json(200, auth.cancel(state));
        const outcome = await auth.complete(state, String(body.id_token || ""));
        return json(outcome.ok ? 200 : 400, outcome);
      }
    }
    if (url.pathname.startsWith("/admin/")) {
      if (!adminAuthorized(req.authorization, adminKey)) return json(401, { error: "UNAUTHORIZED" });
      try {
        if (url.pathname === "/admin/tournaments" && req.method === "GET") return json(200, { tournaments: game.admin.listTournaments() });
        if (url.pathname === "/admin/tournaments" && req.method === "POST") return json(201, { tournament: game.admin.createTournament(await readJson(req)) });
        const match = url.pathname.match(/^\/admin\/tournaments\/([a-f0-9-]{36})\/(start|cancel)$/);
        if (match && req.method === "POST") {
          const body = await readJson(req);
          const result = match[2] === "start" ? game.admin.startTournament(match[1]) : game.admin.cancelTournament(match[1], body.reason);
          return json(200, { tournament: result });
        }
      } catch (e) {
        return json(400, { error: String(e.message || "REQUEST_FAILED") });
      }
    }
    return { status: 404, headers: {}, body: "" };
  };
}

module.exports = { createRoutes, signInPage, messagePage, STATE_RE };
