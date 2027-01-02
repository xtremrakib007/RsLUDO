// Durable Object storage for the game server: each collection (accounts,
// sessions, history, tournaments, live state, cloud saves) is one JSON
// document in SQLite, split into chunks to stay under the row size limit.
// Same synchronous load/save interface as JsonStore in ../src/store.js.

const CHUNK = 512 * 1024;

export class SqlStore {
  /** `later`: writes nothing at all until something is saved. */
  constructor(sql, { later = false } = {}) {
    this.sql = sql;
    this.ready = false;
    /** Rows written since the start: Cloudflare counts them per day. */
    this.rows = 0;
    if (!later || sql.exec("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'items'").toArray().length) this.prepare();
  }

  prepare() {
    if (this.ready) return;
    this.ready = true;
    this.sql.exec("CREATE TABLE IF NOT EXISTS docs (name TEXT NOT NULL, part INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (name, part))");
    // Rooms and sessions: one row each, so a roll writes one small row.
    this.sql.exec("CREATE TABLE IF NOT EXISTS items (kind TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY (kind, id)) WITHOUT ROWID");
  }

  load(name, fallback) {
    if (!this.ready) return fallback;
    const rows = this.sql.exec("SELECT data FROM docs WHERE name = ? ORDER BY part", name).toArray();
    if (rows.length === 0) return fallback;
    try {
      const value = JSON.parse(rows.map((r) => r.data).join(""));
      return value ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  save(name, value) {
    this.prepare();
    const text = JSON.stringify(value);
    // Statements without an await in between commit together.
    this.sql.exec("DELETE FROM docs WHERE name = ?", name);
    for (let i = 0, part = 0; i < text.length || part === 0; i += CHUNK, part++) {
      this.sql.exec("INSERT INTO docs (name, part, data) VALUES (?, ?, ?)", name, part, text.slice(i, i + CHUNK));
      this.rows += 2; // the old part and the new one
    }
  }

  loadItems(kind) {
    if (!this.ready) return [];
    return this.sql.exec("SELECT id, data FROM items WHERE kind = ?", kind).toArray().map((r) => [r.id, r.data]);
  }

  /** puts: [[id, text]], gone: [id]. */
  saveItems(kind, puts, gone) {
    this.prepare();
    this.rows += puts.length + gone.length;
    for (const [id, text] of puts) this.sql.exec("INSERT INTO items (kind, id, data) VALUES (?, ?, ?) ON CONFLICT (kind, id) DO UPDATE SET data = excluded.data", kind, id, text);
    for (const id of gone) this.sql.exec("DELETE FROM items WHERE kind = ? AND id = ?", kind, id);
  }

  get(key) { return this.load("meta:" + key, null); }
  set(key, value) { this.save("meta:" + key, value); }
}
