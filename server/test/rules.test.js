"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const {freshState,legalMoves,applyRoll,applyMove} = require("../src/index.js");
test("server creates 2-seat state and requires a six to leave base",()=>{
 const s=freshState([0,2]); assert.deepEqual(legalMoves(s,5),[]); assert.equal(legalMoves(s,6).length,4);
});
test("server applies roll and legal pawn movement",()=>{
 const s=freshState([0,2]); const roll=applyRoll(s,6); assert.equal(roll[0].type,"ROLLED"); assert.equal(s.phase,1);
 const events=applyMove(s,0); assert.equal(events[0].type,"PAWN_MOVED"); assert.equal(s.progress[0][0],0); assert.equal(s.phase,0);
});
test("illegal pawn index cannot mutate canonical state",()=>{
 const s=freshState([0,2]); applyRoll(s,6); const before=JSON.stringify(s); assert.throws(()=>applyMove(s,8)); assert.equal(JSON.stringify(s),before);
});

test("server captures an opponent pawn only on a non-safe square",()=>{
 const s=freshState([0,2]);
 s.progress[0][0]=5;
 s.progress[2][0]=32;
 s.phase=1; s.last_roll=1;
 const events=applyMove(s,0);
 assert.ok(events.some(e=>e.type==="PAWN_CAPTURED"&&e.victim_seat===2));
 assert.equal(s.progress[2][0],-1);
});
test("server: one pawn cannot capture a pair and shares the square",()=>{
 const s=freshState([0,2]);
 s.progress[0][0]=5;
 s.progress[2][0]=32; s.progress[2][1]=32; // seat-2 pair on track 6
 s.phase=1; s.last_roll=1;
 const events=applyMove(s,0);
 assert.ok(!events.some(e=>e.type==="PAWN_CAPTURED"));
 assert.deepEqual([s.progress[2][0],s.progress[2][1],s.progress[0][0]],[32,32,6]);
 assert.equal(s.phase,0); assert.equal(s.turn_index,1,"no capture, no extra roll");
});
test("server: a second pawn joining captures the pair (2 vs 2)",()=>{
 const s=freshState([0,2]);
 s.progress[0][0]=5; s.progress[0][1]=6;
 s.progress[2][0]=32; s.progress[2][1]=32;
 s.phase=1; s.last_roll=1;
 const events=applyMove(s,0);
 const caps=events.filter(e=>e.type==="PAWN_CAPTURED");
 assert.equal(caps.length,2);
 assert.ok(caps.every(e=>e.pawn===0&&e.victim_seat===2&&e.from===32));
 assert.deepEqual([s.progress[2][0],s.progress[2][1]],[-1,-1]);
 assert.equal(s.turn_index,0,"capture gives another roll");
});
test("server: two pawns cannot capture three, and colours count separately",()=>{
 const s=freshState([0,1,2]);
 s.progress[0][0]=5; s.progress[0][1]=6;
 s.progress[2][0]=32; s.progress[2][1]=32; s.progress[2][2]=32; // three seat-2 pawns on track 6
 s.progress[1][0]=45; // lone seat-1 pawn on track 6
 s.phase=1; s.last_roll=1;
 const events=applyMove(s,0);
 const caps=events.filter(e=>e.type==="PAWN_CAPTURED");
 assert.equal(caps.length,1); assert.equal(caps[0].victim_seat,1);
 assert.deepEqual(s.progress[2].slice(0,3),[32,32,32]);
});
test("server grants the configured classic bonus turn when a pawn reaches home",()=>{
 const s=freshState([0,2]);
 s.progress[0][0]=55;
 s.phase=1; s.last_roll=1;
 const events=applyMove(s,0);
 assert.ok(events.some(e=>e.type==="PAWN_FINISHED"));
 assert.equal(s.phase,0);
 assert.equal(s.turn_index,0);
});


test("rate limiter allows a bounded burst then rejects until the window resets",()=>{
 const {consumeRateLimit}=require("../src/index.js");
 const key="test-rate-"+Math.random();
 assert.equal(consumeRateLimit(key,2,1000,10000),true);
 assert.equal(consumeRateLimit(key,2,1000,10001),true);
 assert.equal(consumeRateLimit(key,2,1000,10002),false);
 assert.equal(consumeRateLimit(key,2,1000,11001),true);
});

test("display names strip control characters and enforce the length limit",()=>{
 const {safeDisplayName}=require("../src/index.js");
 assert.equal(safeDisplayName("  Player\n\u0007One  "),"PlayerOne");
 assert.equal(safeDisplayName("ABCDEFGHIJKLMNOPQRSTUVWXYZ"),"ABCDEFGHIJKLMNOPQR");
 assert.equal(safeDisplayName("   "),"Guest");
});


test("3-player games seat Red, Green and Yellow and play on until 1st, 2nd and 3rd are decided",()=>{
 const {seatsFor,ranking}=require("../src/rules.js");
 assert.deepEqual(seatsFor(3),[0,1,2]);
 const s=freshState(seatsFor(3));
 for(const seat of [0,1]){
  s.turn_index=s.seats.indexOf(seat);
  s.progress[seat]=[56,56,56,55];
  s.phase=1; s.last_roll=1;
  const events=applyMove(s,3);
  assert.ok(events.some(e=>e.type==="PLAYER_FINISHED"&&e.place===s.finish_order.length));
  assert.equal(events.some(e=>e.type==="GAME_OVER"),seat===1,"game over only once one player is left");
 }
 assert.deepEqual(ranking(s),[0,1,2]);
});
