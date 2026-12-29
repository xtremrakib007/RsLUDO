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
    };
  }

  load(name, fallback) {
    try {
      const value = JSON.parse(fs.readFileSync(path.join(this.dir, this.files[name]), "utf8"));
      return value ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  save(name, value) {
    fs.mkdirSync(this.dir, { recursive: true });
    const file = path.join(this.dir, this.files[name]);
    fs.writeFileSync(file + ".tmp", JSON.stringify(value, null, 2));
    fs.renameSync(file + ".tmp", file);
  }
}

/** In-memory store for tests. */
class MemoryStore {
  constructor() { this.data = {}; }
  load(name, fallback) { return name in this.data ? structuredClone(this.data[name]) : fallback; }
  save(name, value) { this.data[name] = structuredClone(value); }
}

module.exports = { JsonStore, MemoryStore };
