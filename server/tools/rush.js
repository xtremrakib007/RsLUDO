"use strict";
// A load test with real connections (docs/CAPACITY.md): the live server's own code in
// Cloudflare's runtime on this computer, and made-up players in programs of their own.
//
//   node server/tools/rush.js --stages 500,1000,2500 --seconds 60 --share 0 [--voice 0.05]
//                             [--spike] [--kill]
//
// --spike: at the end everyone's connection breaks at the same moment. --kill: the server is
// killed without a warning. It only ever talks to the server it starts itself.
const { fork, spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { createCrowd, total, Times } = require("./crowd");

const KEY = "only-on-this-computer";
const TICKS = Number(spawnSync("getconf", ["CLK_TCK"], { encoding: "utf8" }).stdout) || 100; // of processor time in a second
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

// --- one program full of players -----------------------------------------
function players({ port, first, mix }) {
  const { WebSocket } = require("ws");
  const crowd = createCrowd({
    mix, prefix: "Load " + first,
    address: (i) => `10.${(first + i) >> 16}.${((first + i) >> 8) & 255}.${(first + i) & 255}`,
    connect: (where, address) => new Promise((resolve, reject) => {
      const ws = new WebSocket("ws://127.0.0.1:" + port + where, { perMessageDeflate: false, handshakeTimeout: 20_000, headers: { Authorization: "Bearer " + KEY, "X-Lab-Address": address } });
      ws.once("open", () => resolve(ws));
      ws.once("error", reject);
    }),
  });
  let late = 0, last = performance.now();
  setInterval(() => { const now = performance.now(); late = Math.max(late, now - last - 50); last = now; }, 50);
  process.on("message", (msg) => {
    if (msg.grow) crowd.grow(msg.grow, msg.perSecond);
    if (msg.cut) crowd.cutAll();
    if (msg.take) { process.send({ ...crowd.take(), late }); late = 0; }
    if (msg.stop) { crowd.stop(); setTimeout(() => process.exit(0), 300); }
  });
}

// --- the server -------------------------------------------------------------
const LAB = path.join(__dirname, "..", "cloudflare", "load_lab"), TOOLS = path.join(LAB, "..", "node_modules");

/** Cloudflare's runtime itself. `wrangler dev` would put a second program in between, which gives up first. */
async function runtime({ port, dir, vars }) {
  const { Miniflare, convertV4MiniflareOptions } = require(path.join(TOOLS, "miniflare"));
  const built = path.join(dir, "built");
  const object = (className) => ({ className, useSQLite: true });
  const mf = new Miniflare({ ...convertV4MiniflareOptions({
    port, host: "127.0.0.1", modulesRoot: built,
    modules: fs.readdirSync(built).filter((f) => /\.(js|html)$/.test(f)).sort((a) => (a === "worker.js" ? -1 : 1)).map((f) => ({ type: f.endsWith(".js") ? "ESModule" : "Text", path: path.join(built, f) })),
    compatibilityDate: "2025-09-01", compatibilityFlags: ["nodejs_compat"], bindings: vars,
    durableObjects: { GAME_HUB: object("GameHub"), LIVE_MATCH: object("LiveMatch"), CROWD: object("Crowd") },
  }), resourcePersistencePath: path.join(dir, "objects") });
  await mf.ready;
  setInterval(() => {}, 60_000);
}
function build(dir) {
  const done = spawnSync(path.join(TOOLS, ".bin", "wrangler"), ["deploy", "--dry-run", "--outdir", path.join(dir, "built")], { cwd: LAB, encoding: "utf8", env: { ...process.env, CI: "1", WRANGLER_SEND_METRICS: "false" } });
  if (done.status) throw Error(done.stdout + done.stderr);
}
async function startServer(port, dir, vars) {
  // As many open files as this computer allows: every connection is one.
  const proc = spawn("sh", ["-c", 'ulimit -n 200000 2>/dev/null || ulimit -n $(ulimit -Hn); exec "$0" "$@"', process.execPath, __filename, "--runtime", JSON.stringify({ port, dir, vars: { LAB_KEY: KEY, RSLUDO_ROLL_SECONDS: "10", RSLUDO_MOVE_SECONDS: "15", RSLUDO_BOT_SECONDS: "20", RSLUDO_AUTO_TOURNAMENTS: "0", ...vars } })], { stdio: ["ignore", "pipe", "pipe"] });
  let log = "";
  for (const s of [proc.stdout, proc.stderr]) s.on("data", (d) => { log = (log + d).slice(-4000); });
  const health = async () => (await fetch(`http://127.0.0.1:${port}/health`, { headers: { Authorization: "Bearer " + KEY } })).json();
  for (let i = 0; ; i++) { try { await health(); break; } catch (e) { if (i > 160) throw Error("The server did not start:\n" + log); await wait(250); } }
  /** Cloudflare's runtime, which Miniflare starts in a group of its own: its processor time and memory. */
  const workerd = () => {
    for (const pid of fs.readdirSync("/proc").filter((p) => /^\d+$/.test(p))) try {
      const s = fs.readFileSync(`/proc/${pid}/stat`, "utf8"), f = s.slice(s.lastIndexOf(")") + 2).split(" ");
      if (Number(f[1]) === proc.pid && s.includes("(workerd)")) return { pid: Number(pid), ticks: Number(f[11]) + Number(f[12]), mb: (Number(f[21]) * 4096) / 1048576 };
    } catch (_) { /* ended meanwhile */ }
    return null;
  };
  const kill = () => { const w = workerd(); for (const pid of [proc.pid, w && w.pid]) if (pid) try { process.kill(pid, "SIGKILL"); } catch (_) { /* gone */ } };
  return { health, workerd, log: () => log, kill };
}

function row(name, r, seconds, used, late) {
  const t = (k, q) => new Times(r.times[k]).at(q), c = r.counts;
  return {
    stage: name, connected: r.now.connected, playing: r.now.playing, "steps/s": Math.round((c.steps || 0) / seconds), "in/s": Math.round((c.sent || 0) / seconds), "out/s": Math.round((c.received || 0) / seconds),
    "p50 ms": t("step", 0.5), "p95 ms": t("step", 0.95), "p99 ms": t("step", 0.99), "again": c.sent_again || 0, "back p95 ms": t("back", 0.95),
    "server CPU %": Math.round(used.cpu), "server MB": Math.round(used.mb), "players late ms": Math.round(late), problems: Object.values(r.problems).reduce((a, b) => a + b, 0),
  };
}

async function main(args) {
  const has = (k) => args.includes("--" + k), get = (k, none) => (has(k) ? args[args.indexOf("--" + k) + 1] : none);
  const stages = String(get("stages", "200")).split(",").map(Number), seconds = Number(get("seconds", 30)), port = Number(get("port", 8850));
  const mix = { voice: Number(get("voice", 0)), ...JSON.parse(get("mix", "{}")) };
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-rush-"));
  const vars = { RSLUDO_MATCH_ROOMS: get("share", "0") };
  build(dir);
  let server = await startServer(port, dir, vars);
  const programs = Number(get("programs", Math.max(1, os.cpus().length - 1)));
  const crowd = Array.from({ length: programs }, (_, n) => fork(__filename, ["--players", JSON.stringify({ port, first: n * 20_000, mix })]));
  const takeAll = async () => {
    const parts = await Promise.all(crowd.map((p) => new Promise((resolve) => { p.once("message", resolve); p.send({ take: true }); })));
    const now = {};
    for (const p of parts) for (const [k, v] of Object.entries(p.now)) now[k] = (now[k] || 0) + v;
    return { ...total(parts), now, late: Math.max(...parts.map((p) => p.late)) };
  };
  const rows = [], all = [];
  let killed = false;
  const problem = (r, what) => { r.problems[what] = (r.problems[what] || 0) + 1; };
  /** `size`: so many should be there. `broken`: connections were cut on purpose. */
  const measure = async (name, secs, size, broken = false) => {
    const before = await takeAll(); // while they came in: not timed, but mistakes count
    all.push(before);
    if (Object.keys(before.problems).length) console.log("before " + name, JSON.stringify(before.problems));
    const a = server.workerd(), t0 = performance.now();
    await wait(secs * 1000);
    const r = await takeAll(), b = server.workerd(), real = (performance.now() - t0) / 1000;
    const used = a && b && a.pid === b.pid ? { cpu: b.ticks - a.ticks >= 0 ? (b.ticks - a.ticks) * 100 / TICKS / real : 0, mb: b.mb } : { cpu: NaN, mb: NaN };
    if (r.now.connected < size * 0.98) problem(r, `only ${r.now.connected} of ${size} connected`);
    if (!r.counts.steps) problem(r, "nobody played");
    for (const k of broken ? [] : ["connects_failed", "cut_by_server"]) if ((before.counts[k] || 0) + (r.counts[k] || 0) > 0) problem(r, `${k}: ${(before.counts[k] || 0) + (r.counts[k] || 0)}`);
    if (a && b && a.pid !== b.pid) { killed = true; problem(r, "the server's runtime crashed and started again"); }
    if (!killed && ((before.counts.back_where_they_left || 0) + (r.counts.back_where_they_left || 0))) problem(r, "back in a room they had left");
    rows.push(row(name, r, real, used, r.late));
    all.push(r);
    console.log(JSON.stringify(rows.at(-1)), Object.keys(r.problems).length ? JSON.stringify(r.problems) : "", JSON.stringify(r.counts));
    return r;
  };
  try {
    for (const stage of stages) {
      const perSecond = Number(get("rate", 100));
      const before = stages[stages.indexOf(stage) - 1] || 0;
      crowd.forEach((p, n) => p.send({ grow: Math.floor(stage / programs) + (n < stage % programs), perSecond: perSecond / programs }));
      await wait(((stage - before) / perSecond) * 1000 + Number(get("settle", 20)) * 1000);
      await measure(String(stage), seconds, stage);
    }
    if (has("spike")) { for (const p of crowd) p.send({ cut: true }); await measure(stages.at(-1) + " all cut", 20, stages.at(-1), true); }
    if (has("kill")) { killed = true; server.kill(); await wait(300); const t = performance.now(); server = await startServer(port, dir, vars); console.log(`server up again after ${Math.round(performance.now() - t)} ms`); await measure(stages.at(-1) + " killed", 25, stages.at(-1), true); }
    if (has("spike") || has("kill")) await measure(stages.at(-1) + " after", 20, stages.at(-1), true);
    const h = await server.health().catch((e) => ({ connected_players: String(e) }));
    console.log("server says:", JSON.stringify({ connected: h.connected_players, matches: h.active_matches, own: h.own_matches, alerts: h.alerts }));
    console.table(rows);
    const problems = total(all).problems, again = total(all).counts.back_where_they_left;
    if (again) console.log(`${again} players came back into a room they had left in the last moment before the server stopped`);
    if (Object.keys(problems).length) process.exitCode = 1;
    console.log(Object.keys(problems).length ? "PROBLEMS " + JSON.stringify(problems) : "ALL GOOD");
    if (server.log().trim()) console.log("server log:", server.log().slice(-1500));
  } catch (e) {
    console.error("server log:", server.log());
    throw e;
  } finally {
    for (const p of crowd) try { p.send({ stop: true }); } catch (_) { /* gone */ }
    await wait(500);
    server.kill();
    fs.rmSync(dir, { recursive: true, force: true });
  }
  process.exit();
}

if (process.argv[2] === "--runtime") runtime(JSON.parse(process.argv[3])).catch((e) => { console.error(e); process.exit(1); });
else if (process.argv[2] === "--players") players(JSON.parse(process.argv[3]));
else if (require.main === module) main(process.argv.slice(2)).catch((e) => { console.error(e); process.exit(1); });
