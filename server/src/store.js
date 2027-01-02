"use strict";
// Small durable JSON store. Each collection is one file written atomically
// (temp file + rename). Fine for a single-process deployment; replace with a
// transactional database before running more than one server instance.
const fs = require("node:fs");
const path = require("node:path");

class JsonStore {
  constructor(dir) {
    this.dir = dir;
    this.files = {
      accounts: "accounts.json",
      sessions: "sessions.json",
      history: "match-history.json",
      tournaments: "tournaments.json",
      live: "live-state.json",
      cloud: "cloud-saves.json",
      reports: "reports.json",
      league: "league.json",
      live_settings: "live-settings.json",
      backups: "backups.json",
      match_key: "match-key.json",
    };
  }

  fileOf(name) { return path.join(this.dir, this.files[name] || name + ".json"); }
  load(name, fallback) {
    try {
      const value = JSON.parse(fs.readFileSync(this.fileOf(name), "utf8"));
      return value ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  save(name, value) {
    fs.mkdirSync(this.dir, { recursive: true });
    const file = this.fileOf(name);
    fs.writeFileSync(file + ".tmp", JSON.stringify(value, null, 2));
    fs.renameSync(file + ".tmp", file);
  }

  // Many small items of one kind (rooms, sessions), each in its own file.
  itemDir(kind) { return path.join(this.dir, "live-" + kind); }
  loadItems(kind) {
    let names = [];
    try { names = fs.readdirSync(this.itemDir(kind)); } catch (_) { /* none yet */ }
    return names.filter((n) => n.endsWith(".json")).map((n) => [decodeURIComponent(n.slice(0, -5)), fs.readFileSync(path.join(this.itemDir(kind), n), "utf8")]);
  }
  /** One of them; null when there is none. */
  loadItem(kind, id) {
    try { return fs.readFileSync(path.join(this.itemDir(kind), encodeURIComponent(id) + ".json"), "utf8"); } catch (_) { return null; }
  }
  /** The ids that begin with `start`, in order. */
  itemIds(kind, start = "") {
    let names = [];
    try { names = fs.readdirSync(this.itemDir(kind)); } catch (_) { /* none yet */ }
    const begin = encodeURIComponent(start);
    return names.filter((n) => n.endsWith(".json") && n.startsWith(begin)).map((n) => decodeURIComponent(n.slice(0, -5))).sort();
  }
  /** The next `limit` items after the id `after`, in the order of their ids. */
  itemsAfter(kind, after, limit) {
    return this.itemIds(kind).filter((id) => id > after).slice(0, limit).map((id) => [id, this.loadItem(kind, id)]);
  }
  countItems(kind) { return this.itemIds(kind).length; }
  /** puts: [[id, text]], gone: [id]. */
  saveItems(kind, puts, gone) {
    fs.mkdirSync(this.itemDir(kind), { recursive: true });
    const fileOf = (id) => path.join(this.itemDir(kind), encodeURIComponent(id) + ".json");
    for (const [id, text] of puts) {
      fs.writeFileSync(fileOf(id) + ".tmp", text);
      fs.renameSync(fileOf(id) + ".tmp", fileOf(id));
    }
    for (const id of gone) fs.rmSync(fileOf(id), { force: true });
  }
}

/** In-memory store for tests. */
class MemoryStore {
  constructor() { this.data = {}; }
  load(name, fallback) { return (name in this.data ? structuredClone(this.data[name]) : fallback) ?? fallback; }
  save(name, value) { this.data[name] = structuredClone(value); }
  items(kind) { this.kinds ??= {}; return (this.kinds[kind] ??= new Map()); }
  loadItems(kind) { return [...this.items(kind)]; }
  loadItem(kind, id) { return this.items(kind).get(id) ?? null; }
  itemIds(kind, start = "") { return [...this.items(kind).keys()].filter((id) => id.startsWith(start)).sort(); }
  itemsAfter(kind, after, limit) { return this.itemIds(kind).filter((id) => id > after).slice(0, limit).map((id) => [id, this.loadItem(kind, id)]); }
  countItems(kind) { return this.items(kind).size; }
  saveItems(kind, puts, gone) {
    for (const [id, text] of puts) this.items(kind).set(id, text);
    for (const id of gone) this.items(kind).delete(id);
  }
}

module.exports = { JsonStore, MemoryStore };
