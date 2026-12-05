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
