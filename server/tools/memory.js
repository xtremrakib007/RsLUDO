"use strict";
// How much memory and starting time the main server needs as more people have an account
// (docs/CAPACITY.md). Cloudflare gives one object at most 128 MB. Made-up accounts.
//
//   node --expose-gc server/tools/memory.js 1000 10000 50000 100000
const crypto = require("node:crypto"), fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { createGameServer } = require("../src/game_server");

const hex = (n) => crypto.randomBytes(n).toString("hex");
/** An account of someone who plays regularly: friends, coins, stats, a cloud save. */
function person(i, ids) {
  const id = ids[i], friends = Array.from({ length: 5 }, () => ids[Math.floor(Math.random() * ids.length)]);
  const account = {
    id, email: `player${i}@example.com`, password_hash: ["pbkdf2", 100000, crypto.randomBytes(16).toString("base64"), crypto.randomBytes(32).toString("base64")].join("$"),
    display_name: "Player " + i, created_at: new Date(1.79e12 + i * 1000).toISOString(), look: "classic", avatar: "fox", friends,
    stats: { games_played: 120, wins: 41, tournaments_played: 2, tournament_wins: 0, coins_won: 8450, cup_points: 12 },
    coin_moves: Array.from({ length: 10 }, () => ({ id: crypto.randomUUID() + ":prize", kind: "prize", coins: 180 })),
  };
  const save = { profile: { coins: 4200, games: 120, wins: 41, streak: 3, boards: ["classic", "wood"], looks: ["classic", "gold"], daily: { day: 4, last: "2027-01-01" }, settings: { sound: true, music: true, language: "en" } }, updated_at: 1.79e12 };
  return { account, signIn: [hex(32), { account_id: id, created_at: 1.79e12, last_used_at: Date.now() }], save };
}
/** The live server's store on Node's own SQLite, in a file: as on Cloudflare, what is stored takes no memory here. */
async function openStore(file) {
  const { DatabaseSync } = require("node:sqlite");
  const { SqlStore } = await import("../cloudflare/sql_store.js");
  const db = new DatabaseSync(file), ready = new Map();
  db.exec("PRAGMA journal_mode = OFF; PRAGMA synchronous = OFF");
  const store = new SqlStore({
    exec(text, ...values) {
      if (!ready.has(text)) ready.set(text, db.prepare(text));
      const rows = ready.get(text).all(...values);
      return { toArray: () => rows };
    },
  });
  return Object.assign(store, { db });
}
const mb = () => { global.gc(); global.gc(); const m = process.memoryUsage(); return (m.heapUsed + m.arrayBuffers) / 1048576; };
const ms = (job) => { const t = performance.now(); job(); return Math.round((performance.now() - t) * 10) / 10; };

async function measure(n) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-memory-")), file = path.join(dir, "db");
  const ids = Array.from({ length: n }, () => crypto.randomUUID());
  {
    const store = await openStore(file);
    store.db.exec("BEGIN");
    for (let i = 0; i < n; i++) {
      const p = person(i, ids);
      store.saveItems("account", [[p.account.id, JSON.stringify(p.account)]], []);
      store.saveItems("sign_in", [[p.signIn[0], JSON.stringify(p.signIn[1])]], []);
      store.saveItems("cloud", [[p.account.id, JSON.stringify(p.save)]], []);
    }
    store.db.exec("COMMIT");
    store.db.close();
  }
  const start = async () => { const store = await openStore(file); let game; const took = ms(() => { game = createGameServer({ store, autoTournaments: false }); game.tick(); }); return { store, game, took }; };
  // Goes through everybody, only when the server before did not keep the index.
  let run = await start();
  const first = run.took;
  run.store.db.close();
  run = null;
  const before = mb();
  run = await start();
  const { accounts } = run.game._internals, row = { accounts: n, "first start ms": first, "start ms": run.took, "MB started": mb() - before };
  const board = () => accounts.ranks.byCoins(ids[5], 20);
  row["first leaderboard ms"] = ms(board);
  row["leaderboard ms"] = ms(board);
  row["MB with leaderboard"] = mb() - before;
  for (let i = 0; i < Math.min(n, 3000); i++) accounts.get(ids[i]);
  row["MB and 3,000 in use"] = mb() - before;
  row["by email ms"] = ms(() => { if (!accounts.findByEmail(`player${n - 1}@example.com`)) throw Error("not found"); });
  row["delete ms"] = ms(() => { const gone = ids[n - 2]; for (const a of accounts.whoKnows(gone)) { a.friends = a.friends.filter((x) => x !== gone); accounts.saveAccounts(a.id); } accounts.remove(gone); });
  run.store.db.close();
  fs.rmSync(dir, { recursive: true, force: true });
  return Object.fromEntries(Object.entries(row).map(([k, v]) => [k, Math.round(v * 10) / 10]));
}
(async () => {
  const rows = [];
  for (const n of process.argv.slice(2).map(Number)) rows.push(await measure(n));
  for (const row of rows) console.log(JSON.stringify(row));
  process.exit(0);
})();
