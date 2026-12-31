import assert from 'node:assert/strict';
import {pumpOne} from '../portability/b24.4/worker-adapter.mjs';
const token='00000000-0000-4000-8000-000000000001',proof='a'.repeat(64);
const context={mode:'synthetic-event-sync',releaseGate:'HOLD',expectedTenant:'synthetic-a'};
function fake({role='fd244_worker_a',tenant='synthetic-a',db='foodify_synthetic',event={seq:'23',lease_token:token,envelope_hash:proof,action:'handoff',attempt:1},outcome='committed',throwAck=false}={}){
 const calls=[];return {calls,async query(q,p){calls.push([q,p]);if(q.includes('current_database'))return {rows:[{role,tenant,db}]};if(q.includes('claim'))return {rows:event?[event]:[]};if(throwAck)throw Error('sensitive driver detail');return {rows:[{outcome}]};}};
}
let c=fake();assert.deepEqual(await pumpOne(c,context),{status:'committed',productionGate:'HOLD'});
assert.deepEqual(c.calls[2][1],['23',token,proof]);
c=fake();assert.equal((await pumpOne(c,{...context,releaseGate:'GO'})).status,'blocked');assert.equal(c.calls.length,0);
for(const override of [{role:'foodify_migrator'},{tenant:'synthetic-b'},{db:'production'}]){c=fake(override);assert.equal((await pumpOne(c,context)).status,'blocked');assert.equal(c.calls.length,1);}
c=fake({event:null});assert.equal((await pumpOne(c,context)).status,'idle');
c=fake({outcome:'replay'});assert.equal((await pumpOne(c,context)).status,'replay');
c=fake({throwAck:true});assert.deepEqual(await pumpOne(c,context),{status:'retry',productionGate:'HOLD'});assert.equal(c.calls.length,3);
c=fake({event:{seq:'23;DROP',lease_token:token,envelope_hash:proof,action:'handoff',attempt:1}});assert.equal((await pumpOne(c,context)).status,'retry');assert.equal(c.calls.length,2);
console.log('PASS: guarded worker adapter, bound identity, parameterization, idle/replay, invalid payload and ambiguous completion');
