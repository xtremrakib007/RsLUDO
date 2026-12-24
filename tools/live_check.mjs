// Connects to the live online server the way the app does and logs every step:
// HELLO, keep-alive, a friends' room by code, a random match with a few turns,
// staying connected for a while, then leaving. Usage: node tools/live_check.mjs wss://host
const url = process.argv[2] || "wss://rsludo-online.xtremrakib.workers.dev";
const t0 = Date.now();
const log = (...a) => console.log(`[${((Date.now() - t0) / 1000).toFixed(1)}s]`, ...a);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let problems = 0;
const problem = (...a) => { problems++; log("PROBLEM:", ...a); };

function client(name) {
  const c = { name, inbox: [], open: false, closed: null };
  const started = Date.now();
  c.ws = new WebSocket(url);
  c.ws.onopen = () => { c.open = true; log(name, "socket open in", Date.now() - started, "ms"); c.send({ type: "HELLO", display_name: name }); };
  c.ws.onmessage = (e) => {
    const m = JSON.parse(typeof e.data === "string" ? e.data : Buffer.from(e.data).toString());
    c.inbox.push(m);
    if (m.room) c.room = m.room;
    const extra = m.type === "ERROR" ? `${m.reason} (request ${m.request || "-"})` : m.status || "";
    if (m.type !== "PONG" && m.type !== "PRESENCE") log(name, "<-", m.type, extra);
  };
  c.ws.onerror = (e) => log(name, "socket error", e.message || e.type);
  c.ws.onclose = (e) => { c.closed = { code: e.code, reason: e.reason }; log(name, "socket closed", e.code, e.reason || ""); };
  c.send = (m) => { if (c.ws.readyState === 1) c.ws.send(JSON.stringify(m)); else problem(name, "cannot send", m.type, "socket state", c.ws.readyState); };
  c.last = (type) => [...c.inbox].reverse().find((m) => m.type === type);
  c.wait = async (pred, what, ms = 15000) => {
    const end = Date.now() + ms;
    while (Date.now() < end) { const hit = pred(); if (hit) return hit; await sleep(50); }
    problem(name, "timed out waiting for", what); return null;
  };
  return c;
}
const id = () => Math.random().toString(16).slice(2, 18);

async function main() {
  log("Checking", url);
  const health = await fetch(url.replace(/^ws/, "http") + "/health").then((r) => r.json()).catch((e) => ({ error: String(e) }));
  log("health", JSON.stringify(health));
  const a = client("Check A"), b = client("Check B");
  if (!(await a.wait(() => a.last("WELCOME"), "WELCOME"))) return;
  if (!(await b.wait(() => b.last("WELCOME"), "WELCOME"))) return;
  const w = a.last("WELCOME");
  log("WELCOME fields:", Object.keys(w).join(", "));
  a.send({ type: "PING", t: 1 });
  await a.wait(() => a.last("PONG"), "PONG", 5000);

  // Friends' room by code.
  a.send({ type: "CREATE_ROOM", player_count: 2 });
  const created = await a.wait(() => a.last("ROOM_CREATED"), "ROOM_CREATED");
  if (created) {
    b.send({ type: "JOIN_ROOM", code: created.room.code });
    await a.wait(() => a.room && a.room.players.every(Boolean), "friend to join by code");
    b.send({ type: "SET_READY", ready: true });
    await a.wait(() => a.room && a.room.players.every((p) => p && p.ready), "both ready");
    a.send({ type: "START_MATCH" });
    await a.wait(() => a.last("MATCH_STARTED"), "MATCH_STARTED (A)");
    await b.wait(() => b.last("MATCH_STARTED"), "MATCH_STARTED (B)");
    // A few turns.
    for (let i = 0; i < 12; i++) {
      const s = a.room && a.room.state; if (!s || a.room.status !== "PLAYING") break;
      const seat = s.seats[s.turn_index];
      const actor = a.room.players.find((p) => p && p.seat === seat).player_id === a.last("WELCOME").player_id ? a : b;
      const seq = s.sequence;
      if (s.phase === 0) actor.send({ type: "ROLL_REQUEST", action_id: id() });
      else {
        const prog = s.progress[seat], roll = s.last_roll;
        const pawn = [0, 1, 2, 3].find((p) => (prog[p] === -1 ? roll === 6 : prog[p] < 56 && prog[p] + roll <= 56));
        actor.send({ type: "MOVE_REQUEST", action_id: id(), pawn_index: pawn });
      }
      await a.wait(() => a.room && a.room.state && a.room.state.sequence > seq, "a move to apply");
    }
    log("turns played; sequence", a.room && a.room.state && a.room.state.sequence);
    // Stay connected and quiet for 2 minutes with keep-alives, like a slow turn.
    for (let i = 0; i < 6; i++) { await sleep(20000); a.send({ type: "PING" }); b.send({ type: "PING" }); }
    if (a.closed || b.closed) problem("a connection closed while idle", JSON.stringify(a.closed), JSON.stringify(b.closed));
    a.send({ type: "LEAVE_ROOM" });
    await b.wait(() => b.last("MATCH_COMPLETED"), "match to end when A leaves");
    b.send({ type: "LEAVE_ROOM" });
  }
  // Random match: both search, it starts.
  a.send({ type: "QUICK_MATCH", player_count: 2 });
  await sleep(500);
  b.send({ type: "QUICK_MATCH", player_count: 2 });
  await a.wait(() => a.inbox.filter((m) => m.type === "MATCH_STARTED").length >= 2, "random match to start (A)");
  a.send({ type: "LEAVE_ROOM" });
  b.send({ type: "LEAVE_ROOM" });
  await sleep(1000);
  a.ws.close(); b.ws.close();
}
main().then(() => { log(problems ? `${problems} problem(s)` : "ALL GOOD"); process.exit(problems ? 1 : 0); })
  .catch((e) => { log("crashed", e.stack); process.exit(1); });
