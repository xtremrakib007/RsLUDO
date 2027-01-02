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
/** Records on the disk, read only when the server asks, as in Cloudflare's SQLite. */
class DiskStore {
  constructor(dir) { this.dir = dir; }
  file(name) { return path.join(this.dir, name.replace(/\W/g, "_")); }
  load(name, fallback) { try { return JSON.parse(fs.readFileSync(this.file("doc_" + name), "utf8")); } catch (_) { return fallback; } }
  save(name, value) { fs.writeFileSync(this.file("doc_" + name), JSON.stringify(value)); }
  loadItems(kind) { try { return fs.readFileSync(this.file("items_" + kind), "utf8").trimEnd().split("\n").map((l) => { const at = l.indexOf("\t"); return [l.slice(0, at), l.slice(at + 1)]; }); } catch (_) { return []; } }
  saveItems() {}
}
const mb = () => { global.gc(); global.gc(); return process.memoryUsage().heapUsed / 1048576; };

const rows = [];
for (const n of process.argv.slice(2).map(Number)) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rsludo-memory-"));
  const out = Object.fromEntries(["account", "sign_in", "cloud"].map((k) => [k, fs.openSync(path.join(dir, "items_" + k), "w")]));
  {
    const ids = Array.from({ length: n }, () => crypto.randomUUID());
    for (let i = 0; i < n; i++) {
      const p = person(i, ids);
      fs.writeSync(out.account, p.account.id + "\t" + JSON.stringify(p.account) + "\n");
      fs.writeSync(out.sign_in, p.signIn[0] + "\t" + JSON.stringify(p.signIn[1]) + "\n");
      fs.writeSync(out.cloud, p.account.id + "\t" + JSON.stringify(p.save) + "\n");
    }
  }
  for (const fd of Object.values(out)) fs.closeSync(fd);
  const before = mb(), t = performance.now();
  const game = createGameServer({ store: new DiskStore(dir), autoTournaments: false });
  const started = performance.now() - t, kept = mb() - before;
  let worst = 0;
  const time = (job) => { const a = performance.now(); job(); return Math.round(performance.now() - a); };
  worst = time(() => game.tick());
  rows.push({ accounts: n, "MB kept": Math.round(kept), "MB for 100,000": Math.round((kept / n) * 100_000), "start ms": Math.round(started), "first tick ms": worst });
  fs.rmSync(dir, { recursive: true, force: true });
}
console.table(rows);
process.exit(0);
