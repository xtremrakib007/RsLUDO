// Durable Object storage for the game server: each collection (accounts,
// sessions, history, tournaments, live state, cloud saves) is one JSON
// document in SQLite, split into chunks to stay under the row size limit.
// Same synchronous load/save interface as JsonStore in ../src/store.js.

const CHUNK = 512 * 1024;

export class SqlStore {
  constructor(sql) {
    this.sql = sql;
    sql.exec("CREATE TABLE IF NOT EXISTS docs (name TEXT NOT NULL, part INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (name, part))");
  }

  load(name, fallback) {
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
    const text = JSON.stringify(value);
    // Statements without an await in between commit together.
    this.sql.exec("DELETE FROM docs WHERE name = ?", name);
    for (let i = 0, part = 0; i < text.length || part === 0; i += CHUNK, part++) {
      this.sql.exec("INSERT INTO docs (name, part, data) VALUES (?, ?, ?)", name, part, text.slice(i, i + CHUNK));
    }
  }

  get(key) { return this.load("meta:" + key, null); }
  set(key, value) { this.save("meta:" + key, value); }
}
