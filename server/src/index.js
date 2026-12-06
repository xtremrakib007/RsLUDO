"use strict";
const http = require("node:http");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { WebSocketServer, WebSocket } = require("ws");

const PORT = Number(process.env.PORT || 8787);
const DATA_DIR = process.env.RSLUDO_DATA_DIR || path.join(__dirname, "..", "data");
const HISTORY_FILE = path.join(DATA_DIR, "match-history.json");
const MAX_FRAME = 16 * 1024;
const RECONNECT_MS = 90_000;
const LOBBY_TTL_MS = 30 * 60_000;
const RATE_WINDOWS = { HELLO: [8, 60_000], CREATE_ROOM: [5, 10 * 60_000], JOIN_ROOM: [8, 60_000], QUICK_MATCH: [8, 60_000], DEFAULT: [40, 10_000] };
const rateBuckets = new Map();
const rooms = new Map();
const sockets = new Map();
const players = new Map();
let history = [];

const seatsFor = (n) => n === 2 ? [0, 2] : [0, 1, 2, 3];
const id = () => crypto.randomUUID();
const code = () => crypto.randomBytes(4).toString("hex").toUpperCase();
function consumeRateLimit(key, limit, windowMs, now = Date.now()) {
  const bucket = rateBuckets.get(key);
  if (!bucket || now - bucket.started_at >= windowMs) {
    rateBuckets.set(key, { started_at: now, count: 1 });
    return true;
  }
  if (bucket.count >= limit) return false;
  bucket.count++;
  return true;
}
function safeDisplayName(value) {
  return String(value || "Guest").replace(/[\x00-\x1f\x7f]/g, "").trim().slice(0, 18) || "Guest";
}
const die = () => crypto.randomInt(1, 7);
const safeSend = (ws, obj) => { if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(obj)); };
const fail = (ws, reason, message) => safeSend(ws, { type: "ERROR", reason, message });
const phaseName = (n) => ["AWAITING_ROLL", "AWAITING_MOVE", "GAME_OVER"][n] || "AWAITING_ROLL";

