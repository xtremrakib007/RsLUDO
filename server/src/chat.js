"use strict";
// In-match social features: text chat, quick emoji reactions and voice chat.
//
// Everything is scoped to the room the player is seated in. Nothing here touches
// the match itself, so chat can never change a game. Voice is relayed through the
// server as small compressed audio frames (the app sends them only while someone
// is talking); the server never stores or inspects the audio.
const crypto = require("node:crypto");

/** Quick reactions the app can show as pictures. Anything else is rejected. */
const EMOTES = ["laugh", "love", "wow", "cry", "angry", "cool", "heart", "fire", "star", "thumbs_up"];
const MAX_TEXT = 120;
const HISTORY_LIMIT = 30;
/** Largest voice frame accepted, in base64 characters (about 0.3 s of 16 kHz ADPCM). */
const MAX_VOICE_FRAME = 6000;
/** Shortest voice piece the app may send. Told to the app in CHAT_HISTORY; short pieces keep voice live. */
const VOICE_PIECE_MS = 80;
/** Per-player limits: [count, window ms]. VOICE_DATA leaves room for bursts after a network hiccup. */
const LIMITS = {
  CHAT_SEND: [6, 15_000],
  EMOTE: [8, 10_000],
  VOICE_STATE: [20, 10_000],
  VOICE_DATA: [40, 2_000],
};

// Common English swear words and slurs. Matched as whole words (with simple
// letter swaps like 0/o and 1/i), and replaced by asterisks.
const BLOCKED_WORDS = [
  "fuck", "fucker", "fucking", "fuk", "fck", "shit", "shitty", "bullshit", "bitch", "bitches", "bastard",
  "asshole", "ass", "arse", "dick", "dickhead", "cock", "pussy", "cunt", "twat", "wanker", "slut", "whore",
  "motherfucker", "mf", "wtf", "stfu", "nigger", "nigga", "faggot", "fag", "retard", "retarded", "damn",
  "piss", "pissed", "prick", "douche", "bollocks", "kys",
];
const LEET = { "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i" };
const blocked = new Set(BLOCKED_WORDS);

function normalizeWord(word) {
  let out = "";
  for (const ch of word.toLowerCase()) out += LEET[ch] || ch;
  // "fuuuck" -> "fuck"
  return out.replace(/[^a-z]/g, "").replace(/(.)\1{2,}/g, "$1");
}

/** Removes control characters, links and blocked words; returns "" for nothing left to send. */
function cleanText(value) {
  let text = String(value ?? "").replace(/[\x00-\x1f\x7f\u200b-\u200f\u2028-\u202e\u2066-\u2069]/g, " ");
  text = text.replace(/\s+/g, " ").trim();
  // No links in a family game: they are a common way to spam or scam players.
  text = text.replace(/\b(?:https?:\/\/|www\.)\S+/gi, "[link]");
  text = Array.from(text).slice(0, MAX_TEXT).join("");
  text = text.replace(/[\p{L}\p{N}@$!]+/gu, (word) => {
    const plain = normalizeWord(word);
    return plain && blocked.has(plain) ? "*".repeat(Array.from(word).length) : word;
  });
  return text.trim();
}

/**
 * Adds the social commands to a game server.
 * `hooks`: { rooms, players, findMember, sendTo, send, clock, blockedBetween, chatMuted }.
 * Players who blocked one another get nothing from each other; a player the admin muted
 * can read and listen but not write, react or talk.
 */
