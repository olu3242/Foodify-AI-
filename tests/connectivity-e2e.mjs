import assert from 'node:assert/strict';
import {certifyConnectivity} from '../vercel-runtime/server/probe.mjs';
const base={VERCEL_ENV:'preview',FD_CONNECTIVITY_MODE:'synthetic-readonly',FD_NEON_PROBE_URL:'postgresql://foodify_connectivity_probe:synthetic-test-only@fixture.neon.tech/foodify_synthetic?sslmode=verify-full'};
const row={purpose:'synthetic-preview',version:1,isolated_database:true,restricted_identity:true,read_only:true,no_ddl:true,marker_read_only:true,no_runtime_membership:true,no_application_tables:true};
let calls=0;const check=async(env=base,method='GET',value=row)=>certifyConnectivity({method,env,queryFactory:()=>async(text,params)=>{calls++;assert.match(text,/fd_environment/);assert.deepEqual(params,[]);return {rows:[value]}}});
let r=await check();assert.equal(r.status,200);assert.equal(Object.keys(r.body.checks).length,8);assert.equal(r.body.operationalApi,false);assert.equal(r.body.productionGate,'HOLD');
const before=calls;
for(const env of [{...base,VERCEL_ENV:'production'},{...base,VERCEL_ENV:'development'},{...base,FD_CONNECTIVITY_MODE:'enabled'},{...base,FD_NEON_PROBE_URL:undefined},{...base,FD_NEON_PROBE_URL:base.FD_NEON_PROBE_URL.replace('foodify_connectivity_probe','foodify_migrator')},{...base,FD_NEON_PROBE_URL:base.FD_NEON_PROBE_URL.replace('verify-full','disable')},{...base,FD_NEON_PROBE_URL:base.FD_NEON_PROBE_URL.replace('fixture.neon.tech','fixture.example')}]){
 r=await check(env);assert.equal(r.status,503);assert.equal(r.body.productionGate,'HOLD');
}
assert.equal((await check(base,'POST')).status,405);assert.equal(calls,before);
for(const k of Object.keys(row)){let bad={...row,[k]:false};r=await check(base,'GET',bad);assert.equal(r.status,503);assert.deepEqual(r.body.checks,{})}
r=await certifyConnectivity({method:'GET',env:base,queryFactory:()=>async()=>{throw Error('secret should not appear')}});assert.equal(r.status,503);assert.ok(!JSON.stringify(r).includes('secret should not appear'));
console.log('PASS: read-only success, production and method denial, credential boundary, eight database conditions, generic errors, irreversible HOLD');