function freshState(seats) {
  const progress = {};
  for (const seat of seats) progress[seat] = [-1, -1, -1, -1];
  return { schema_version: 1, seats: [...seats], progress, turn_index: 0, phase: 0, last_roll: 0, consecutive_sixes: 0, finish_order: [], sequence: 0 };
}
function currentSeat(s) { return s.seats[s.turn_index]; }
function trackIndex(seat, p) { return p < 0 || p > 50 ? -1 : (seat * 13 + p) % 52; }
function isSafe(i) { return [0, 8, 13, 21, 26, 34, 39, 47].includes(i); }
function target(from, roll) {
  if (from === -1) return roll === 6 ? 0 : -2;
  if (from >= 56) return -2;
  const to = from + roll;
  return to > 56 ? -2 : to;
}
function legalMoves(s, roll) {
  const seat = currentSeat(s), out = [];
  for (let pawn = 0; pawn < 4; pawn++) {
    const from = s.progress[seat][pawn], to = target(from, roll);
    if (to >= 0) out.push({ seat, pawn, from, to });
  }
  return out;
}
function nextTurn(s) {
  s.consecutive_sixes = 0;
  s.phase = 0;
  for (let i = 0; i < s.seats.length; i++) {
    s.turn_index = (s.turn_index + 1) % s.seats.length;
    if (!s.finish_order.includes(currentSeat(s))) break;
  }
}
function finished(s, seat) { return s.progress[seat].filter(p => p === 56).length === 4; }
function ranking(s) {
  const result = [...s.finish_order];
  const rest = s.seats.filter(seat => !result.includes(seat)).sort((a,b) => s.progress[b].reduce((x,p)=>x+p+1,0)-s.progress[a].reduce((x,p)=>x+p+1,0));
  return result.concat(rest);
}
function applyRoll(s, roll) {
  if (s.phase !== 0) throw Error("ROLL_NOT_ALLOWED");
  s.last_roll = roll;
  if (roll === 6) s.consecutive_sixes++; else s.consecutive_sixes = 0;
  if (roll === 6 && s.consecutive_sixes >= 3) { nextTurn(s); return [{type:"THREE_SIXES"}]; }
  if (legalMoves(s, roll).length === 0) { nextTurn(s); return [{type:"NO_MOVES"}]; }
  s.phase = 1;
  return [{type:"ROLLED", seat:currentSeat(s), value:roll}];
}
function applyMove(s, pawn) {
  if (s.phase !== 1) throw Error("MOVE_NOT_ALLOWED");
  const move = legalMoves(s, s.last_roll).find(m => m.pawn === pawn);
  if (!move) throw Error("ILLEGAL_MOVE");
  const events = [{type:"PAWN_MOVED", ...move}];
  s.progress[move.seat][pawn] = move.to;
  const track = trackIndex(move.seat, move.to);
  let captured = false;
  if (track >= 0 && !isSafe(track)) {
    for (const seat of s.seats) if (seat !== move.seat) {
      for (let p = 0; p < 4; p++) if (trackIndex(seat, s.progress[seat][p]) === track) {
        const from = s.progress[seat][p]; s.progress[seat][p] = -1;
        events.push({type:"PAWN_CAPTURED", seat:move.seat, pawn, victim_seat:seat, victim_pawn:p, track_index:track, from});
        captured = true;
      }
    }
  }
  let extra = s.last_roll === 6 || captured;
  if (move.to === 56) { events.push({type:"PAWN_FINISHED", seat:move.seat, pawn}); extra = true; }
  if (move.to === 56 && finished(s, move.seat)) {
    s.finish_order.push(move.seat);
    events.push({type:"PLAYER_FINISHED", seat:move.seat, place:s.finish_order.length});
    if (s.finish_order.length >= s.seats.length - 1) {
      s.phase = 2; events.push({type:"GAME_OVER", winner:s.finish_order[0], ranking:ranking(s)});
      return events;
    }
    extra = false;
  }
  if (extra) s.phase = 0; else nextTurn(s);
  return events;
}
function snapshot(room) {
  return { room_id:room.id, code:room.code, status:room.status, player_count:room.player_count,
    host_id:room.host_id, players:room.seats.map(p=>p ? {player_id:p.id, display_name:p.name, seat:p.seat, ready:p.ready, connected:p.connected} : null),
    match_id:room.match_id, state:room.state ? structuredClone(room.state) : null };
}
function broadcast(room, message) {
  const payload = { ...message, room: snapshot(room) };
  for (const p of room.seats) if (p && p.ws) safeSend(p.ws, payload);
}
function persistResult(room) {
  const row = { result_id:id(), match_id:room.match_id, room_id:room.id, completed_at:new Date().toISOString(), ranking:ranking(room.state), players:room.seats.filter(Boolean).map(p=>({player_id:p.id, display_name:p.name, seat:p.seat})), final_state:room.state };
  history.push(row);
  fs.mkdirSync(DATA_DIR, {recursive:true});
  fs.writeFileSync(HISTORY_FILE + ".tmp", JSON.stringify(history, null, 2));
  fs.renameSync(HISTORY_FILE + ".tmp", HISTORY_FILE);
  return row;
}
function sendRoom(room) { broadcast(room, {type:"ROOM_SNAPSHOT"}); }
function createRoom(player, count) {
  if (![2,4].includes(count)) throw Error("INVALID_PLAYER_COUNT");
  let joinCode = code();
  while ([...rooms.values()].some(existing => existing.code === joinCode)) joinCode = code();
  const room = {id:id(), code:joinCode, status:"LOBBY", player_count:count, host_id:player.id, seats:Array(count).fill(null), match_id:null, state:null, action_results:new Map(), created_at:Date.now()};
  const seatIds = seatsFor(count);
  room.seats = seatIds.map((seat,i) => i === 0 ? {...player, seat, ready:true, connected:true} : null);
  rooms.set(room.id, room); player.room_id = room.id; player.seat = seatIds[0];
  return room;
}
function joinRoom(player, room) {
  if (!room || room.status !== "LOBBY" || room.seats.every(Boolean)) throw Error("ROOM_UNAVAILABLE");
  if (player.room_id) throw Error("ALREADY_IN_ROOM");
  const seat = seatsFor(room.player_count).find(s => !room.seats.some(p => p && p.seat === s));
  const slot = room.seats.findIndex(p => p === null);
  room.seats[slot] = {...player, seat, ready:false, connected:true};
  player.room_id = room.id; player.seat = seat;
}
function handle(ws, player, msg) {
  if (!msg || typeof msg.type !== "string") return fail(ws,"BAD_MESSAGE","Invalid message.");
  const ip = ws.clientIp || "unknown";
  if (!consumeRateLimit(ip + ":ALL", 120, 10_000)) return fail(ws, "RATE_LIMITED", "Too many requests. Please wait and try again.");
  const [limit, windowMs] = RATE_WINDOWS[msg.type] || RATE_WINDOWS.DEFAULT;
  if (!consumeRateLimit(ip + ":" + msg.type, limit, windowMs)) return fail(ws, "RATE_LIMITED", "Too many requests. Please wait and try again.");
  try {
    if (msg.type === "HELLO") {
      const token = typeof msg.reconnect_token === "string" ? msg.reconnect_token : "";
      let existing = token ? [...players.values()].find(p=>p.token===token) : null;
      if (existing) { Object.assign(existing, {ws, connected:true, name:safeDisplayName(msg.display_name || existing.name)}); player = existing; }
      else {
        player = {id:id(), token:crypto.randomBytes(32).toString("hex"), name:safeDisplayName(msg.display_name), ws, room_id:null, seat:null, connected:true};
        players.set(player.id,player);
      }
      ws.player = player;
      safeSend(ws,{type:"WELCOME",player_id:player.id,reconnect_token:player.token,protocol_version:1});
      if (player.room_id) { const room=rooms.get(player.room_id); if(room) { const p=room.seats.find(x=>x&&x.id===player.id); if(p){p.ws=ws;p.connected=true;} sendRoom(room); safeSend(ws,{type:"RESYNC",room:snapshot(room)}); } }
      return;
    }
    if (!ws.player) return fail(ws,"AUTH_REQUIRED","Connect with HELLO first.");
    player = ws.player;
    if (msg.type === "CREATE_ROOM") {
      if (player.room_id) throw Error("ALREADY_IN_ROOM");
      const room=createRoom(player,Number(msg.player_count||2)); sendRoom(room);
      safeSend(ws,{type:"ROOM_CREATED",room:snapshot(room)}); return;
    }
    if (msg.type === "JOIN_ROOM") {
      if (player.room_id) throw Error("ALREADY_IN_ROOM");
      const joinCode = String(msg.code || "").trim().toUpperCase();
      if (!/^[A-F0-9]{8}$/.test(joinCode)) throw Error("INVALID_ROOM_CODE");
      const room=[...rooms.values()].find(r=>r.code===joinCode);
      joinRoom(player,room); sendRoom(room); return;
    }
    if (msg.type === "QUICK_MATCH") {
      if (player.room_id) throw Error("ALREADY_IN_ROOM");
      const count=Number(msg.player_count||2);
      let room=[...rooms.values()].find(r=>r.status==="LOBBY"&&r.player_count===count&&r.seats.some(p=>p)&&r.seats.some(p=>!p));
      if (!room) room=createRoom(player,count); else joinRoom(player,room);
      sendRoom(room); safeSend(ws,{type:"MATCHMAKING_STATUS",status:"SEARCHING",room:snapshot(room)}); return;
    }
    if (msg.type === "SET_READY") {
      const room=rooms.get(player.room_id); if(!room||room.status!=="LOBBY") throw Error("ROOM_NOT_FOUND");
      const member=room.seats.find(p=>p&&p.id===player.id); if(!member) throw Error("NOT_MEMBER");
      member.ready=!!msg.ready; sendRoom(room); return;
    }
    if (msg.type === "START_MATCH") {
      const room=rooms.get(player.room_id); if(!room||room.host_id!==player.id) throw Error("HOST_ONLY");
      if(room.seats.some(p=>!p||!p.ready)) throw Error("PLAYERS_NOT_READY");
      room.status="PLAYING"; room.match_id=id(); room.state=freshState(seatsFor(room.player_count));
      broadcast(room,{type:"MATCH_STARTED",match_id:room.match_id,sequence:0}); return;
    }
    if (msg.type === "ROLL_REQUEST" || msg.type === "MOVE_REQUEST" || msg.type === "RESYNC_REQUEST") {
      const room=rooms.get(player.room_id); if(!room||room.status!=="PLAYING") throw Error("MATCH_NOT_ACTIVE");
      const member=room.seats.find(p=>p&&p.id===player.id); if(!member||member.seat!==currentSeat(room.state)) throw Error("NOT_YOUR_TURN");
      if(msg.type==="RESYNC_REQUEST"){safeSend(ws,{type:"RESYNC",room:snapshot(room)});return;}
      const actionId=String(msg.action_id||"");
      if(!/^[a-f0-9-]{16,64}$/i.test(actionId)) throw Error("INVALID_ACTION_ID");
      const actionKey=player.id+":"+actionId;
      if(room.action_results.has(actionKey)){safeSend(ws,{...room.action_results.get(actionKey),room:snapshot(room),duplicate:true});return;}
      const events=msg.type==="ROLL_REQUEST"?applyRoll(room.state,die()):applyMove(room.state,Number(msg.pawn_index));
      room.state.sequence++;
      const accepted={type:"MATCH_EVENT",events,sequence:room.state.sequence};
      room.action_results.set(actionKey,accepted);
      if(room.action_results.size>5000) room.action_results.delete(room.action_results.keys().next().value);
      broadcast(room,accepted);
      if(room.state.phase===2){const result=persistResult(room);broadcast(room,{type:"MATCH_COMPLETED",result});room.status="COMPLETED";room.completed_at=Date.now();}
      return;
    }
    if (msg.type === "LEAVE_ROOM") {
      const room=rooms.get(player.room_id); if(room && room.status==="PLAYING") throw Error("MATCH_IN_PROGRESS"); if(room){const slot=room.seats.findIndex(p=>p&&p.id===player.id);if(slot>=0)room.seats[slot]=null;player.room_id=null;player.seat=null;if(room.seats.every(p=>!p))rooms.delete(room.id);else{if(room.host_id===player.id)room.host_id=room.seats.find(Boolean).id;sendRoom(room);}} return;
    }
    fail(ws,"UNKNOWN_COMMAND","Unsupported command.");
  } catch (e) { fail(ws,String(e.message||"REQUEST_FAILED"),"That online action could not be completed."); }
}
function boot() {
  fs.mkdirSync(DATA_DIR,{recursive:true});
  try { history=JSON.parse(fs.readFileSync(HISTORY_FILE,"utf8")); } catch (_) { history=[]; }
  const server=http.createServer((req,res)=>{
    if(req.url==="/health"){const activeMatches=[...rooms.values()].filter(r=>r.status==="PLAYING").length;res.writeHead(200,{"content-type":"application/json","cache-control":"no-store"});res.end(JSON.stringify({ok:true,service:"rsludo-online",protocol:1,uptime_seconds:Math.floor(process.uptime()),rooms:rooms.size,active_matches:activeMatches,connected_players:[...players.values()].filter(p=>p.connected).length}));return;}
    if(req.url==="/"){res.writeHead(200,{"content-type":"text/plain"});res.end("RsLUDO online server");return;}
    res.writeHead(404);res.end();
  });
  const wss=new WebSocketServer({server,maxPayload:MAX_FRAME});
  wss.on("connection",(ws, request)=>{
    ws.clientIp = request.socket.remoteAddress || "unknown";
    ws.on("message",raw=>{try{handle(ws,ws.player,JSON.parse(raw.toString()));}catch(_){fail(ws,"BAD_JSON","Invalid request.");}});
    ws.on("close",()=>{const p=ws.player;if(!p||p.ws!==ws)return;p.connected=false;p.disconnected_at=Date.now();const room=rooms.get(p.room_id);if(room){const m=room.seats.find(x=>x&&x.id===p.id);if(m)m.connected=false;setTimeout(()=>{const current=rooms.get(room.id);if(!current)return;const member=current.seats.find(x=>x&&x.id===p.id);if(member&&!member.connected&&Date.now()-p.disconnected_at>=RECONNECT_MS){member.expired=true;sendRoom(current);}},RECONNECT_MS);sendRoom(room);}});
  });
  const cleanup = setInterval(() => {
    const now = Date.now();
    for (const [roomId, room] of rooms) {
      if (room.status === "LOBBY" && now - room.created_at > LOBBY_TTL_MS) {
        for (const member of room.seats) {
          if (!member) continue;
          const session = players.get(member.id);
          if (session) { session.room_id = null; session.seat = null; }
          if (member.ws) safeSend(member.ws, { type: "ROOM_CLOSED", reason: "LOBBY_EXPIRED" });
        }
        rooms.delete(roomId);
      } else if (room.status === "COMPLETED" && now - (room.completed_at || now) > 10 * 60_000) {
        for (const member of room.seats) {
          if (!member) continue;
          const session = players.get(member.id);
          if (session) { session.room_id = null; session.seat = null; }
        }
        rooms.delete(roomId);
      }
    }
    for (const [key, bucket] of rateBuckets) if (now - bucket.started_at > 10 * 60_000) rateBuckets.delete(key);
  }, 60_000);
  cleanup.unref();
  server.listen(PORT,"0.0.0.0",()=>process.stdout.write("RsLUDO online listening on "+PORT+"\\n"));
}
if(require.main===module)boot();
module.exports={freshState,legalMoves,applyRoll,applyMove,ranking,consumeRateLimit,safeDisplayName};
