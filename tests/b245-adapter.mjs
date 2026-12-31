import assert from 'node:assert/strict';
import {runBatch} from '../portability/b24.5/runtime-adapter.mjs';
const config={mode:'synthetic-enterprise-bus',releaseGate:'HOLD',worker:'fd245_a_ops1',tenant:'synthetic-a',subscriber:'operations'};
const event={token:'00000000-0000-4000-8000-000000000001',batch_hash:'a'.repeat(64),first_seq:'1',last_seq:'4',event_count:4};
function fake(o={}){const calls=[];return{calls,async query(q,p){calls.push([q,p]);if(q.includes('current_database'))return{rows:[{db:o.db??'foodify_synthetic',role:o.role??config.worker}]};if(q.includes('claim'))return{rows:o.idle?[]:[o.event??event]};if(o.error)throw Error('private SQL error');return{rows:[{outcome:o.outcome??'committed'}]};}}}
let c=fake();assert.equal((await runBatch(c,config)).status,'committed');assert.deepEqual(c.calls[2][1],[event.token,event.batch_hash]);
for(const override of [{releaseGate:'GO'},{tenant:'synthetic-b'},{subscriber:'assurance'},{worker:'foodify_migrator'}]){c=fake();assert.equal((await runBatch(c,{...config,...override})).status,'blocked');assert.equal(c.calls.length,0);}
for(const override of [{role:'fd245_b_ops'},{db:'production'}]){c=fake(override);assert.equal((await runBatch(c,config)).status,'blocked');assert.equal(c.calls.length,1);}
c=fake({idle:true});assert.equal((await runBatch(c,config)).status,'idle-or-contained');
c=fake({event:{...event,last_seq:'33'}});assert.equal((await runBatch(c,config)).status,'retry');assert.equal(c.calls.length,2);
c=fake({error:true});assert.deepEqual(await runBatch(c,config),{status:'retry',productionGate:'HOLD'});
c=fake({outcome:'replay'});assert.equal((await runBatch(c,config)).status,'replay');
console.log('PASS: partition-bound adapter, mode/gate/identity denial, safe batch shape, parameterized ACK, sanitized retry.');
