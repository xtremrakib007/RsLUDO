"use strict";
// Big collections (accounts, sign-ins, cloud saves, match history) kept one record each,
// so one player's change writes one small record instead of everybody's.
//
// Until 2027 each was one document. The match history still has that document, as a copy:
// written anew once a day, and at once when something had to be deleted. Accounts, sign-ins
// and cloud saves have none any more (retireDoc), for there can be too many of them to hold
// at once. When an older server has run and left a document, the next start notices and takes
// over what it changed, added or deleted; everything it left alone stays as the records have it.
const { hash } = require("./live_saver");

const BACKUP_MS = 24 * 60 * 60_000;
/** Document name -> the kind of its records, and how the document is made of [id, value] pairs. */
const KINDS = {
  accounts: { kind: "account", fromDoc: (doc) => doc.map((a) => [a.id, a]), toDoc: (pairs) => pairs.map(([, a]) => a) },
  sessions: { kind: "sign_in", fromDoc: (doc) => Object.entries(doc), toDoc: (pairs) => Object.fromEntries(pairs) },
  cloud: { kind: "cloud", fromDoc: (doc) => Object.entries(doc), toDoc: (pairs) => Object.fromEntries(pairs) },
  history: { kind: "result", fromDoc: (doc) => doc.map((row, i) => [resultKey(row, i), row]), toDoc: (pairs) => pairs.map(([, row]) => row) },
};
/** In the order the matches ended. */
function resultKey(row, i = 0) { return (row.completed_at || "") + "|" + (row.result_id || row.match_id || String(i).padStart(8, "0")); }

function readItems(store, kind) {
  const pairs = [];
  for (const [id, text] of store.loadItems(kind)) {
    // A record that cannot be read stays where it is, for a person to look at.
    try { pairs.push([id, JSON.parse(text)]); } catch (_) { console.error("unreadable record:", kind, id); }
  }
  return pairs.sort((a, b) => (a[0] < b[0] ? -1 : 1));
}

/** `backups: false` for a match on its own, which keeps its one result only until it is handed over. */
function createRecords({ store, name, clock = Date.now, backups = true }) {
  const { kind, fromDoc, toDoc } = KINDS[name];
  const saved = new Map(); // id -> hash of what is stored
  let backupAt = 0;

  /** [[id, value]], oldest first for history. `copy: false` writes no copy after taking a document over. */
  function load({ copy = true } = {}) {
    const items = readItems(store, kind);
    for (const [id, value] of items) saved.set(id, hash(JSON.stringify(value)));
    if (!backups) return items;
    const note = store.load("backups", {})[name];
    const doc = store.load(name, null);
    if (doc === null || (note && note.hash === hash(JSON.stringify(doc)))) {
      backupAt = note ? note.at : 0;
      return items;
    }
    // Written by a server from before this change, starting from the last backup.
    const pairs = new Map(note ? items : []), then = (note && note.entries) || {}, now = new Map(fromDoc(doc));
    for (const [id, value] of now) if (then[id] !== hash(JSON.stringify(value))) pairs.set(id, value);
    for (const id of Object.keys(then)) if (!now.has(id)) pairs.delete(id);
    sync(pairs);
    if (copy) backup(pairs);
    return [...pairs].sort((a, b) => (name === "history" && a[0] !== b[0] ? (a[0] < b[0] ? -1 : 1) : 0));
  }
  function write(pairs, gone) {
    const puts = [];
    for (const [id, value] of pairs) {
      const text = JSON.stringify(value), sum = hash(text);
      if (saved.get(id) === sum) continue;
      saved.set(id, sum);
      puts.push([id, text]);
    }
    const drops = gone.filter((id) => saved.delete(id));
    if (puts.length || drops.length) store.saveItems(kind, puts, drops);
  }
  const put = (id, value) => write([[id, value]], []);
  const drop = (ids) => write([], ids);
  /** Compares everything: writes what changed and removes what is no longer there. */
  function sync(map) { write(map, [...saved.keys()].filter((id) => !map.has(id))); }

  function backup(map) {
    if (!backups) return;
    const doc = toDoc([...map]);
    store.save(name, doc);
    backupAt = clock();
    const entries = Object.fromEntries([...map].map(([id, value]) => [id, hash(JSON.stringify(value))]));
    store.save("backups", { ...store.load("backups", {}), [name]: { at: backupAt, hash: hash(JSON.stringify(doc)), entries } });
  }
  const backupDue = () => backups && clock() - backupAt >= BACKUP_MS;
  return { load, put, drop, sync, backup, backupDue };
}

/** Takes over the document an older server left, if there is one, and then does without it. */
function retireDoc(store, name) {
  if (store.load(name, null) === null) return;
  createRecords({ store, name }).load({ copy: false });
  store.save(name, null);
  // Should an older server write a new one: what it has comes on top, nobody else is missing.
  store.save("backups", { ...store.load("backups", {}), [name]: { at: 0, hash: hash("null"), entries: {} } });
}

/** Everything in one piece, as the document looks (tests and tools). */
function readAll(store, name) { return KINDS[name].toDoc(readItems(store, KINDS[name].kind)); }

module.exports = { createRecords, retireDoc, readAll, resultKey };