function createMatchChat(hooks) {
  const { rooms, players, findMember, sendTo, send, clock } = hooks;
  const history = new Map(); // room id -> recent chat messages
  const voice = new Map(); // room id -> Map(player id -> { listening, mic })
  const buckets = new Map();

  function allowed(session, type) {
    const [limit, windowMs] = LIMITS[type];
    const key = session.id + ":" + type;
    const now = clock();
    const bucket = buckets.get(key);
    if (!bucket || now - bucket.started_at >= windowMs) { buckets.set(key, { started_at: now, count: 1 }); return true; }
    if (bucket.count >= limit) return false;
    bucket.count++;
    return true;
  }

  /** The room this player is seated in, and their seat. */
  function seated(session) {
    const room = rooms.get(session.room_id);
    const member = room && findMember(room, session.id);
    if (!room || !member) throw Error("ROOM_NOT_FOUND");
    return { room, member };
  }

  /** Connected players currently in the room (except `exceptId`). */
  function audience(room, exceptId = null) {
    const out = [];
    for (const m of room.seats) {
      if (!m || m.id === exceptId) continue;
      const p = players.get(m.id);
      if (p && p.connected && p.room_id === room.id) out.push(p);
    }
    return out;
  }
  /** The players in the room who get what `session` says (blocked players do not). */
  function listeners(room, session, exceptId = null) {
    return audience(room, exceptId).filter((p) => p === session || !hooks.blockedBetween(p, session));
  }

  function prune() {
    for (const roomId of history.keys()) if (!rooms.has(roomId)) history.delete(roomId);
    for (const roomId of voice.keys()) if (!rooms.has(roomId)) voice.delete(roomId);
    if (buckets.size > 5000) {
      const now = clock();
      for (const [key, b] of buckets) if (now - b.started_at > 60_000) buckets.delete(key);
    }
  }

  function voicePlayers(room) {
    const states = voice.get(room.id) || new Map();
    const out = [];
    for (const p of audience(room)) {
      const s = states.get(p.id);
      if (s && (s.listening || s.mic)) out.push({ player_id: p.id, seat: findMember(room, p.id).seat, listening: !!s.listening, mic: !!s.mic });
    }
    return out;
  }

  function broadcastVoice(room) {
    const payload = { type: "VOICE_STATE", players: voicePlayers(room) };
    for (const p of audience(room)) sendTo(p, payload);
  }

  const commands = {
    CHAT_SEND(ws, session, msg) {
      const { room, member } = seated(session);
      if (hooks.isOff("chat")) throw Error("FEATURE_OFF");
      if (hooks.chatMuted(session)) throw Error("CHAT_MUTED");
      if (!allowed(session, "CHAT_SEND")) throw Error("CHAT_TOO_FAST");
      const text = cleanText(msg.text);
      if (!text) return;
      const message = { id: crypto.randomUUID(), player_id: session.id, seat: member.seat, display_name: session.name, text, at: new Date(clock()).toISOString() };
      prune();
      const list = history.get(room.id) || [];
      list.push(message);
      if (list.length > HISTORY_LIMIT) list.splice(0, list.length - HISTORY_LIMIT);
      history.set(room.id, list);
      for (const p of listeners(room, session)) sendTo(p, { type: "CHAT", message });
    },
    EMOTE(ws, session, msg) {
      const { room, member } = seated(session);
      if (hooks.isOff("chat")) throw Error("FEATURE_OFF");
      if (hooks.chatMuted(session)) throw Error("CHAT_MUTED");
      const emote = String(msg.emote || "");
      if (!EMOTES.includes(emote)) throw Error("UNKNOWN_EMOTE");
      if (!allowed(session, "EMOTE")) throw Error("CHAT_TOO_FAST");
      for (const p of listeners(room, session)) sendTo(p, { type: "EMOTE", player_id: session.id, seat: member.seat, emote });
    },
    CHAT_HISTORY(ws, session) {
      const { room } = seated(session);
      const messages = (history.get(room.id) || []).filter((m) => {
        const from = players.get(m.player_id);
        return !from || from === session || !hooks.blockedBetween(from, session);
      });
      send(ws, { type: "CHAT_HISTORY", messages, voice: { piece_ms: VOICE_PIECE_MS } });
      send(ws, { type: "VOICE_STATE", players: voicePlayers(room) });
    },
    /** { listening: hear others, mic: send my voice } */
    VOICE_STATE(ws, session, msg) {
      // Leaving a match turns voice off; the room may be gone by then, which is fine.
      if (!msg.listening && !msg.mic && !rooms.get(session.room_id)) return;
      const { room } = seated(session);
      if ((msg.listening || msg.mic) && hooks.isOff("voice")) throw Error("FEATURE_OFF");
      if (!allowed(session, "VOICE_STATE")) throw Error("CHAT_TOO_FAST");
      prune();
      const states = voice.get(room.id) || new Map();
      if (msg.mic && hooks.chatMuted(session)) throw Error("CHAT_MUTED");
      const mic = !!msg.mic;
      states.set(session.id, { listening: !!msg.listening || mic, mic });
      voice.set(room.id, states);
      broadcastVoice(room);
    },
    /** One compressed audio frame; relayed to everyone in the room who listens. */
    VOICE_DATA(ws, session, msg) {
      const room = rooms.get(session.room_id);
      const member = room && findMember(room, session.id);
      if (!member) return;
      const states = voice.get(room.id);
      const mine = states && states.get(session.id);
      if (!mine || !mine.mic || hooks.isOff("voice") || hooks.chatMuted(session)) return;
      const data = msg.data;
      if (typeof data !== "string" || data.length === 0 || data.length > MAX_VOICE_FRAME || !/^[A-Za-z0-9+/=]+$/.test(data)) return;
      // Too many frames: drop quietly; an error per frame would flood the player.
      if (!allowed(session, "VOICE_DATA")) return;
      const payload = { type: "VOICE_DATA", player_id: session.id, seat: member.seat, seq: Number(msg.seq) | 0, rate: 16000, data };
      for (const p of listeners(room, session, session.id)) {
        const s = states.get(p.id);
        if (s && s.listening) sendTo(p, payload);
      }
    },
  };

  /** A player left the room or disconnected: tell the others their voice is off. */
  function playerGone(session, roomId) {
    const states = voice.get(roomId);
    if (!states || !states.delete(session.id)) return;
    const room = rooms.get(roomId);
    if (room) broadcastVoice(room);
  }

  /** What a match kept on its own needs to carry on after being put to sleep (match_room.js). */
  function dump(roomId) { return { messages: history.get(roomId) || [], voice: [...(voice.get(roomId) || [])] }; }
  function restore(roomId, saved, isHere) {
    history.set(roomId, saved.messages || []);
    voice.set(roomId, new Map((saved.voice || []).filter(([playerId]) => isHere(playerId))));
  }

  return { commands, playerGone, dump, restore, _history: history, _voice: voice };
}

module.exports = { createMatchChat, cleanText, EMOTES, MAX_TEXT };
