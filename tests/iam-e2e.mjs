import {createHmac} from 'node:crypto';import assert from 'node:assert/strict';import{DatabaseSync}from'node:sqlite';import{readFileSync}from'node:fs';import{api}from'../worker/backend.mjs';
const sql=new DatabaseSync(':memory:');for(const f of ['0001_backend.sql','0002_enterprise_iam.sql'])sql.exec(readFileSync('drizzle/'+f,'utf8'));let checks=0;const DB={prepare(q){return{bind(...args){return{async first(){return sql.prepare(q).get(...args)},async run(){const r=sql.prepare(q).run(...args);return{meta:{changes:Number(r.changes)}}}}}}}};const origin='https://foodify.test',owner={subject:'owner',email:'owner@example.test'},env={DB,FD_OWNER_EMAIL:owner.email,FD_IAM_MFA_KEY:'a'.repeat(64)},tokens=new Map();
async function req(path,{who=owner,body,tenant,source=origin,session,mfa}={}){const h={'Content-Type':'application/json',Origin:source};if(who){h['oai-authenticated-user-id']=who.subject;h['oai-authenticated-user-email']=who.email}if(session)h['x-foodify-session']=session;if(mfa!==null&&(mfa||tokens.get(who?.subject)))h['x-foodify-mfa']=mfa||tokens.get(who.subject);let url=new URL(origin+'/api/'+path);if(tenant)url.searchParams.set('tenant',tenant);let r=await api(new Request(url,{method:body?'POST':'GET',headers:h,...(body?{body:JSON.stringify(body)}:{})}),env);return{code:r.status,...await r.json()}}
async function expect(path,opts,code){let r=await req(path,opts);assert.equal(r.code,code,JSON.stringify(r));checks++;return r}const eq=(a,b)=>{assert.deepEqual(a,b);checks++};const roles=['Consumer','Sponsor','Food company','Merchant','Institution','AI operations'];const kinds=['claim','campaign','commitment','redemption','program','advice'];
await expect('iam/bootstrap',{who:null,body:{}},401);await expect('iam/bootstrap',{who:{subject:'bad',email:'bad@example.test'},body:{}},403);await expect('iam/bootstrap',{body:{},source:'https://evil.test'},403);const {tenant}=await expect('iam/bootstrap',{body:{}},200);const t2=(await expect('iam/bootstrap',{body:{}},200)).tenant;eq(t2,tenant);await expect('iam/invite',{body:{tenant,email:'evil@example.test',role:'Administrator'}},422);
async function enroll(who,tenant){let setup=await expect('iam/mfa/setup',{who,body:{tenant}},200);let bits=0,v=0,bytes=[];for(let c of setup.secret){v=(v<<5)|'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c);bits+=5;if(bits>=8)bytes.push((v>>>(bits-=8))&255)}let b=Buffer.alloc(8);b.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));let h=createHmac('sha1',Buffer.from(bytes)).update(b).digest(),code=String((h.readUInt32BE(h.at(-1)&15)&0x7fffffff)%1000000).padStart(6,'0');let confirmed=await expect('iam/mfa/confirm',{who,body:{tenant,code}},200);tokens.set(who.subject,confirmed.token);await expect('iam/mfa/verify',{who,body:{tenant,code}},403);return confirmed.token}
await expect('iam/invite',{body:{tenant,email:'without-mfa@example.test',role:'Consumer'}},403);await enroll(owner,tenant);
const members=[];for(let i=0;i<roles.length;i++){const who={subject:'subject-'+i,email:'persona-'+i+'@example.test'};const invite=await expect('iam/invite',{body:{tenant,email:who.email,role:roles[i]}},200);await expect('iam/accept',{who:{subject:'wrong',email:'wrong@example.test'},body:{tenant,token:invite.token}},403);const m=await expect('iam/accept',{who,body:{tenant,token:invite.token,role:'Administrator'}},200);eq(m.member.role,roles[i]);members.push({who,member:m.member});await enroll(who,tenant);await expect('iam/accept',{who,body:{tenant,token:invite.token}},403);const ctx=await expect('iam/context',{who,tenant},200);eq(ctx.member.role,roles[i]);eq(ctx.members,[]);eq(ctx.audit,[]);eq(ctx.invitations,[]);await expect('iam/invite',{who,body:{tenant,email:'other@example.test',role:'Consumer'}},403);await expect('iam/resource',{who,body:{tenant,kind:'review',name:'Unauthorized'}},403);await expect('session',{who,body:{persona:'Administrator'}},403);const good=await expect('iam/resource',{who,body:{tenant,kind:kinds[i],name:'Synthetic '+roles[i],owner:'owner',role:'Administrator'}},200);eq(good.resource.owner,m.member.id);await expect('iam/resource?id='+good.resource.id,{who,tenant},200);members[i].resource=good.resource.id;console.log(roles[i]+': independent identity, least privilege, ownership and legacy bypass denial PASS')}
for(let i=0;i<members.length;i++){let x=members[i],other=members[(i+1)%members.length];await expect('iam/resource?id='+other.resource,{who:x.who,tenant},404);eq((await expect('iam/context',{who:x.who,tenant},200)).resources.length,1)}
let admin=await expect('iam/context',{tenant},200);eq(admin.member.role,'Administrator');eq(admin.members.length,7);eq(admin.resources.length,6);eq(admin.auditVerified,true);await expect('iam/membership',{body:{tenant,memberId:admin.member.id,status:'Revoked',reason:'attempt'}},403);const [consumer,sponsor,company,merchant,institution,ai]=members.map(x=>x.who);
const view=(who=owner,t=tenant)=>expect('iam/operations',{who,tenant:t},200);
async function op(who,action,data={},code=200,extra={}){return expect('iam/operate',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code)}
await op(consumer,'onboard',{name:'Synthetic family',attest:true,area:true},403,{mfa:null});
for(const who of [consumer,sponsor,company,merchant,institution]){let a=await op(who,'onboard',{name:'Synthetic account',attest:true,area:true});await op(who,'review',{caseId:a.ref,approve:true,reason:'Self approval'},403);await op(owner,'review',{caseId:a.ref,approve:true,reason:'Synthetic verification'});}
for(const who of [consumer,sponsor,company,merchant,institution,ai])await op(who,'draw',{confirm:true},403);
await op(consumer,'claim',{campaign:'missing'},409);
let funding=await op(sponsor,'campaign',{name:'Food access',budget:50000,credit:2500,foodOnly:true});
let commitment=await op(company,'commitment',{name:'Food company',budget:20000,credit:1000,foodOnly:true});
let program=await op(institution,'program',{name:'Shared prosperity',budget:50000,credit:1000,foodOnly:true});
await op(ai,'recommend',{caseId:funding.ref,agent:'FD-AGT-001'});let advice=await view(ai);eq(advice.cases.every(c=>!('owner'in c)&&!('details'in c)),true);
await op(ai,'review',{caseId:funding.ref,approve:true,reason:'Unauthorized'},403);
for(const x of [funding,commitment,program])await op(owner,'review',{caseId:x.ref,approve:true,reason:'Human verified funding'});
let claim=await op(consumer,'claim',{campaign:funding.ref});await op(owner,'review',{caseId:claim.ref,approve:true,reason:'Human verified eligibility'});eq((await view(consumer)).balance,2500);
await op(consumer,'claim',{campaign:funding.ref},409);
await op(consumer,'enter',{adult:true,rules:true,fee:1},422);let entry=await op(consumer,'enter',{adult:true,rules:true,fee:0});await op(owner,'review',{caseId:entry.ref,approve:true,reason:'Free eligibility'});
let proposal=await op(institution,'draw-proposal',{campaign:program.ref});await op(owner,'draw',{caseId:proposal.ref,confirm:true,reason:'Synthetic draw approval'});let cv=await view(consumer);eq(cv.balance,27500);eq(cv.notices.some(n=>n.message.includes('prize')),true);let dv=await view();eq(dv.draws[0].approvedBy!==dv.draws[0].proposedBy,true);
let t=await op(consumer,'token',{merchant:members[3].member.id,amount:2500});await op(sponsor,'redeem',{token:t.ref,foodOnly:true},403);await op(merchant,'redeem',{token:t.ref,foodOnly:false},409);let red=await Promise.all([req('iam/operate',{who:merchant,body:{tenant,action:'redeem',data:{token:t.ref,foodOnly:true},requestId:crypto.randomUUID()}}),req('iam/operate',{who:merchant,body:{tenant,action:'redeem',data:{token:t.ref,foodOnly:true},requestId:crypto.randomUUID()}})]);eq(red.map(x=>x.code).sort(),[200,409]);eq((await view(consumer)).balance,25000);
let settle=await op(merchant,'settlement');await op(merchant,'settle',{caseId:settle.ref,confirm:true,reason:'Self settlement'},403);await op(owner,'settle',{caseId:settle.ref,confirm:true,reason:'Human reimbursement approval'});eq((await view(merchant)).redemptions[0].settled,true);
for(let a of ['lesson','concept','mission','goal','support'])await op(consumer,a,{name:'Synthetic '+a});let a=(await view(consumer)).activities;await op(owner,'feedback',{activity:a.find(x=>x.type==='concept').id,reason:'Human feedback'});await op(owner,'closeSupport',{activity:a.find(x=>x.type==='support').id,reason:'Resolved'});eq((await view(sponsor)).ledger,[]);eq((await view(merchant)).tokens,[]);eq((await view(ai)).ledger,[]);eq((await view(ai)).draws,[]);
await op(consumer,'goal',{name:'Wrong token'},403,{mfa:tokens.get(sponsor.subject)});await expect('iam/operate',{who:consumer,body:{tenant,action:'goal',data:{name:'wrong tenant'},requestId:crypto.randomUUID()},source:'https://evil.test'},403);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B08.1 operational flow: seven MFA identities, free-entry draw, consent, ledger, single redemption, settlement, human approvals and scoped data PASS');
// Physical device evidence endpoint: synthetic request tests only, never physical device certification.
for(const who of [owner,consumer,sponsor,company,merchant,institution,ai]){
 let status=await expect('iam/mfa/status',{who,tenant},200);eq(status.enrolled,true);eq(status.stepUp,true);eq((await expect('iam/mfa/status',{who,tenant,mfa:null},200)).stepUp,false);
 await expect('iam/device-challenge',{who,body:{tenant,device:'mobile'},mfa:null},403);
 for(const device of ['desktop','mobile']){let c=await expect('iam/device-challenge',{who,body:{tenant,device}},200),payload={tenant,nonce:c.nonce,code:c.phrase,device,width:device==='desktop'?1280:390,height:800,pointer:device==='desktop'?'mouse':'touch',physical:true,readable:true,controls:true,keyboard:true};await expect('iam/device-complete',{who,body:{...payload,physical:false}},422);await expect('iam/device-complete',{who,body:{...payload,width:device==='desktop'?390:1280}},422);await expect('iam/device-complete',{who,body:payload},200);await expect('iam/device-complete',{who,body:payload},409)}
 let own=await expect('iam/device-evidence',{who,tenant},200);if(who!==owner){eq(own.members.length,1);eq(own.members[0].checks.length,2)}
}
let allDevices=await expect('iam/device-evidence',{tenant},200);eq(allDevices.members.reduce((sum,m)=>sum+m.checks.length,0),14);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('Physical-device evidence API: role-bound MFA, required human claims, viewport constraints, one-time challenges and scoped audit PASS (synthetic requests only)');
// B09 disposable scenarios and independently approved tenant queue.
const getState=()=>sql.prepare('SELECT state_json FROM fd_iam_tenants WHERE tenant_id=?').get(tenant).state_json;
const preLab=getState();
await expect('iam/b09-lab',{who:sponsor,tenant},403);
await expect('iam/b09-lab',{who:null,tenant},401);
eq((await expect('iam/b09-lab',{tenant},200)).registry.length,8);
for(const [scenario,status] of [['approved','Completed'],['returned','Returned'],['stale','Escalated'],['unauthorized','Pending review']]){
 let result=await expect('iam/b09-lab',{body:{scenario},mfa:null},200);
 eq(result.job.status,status);eq(result.auditVerified,true);eq(result.ledgerEffects,0);eq(result.externalCalls,0);eq(result.productionGate,'HOLD');
}
eq(getState(),preLab);
const cmd=(who,action,data,code=200,extra={})=>expect('iam/agent-control',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
await expect('iam/agent-control',{who:consumer,tenant},403);
let b09case=await op(sponsor,'campaign',{name:'B09 synthetic queue',budget:10000,credit:1000,foodOnly:true});
await cmd(ai,'propose',{caseId:b09case.ref,agent:'FD-AGT-002'},403,{mfa:null});
await cmd(ai,'propose',{caseId:b09case.ref,agent:'FD-AGT-001'},409);
let request={tenant,action:'propose',data:{caseId:b09case.ref,agent:'FD-AGT-002'},requestId:crypto.randomUUID()};
let job=(await expect('iam/agent-control',{who:ai,body:request},200)).job;
eq((await expect('iam/agent-control',{who:ai,body:request},200)).replay,true);
await expect('iam/agent-control',{who:ai,body:{...request,data:{...request.data,agent:'FD-AGT-008'}}},409);
await cmd(ai,'propose',request.data,409);
await cmd(ai,'execute',{jobId:job.id},409);
await cmd(ai,'review',{jobId:job.id,decision:'approve',reason:'self'},403);
await cmd(owner,'review',{jobId:job.id,decision:'approve',reason:'synthetic review'});
await cmd(owner,'execute',{jobId:job.id},403);
const ledgerBefore=(await view()).ledger;
eq((await cmd(ai,'execute',{jobId:job.id})).job.status,'Completed');
await cmd(ai,'execute',{jobId:job.id},409);
eq((await view()).ledger,ledgerBefore);
eq((await view()).cases.find(x=>x.id===b09case.ref).status,'Pending');
let stale=(await cmd(ai,'propose',request.data)).job;
await cmd(owner,'review',{jobId:stale.id,decision:'approve',reason:'synthetic review'});
await op(owner,'review',{caseId:b09case.ref,approve:true,reason:'Case changes independently'});
eq((await cmd(ai,'execute',{jobId:stale.id})).job.status,'Escalated');
eq((await expect('iam/agent-control',{who:ai,tenant},200)).jobs.length,2);
eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B09 advisory lifecycle: disposable lab isolation, human approval, idempotency, role and MFA enforcement, stale escalation, no ledger change PASS');
// B10 report role scoping, aggregate safety, deterministic math and human review.
const beforeB10=getState();
await expect('iam/prosperity',{who:null,tenant},401);
await expect('iam/prosperity-lab',{who:consumer,body:{role:'Administrator',period:'Current'}},403);
for(const [who,role] of [[owner,'Administrator'],...members.map(x=>[x.who,x.member.role])]){
 let report=await expect('iam/prosperity',{who,tenant},200);eq(report.role,role);eq(report.synthetic,true);eq(report.productionGate,'HOLD');eq(report.canReview,role==='Administrator');eq(report.canPropose,role==='AI operations');
 eq(report.metrics.some(m=>m.key==='food'),true);eq(report.metrics.find(m=>m.key==='food').numerator,217);eq(report.metrics.find(m=>m.key==='food').denominator,300);eq(report.metrics.find(m=>m.key==='food').value,72.3);
 eq(report.areas.length,['Administrator','Institution','AI operations'].includes(role)?3:0);eq(JSON.stringify(report).includes('Small pilot'),false);eq(JSON.stringify(report).includes(owner.email),false);
 let preview=await expect('iam/prosperity-lab',{body:{role,period:'Baseline'},mfa:null},200);eq(preview.report.role,role);eq(preview.report.metrics.find(m=>m.key==='food').value,59);
}
eq((await expect('iam/prosperity',{tenant},200)).fairness.gap,23.8);
await expect('iam/prosperity?period=Invalid',{tenant},422);
await expect('iam/prosperity-lab',{body:{role:'Unknown',period:'Current'}},403);
for(const [scenario,status] of [['endorsed','Endorsed for planning'],['returned','Returned'],['blocked','Pending review']]){
 let r=await expect('iam/prosperity-lab',{body:{role:'Administrator',period:'Current',scenario},mfa:null},200);
 eq(r.recommendation.status,status);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.allocationEffects,0);eq(r.externalCalls,0);eq(r.recommendation.area,'West');eq(r.report.productionGate,'HOLD');
}
eq(getState(),beforeB10);
const plan=(who,action,data,code=200,extra={})=>expect('iam/prosperity',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let opsBeforeB10=JSON.parse(getState()).operations;
await plan(consumer,'propose',{period:'Current'},403);await plan(owner,'propose',{period:'Current'},403);await plan(ai,'propose',{period:'Current'},403,{mfa:null});
let b10req={tenant,action:'propose',requestId:crypto.randomUUID(),data:{period:'Current'}};
let rec=(await expect('iam/prosperity',{who:ai,body:b10req},200)).recommendation;
eq((await expect('iam/prosperity',{who:ai,body:b10req},200)).replay,true);
await expect('iam/prosperity',{who:ai,body:{...b10req,data:{period:'Baseline'}}},409);
await plan(ai,'propose',{period:'Current'},409);
await plan(ai,'review',{recommendationId:rec.id,decision:'endorse',reason:'self'},403);
await plan(owner,'review',{recommendationId:rec.id,decision:'endorse',reason:'human'},403,{mfa:null});
await plan(owner,'review',{recommendationId:rec.id,decision:'endorse',reason:''},422);
let result=await plan(owner,'review',{recommendationId:rec.id,decision:'endorse',reason:'Review outreach capacity'});eq(result.recommendation.status,'Endorsed for planning');eq(result.allocationEffects,0);
await plan(owner,'review',{recommendationId:rec.id,decision:'return',reason:'repeat'},409);
await plan(owner,'allocate',{recommendationId:rec.id},422);
eq((await expect('iam/prosperity',{who:sponsor,tenant},200)).recommendations.length,0);eq((await expect('iam/prosperity',{who:ai,tenant},200)).recommendations.length,1);
await plan(ai,'propose',{period:'Baseline'},409);let returnRec=(await plan(ai,'propose',{period:'Current'})).recommendation;eq((await plan(owner,'review',{recommendationId:returnRec.id,decision:'return',reason:'Need better evidence'})).recommendation.status,'Returned');
eq(JSON.parse(getState()).operations,opsBeforeB10);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B10: all seven role views, synthetic math, small cohort suppression, disposable scenarios, MFA, independent review, idempotency, no allocation or ledger change PASS');
// B11 funding planning: commitment authorization, forecasting, and transactional reservations.
const beforeB11=getState();
await expect('iam/funding',{who:null,tenant},401);
await expect('iam/funding-lab',{who:sponsor,body:{role:'Administrator',scenario:'Expected'}},403);
for(const [who,role] of [[owner,'Administrator'],...members.map(x=>[x.who,x.member.role])]){
 let v=await expect('iam/funding',{who,tenant},200);eq(v.role,role);eq(v.productionGate,'HOLD');eq(v.forecast.approvedCashPledges,0);eq(v.canReview,role==='Administrator');eq(v.canPropose,role==='AI operations');
 let l=await expect('iam/funding-lab',{body:{role,scenario:'Expected'},mfa:null},200);eq(l.view.role,role);eq(l.auditVerified,true);eq(l.ledgerEffects,0);eq(l.paymentEffects,0);
 if(['Administrator','Institution','AI operations'].includes(role)){eq(l.view.forecast.approvedCashPledges,30000000);eq(l.view.forecast.inKindUnits,3600);eq(l.view.forecast.food,16875000)}
 if(role==='Consumer')eq(l.view.commitments.length,0);
 if(role==='Sponsor')eq(l.view.commitments.length,3);
}
for(const [scenario,forecast,food] of [['Conservative',15000000,11250000],['Expected',22500000,16875000],['Optimistic',30000000,22500000]]){
 let l=await expect('iam/funding-lab',{body:{role:'Administrator',scenario},mfa:null},200);eq(l.view.forecast.forecast,forecast);eq(l.view.forecast.food,food);eq(l.view.forecast.food+l.view.forecast.operations+l.view.forecast.reserve,forecast);
}
for(const [flow,status] of [['endorse','Endorsed for planning'],['return','Returned'],['blocked','Pending review'],['overcapacity','Pending review']]){
 let l=await expect('iam/funding-lab',{body:{role:'Administrator',scenario:'Conservative',flow},mfa:null},200);eq(l.outcome,status);eq(l.auditVerified,true);eq(l.paymentEffects,0);eq(l.ledgerEffects,0);eq(l.externalCalls,0);eq(l.view.forecast.reserved,flow==='endorse'?3000000:0);
}
eq(getState(),beforeB11);
const fund=(who,action,data,code=200,extra={})=>expect('iam/funding',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
const cash={kind:'Corporate CSR',name:'Fictional test partner',amount:100000,foodOnly:true,noPurchase:true};
const opsBeforeB11=JSON.parse(getState()).operations;
await fund(consumer,'commit',cash,403);await fund(company,'commit',cash,403);await fund(sponsor,'commit',cash,403,{mfa:null});await fund(sponsor,'commit',{...cash,foodOnly:false},422);await fund(sponsor,'commit',{...cash,noPurchase:false},422);await fund(sponsor,'commit',{...cash,amount:-100},422);await fund(sponsor,'commit',{...cash,amount:100.5},422);
const b11req={tenant,action:'commit',requestId:crypto.randomUUID(),data:cash};
let pledge=(await expect('iam/funding',{who:sponsor,body:b11req},200)).record;
eq((await expect('iam/funding',{who:sponsor,body:b11req},200)).replay,true);
await expect('iam/funding',{who:sponsor,body:{...b11req,data:{...cash,amount:200000}}},409);
eq((await expect('iam/funding',{tenant},200)).forecast.approvedCashPledges,0);
await fund(sponsor,'review',{targetType:'commitment',targetId:pledge.id,decision:'endorse',reason:'self'},403);
let review={targetType:'commitment',targetId:pledge.id,decision:'endorse',reason:'Fictional verification'};
await fund(owner,'review',review,403,{mfa:null});
await fund(owner,'review',review);await fund(owner,'review',review,409);
let ink=(await fund(company,'commit',{kind:'Surplus food contribution',name:'Fictional surplus',amount:500,foodOnly:true,noPurchase:true})).record;
await fund(owner,'review',{...review,targetId:ink.id});
eq((await expect('iam/funding',{tenant},200)).forecast.inKindUnits,500);
eq((await expect('iam/funding',{tenant},200)).forecast.approvedCashPledges,100000);
eq((await expect('iam/funding',{who:ai,tenant},200)).commitments.length,0);
eq((await expect('iam/funding',{who:company,tenant},200)).commitments.length,1);
eq((await expect('iam/funding',{who:sponsor,tenant},200)).commitments.length,1);
await fund(ai,'propose',{area:'West',amount:40000,reason:'Too large'},409);
await fund(sponsor,'propose',{area:'West',amount:30000,reason:'Unauthorized'},403);
let p1=(await fund(ai,'propose',{area:'West',amount:30000,reason:'Fictional need'})).record;
let p2=(await fund(ai,'propose',{area:'North',amount:30000,reason:'Fictional need'})).record;
await fund(ai,'review',{...review,targetType:'allocation',targetId:p1.id},403);
let concurrent=await Promise.all([p1,p2].map(p=>req('iam/funding',{body:{tenant,action:'review',data:{...review,targetType:'allocation',targetId:p.id},requestId:crypto.randomUUID()}})));
eq(concurrent.map(x=>x.code).sort(),[200,409]);
let f=(await expect('iam/funding?scenario=Conservative',{tenant},200)).forecast;eq(f.reserved,30000);eq(f.available,7500);eq(f.shortfall,0);
await fund(owner,'pay',{targetId:p1.id},422);
eq(JSON.parse(getState()).operations,opsBeforeB11);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B11: seven role views, eight partner types, cash and in-kind segregation, forecasts, MFA, independent review, concurrent capacity enforcement and no payment PASS');
// B12 community planning, voluntary participation, scoped metrics and pilot readiness.
const beforeB12=getState();
await expect('iam/community',{who:null,tenant},401);
await expect('iam/community-lab',{who:consumer,body:{role:'Administrator',period:'Current'}},403);
for(const [who,role] of [[owner,'Administrator'],...members.map(x=>[x.who,x.member.role])]){
 let v=await expect('iam/community',{who,tenant},200);eq(v.report.role,role);eq(v.productionGate,'HOLD');eq(v.initiatives.length,0);eq(v.canReview,role==='Administrator');eq(v.canJoin,role==='Consumer');
 let l=await expect('iam/community-lab',{body:{role,period:'Current'},mfa:null},200);eq(l.view.report.role,role);eq(l.auditVerified,true);eq(l.ledgerEffects,0);eq(l.eligibilityEffects,0);eq(l.view.report.metrics.length,role==='Consumer'?0:5);
 if(role==='Administrator'){eq(l.view.initiatives.length,9);eq(l.view.report.areas.filter(x=>x.ready).map(x=>x.area),['North','South']);eq(l.view.report.metrics[0].value,1350);eq(l.view.report.metrics[1].value,37.8);eq(l.view.report.metrics[4].value,69.1)}
 if(role==='Consumer'){eq(l.view.catalog.length,4);eq(l.view.initiatives.length,4);eq(l.view.participation.length,0);eq(l.view.report.areas.length,0);eq(l.view.catalog.some(x=>x.kind==='Ambassador application'),false)}
 if(role==='Sponsor'){eq(l.view.initiatives.length,1);eq(l.view.catalog.length,0)}
}
let baselineB12=await expect('iam/community-lab',{body:{role:'Administrator',period:'Baseline'},mfa:null},200);eq(baselineB12.view.report.areas.some(x=>x.ready),false);
await expect('iam/community?period=bad',{tenant},422);
for(const [flow,outcome] of [['endorse','Endorsed for planning'],['return','Returned'],['blocked','Pending review'],['withdraw','Withdrawn'],['capacity','Capacity blocked'],['readiness','Pilot blocked']]){
 let r=await expect('iam/community-lab',{body:{role:'Administrator',period:'Current',flow},mfa:null},200);eq(r.outcome,outcome);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.eligibilityEffects,0);eq(r.externalCalls,0);
}
eq(getState(),beforeB12);
const comm=(who,action,data,code=200,extra={})=>expect('iam/community',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
const circle={kind:'FoodQuest learning circle',name:'Fictional learning circle',area:'North',capacity:1,voluntary:true,free:true,noFoodCondition:true};
const opsBeforeB12=JSON.parse(getState()).operations;
await comm(sponsor,'propose',circle,403);await comm(consumer,'propose',circle,403,{mfa:null});
for(const field of ['voluntary','free','noFoodCondition'])await comm(consumer,'propose',{...circle,[field]:false},422);
await comm(consumer,'propose',{...circle,capacity:0},422);
let b12req={tenant,action:'propose',data:circle,requestId:crypto.randomUUID()};
let c12=(await expect('iam/community',{who:consumer,body:b12req},200)).record;
eq((await expect('iam/community',{who:consumer,body:b12req},200)).replay,true);
await expect('iam/community',{who:consumer,body:{...b12req,data:{...circle,capacity:2}}},409);
await comm(consumer,'join',{initiativeId:c12.id,consent:true},404);
await comm(consumer,'review',{initiativeId:c12.id,decision:'endorse',reason:'Self'},403);
let c12review={initiativeId:c12.id,decision:'endorse',reason:'Fictional approved'};
await comm(owner,'review',c12review,403,{mfa:null});await comm(owner,'review',c12review);
await comm(owner,'review',c12review,409);
await comm(consumer,'join',{initiativeId:c12.id,consent:false},422);
await comm(sponsor,'join',{initiativeId:c12.id,consent:true},403);
let joined=(await comm(consumer,'join',{initiativeId:c12.id,consent:true})).record;eq(joined.status,'Joined');
await comm(consumer,'join',{initiativeId:c12.id,consent:true},409);
eq((await expect('iam/community',{who:consumer,tenant},200)).catalog[0].remaining,0);
eq((await comm(consumer,'withdraw',{initiativeId:c12.id})).record.status,'Withdrawn');
await comm(consumer,'withdraw',{initiativeId:c12.id},409);
eq((await expect('iam/community',{who:consumer,tenant},200)).catalog[0].remaining,1);
eq((await comm(consumer,'join',{initiativeId:c12.id,consent:true})).record.id,joined.id);
// Two distinct local synthetic Consumers compete for the last place.
const b12Second={subject:'b12-local-second',email:'b12-local-second@example.test'};
const b12Invite=await expect('iam/invite',{body:{tenant,email:b12Second.email,role:'Consumer'}},200);
await expect('iam/accept',{who:b12Second,body:{tenant,token:b12Invite.token}},200);await enroll(b12Second,tenant);
await comm(b12Second,'join',{initiativeId:c12.id,consent:true},409);
await comm(consumer,'withdraw',{initiativeId:c12.id});
let b12Race=await Promise.all([consumer,b12Second].map(who=>req('iam/community',{who,body:{tenant,action:'join',data:{initiativeId:c12.id,consent:true},requestId:crypto.randomUUID()}})));
eq(b12Race.map(x=>x.code).sort(),[200,409]);
eq((await expect('iam/community',{who:b12Second,tenant},200)).catalog[0].remaining,0);
await comm(ai,'propose',{...circle,kind:'Geographic pilot proposal',area:'West'},409);
let pilot=(await comm(ai,'propose',{...circle,kind:'Geographic pilot proposal',area:'North'})).record;
eq(pilot.readiness.ready,true);await comm(owner,'review',{initiativeId:pilot.id,decision:'endorse',reason:'For planning'});
await comm(owner,'activate',{initiativeId:pilot.id},422);
let ambassador=(await comm(consumer,'propose',{...circle,kind:'Ambassador application'})).record;
await comm(owner,'review',{initiativeId:ambassador.id,decision:'endorse',reason:'Planning only'});
eq((await expect('iam/context',{who:consumer,tenant},200)).member.role,'Consumer');
await comm(consumer,'join',{initiativeId:ambassador.id,consent:true},404);
eq((await expect('iam/community',{who:sponsor,tenant},200)).initiatives.length,0);
eq(JSON.parse(getState()).operations,opsBeforeB12);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B12: seven role views, nine initiative types, independent approval, consent and withdrawal, capacity, readiness, no food eligibility impact PASS');
// B13 bounded reliability simulator, incident lifecycle and release gate.
const beforeB13=getState();
await expect('iam/reliability',{who:null,tenant},401);
for(const who of [consumer,sponsor,company,merchant,institution]){await expect('iam/reliability',{who,tenant},403);await expect('iam/reliability-lab',{who,body:{profile:'Normal'}},403)}
await expect('iam/reliability-lab',{who:ai,body:{profile:'Normal'}},403);
let gov13=await expect('iam/reliability',{tenant},200);eq(gov13.gate.independentCertification,'NOT CERTIFIED');eq(gov13.gate.productionGate,'HOLD');eq(gov13.gate.releaseOverride,false);eq(gov13.gate.roles.length,7);eq(gov13.auditVerified,true);
let ai13=await expect('iam/reliability',{who:ai,tenant},200);eq(ai13.gate.roles,undefined);eq(ai13.auditVerified,null);eq(ai13.incidents.length,0);
for(const [profile,received,health] of [['Normal',2000,'Within model capacity'],['Surge',5500,'Degraded'],['Degraded',10000,'Backpressure']]){
 let r=await expect('iam/reliability-lab',{body:{profile},mfa:null},200);eq(r.load.received,received);eq(r.load.health,health);eq(r.load.conserved,true);eq(r.load.completed+r.load.queued+r.load.deferred,received);eq(r.load.series.length,10);eq(r.load.peak<=1500,true);eq(r.load.retries>0,true);eq(r.productionGate,'HOLD');eq(r.externalCalls,0);
}
await expect('iam/reliability?profile=bad',{tenant},422);
// Bounded parallel local API exercise; no hosted load or benchmark claim.
const b13Burst=await Promise.all(Array.from({length:30},(_,i)=>req('iam/reliability?profile='+['Normal','Surge','Degraded'][i%3],{who:ai,tenant})));
eq(b13Burst.every(x=>x.code===200&&x.load.conserved&&x.gate.productionGate==='HOLD'),true);eq(b13Burst.length,30);

for(const [flow,status] of [['recovered','Closed'],['returned','Returned'],['blocked','Pending review'],['premature','Pending review'],['escalated','Escalated']]){
 let r=await expect('iam/reliability-lab',{body:{profile:'Normal',flow},mfa:null},200);eq(r.incident.status,status);eq(r.auditVerified,true);eq(r.operationalEffects,0);eq(r.ledgerEffects,0);eq(r.externalCalls,0);eq(r.notices.length>0,true);
}
eq(getState(),beforeB13);
const svc=(who,action,data,code=200,extra={})=>expect('iam/reliability',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
const opsBeforeB13=JSON.parse(getState()).operations;
const incidentData={type:'Queue pressure',severity:'High',summary:'Fictional queue pressure'};
await svc(consumer,'report',incidentData,403);await svc(owner,'report',incidentData,403);await svc(ai,'report',incidentData,403,{mfa:null});await svc(ai,'report',{...incidentData,type:'Unknown'},422);
let b13Req={tenant,action:'report',data:incidentData,requestId:crypto.randomUUID()};
let inc=(await expect('iam/reliability',{who:ai,body:b13Req},200)).record;
eq((await expect('iam/reliability',{who:ai,body:b13Req},200)).replay,true);
await expect('iam/reliability',{who:ai,body:{...b13Req,data:{...incidentData,severity:'Low'}}},409);
let alert13=(await expect('iam/reliability',{tenant},200)).notices[0];
await svc(ai,'read',{noticeId:alert13.id},404);await svc(owner,'read',{noticeId:alert13.id},403,{mfa:null});eq((await svc(owner,'read',{noticeId:alert13.id})).record.read,true);await svc(owner,'read',{noticeId:alert13.id},409);
await svc(ai,'simulate',{incidentId:inc.id},409);
await svc(ai,'review',{incidentId:inc.id,decision:'approve',reason:'self'},403);
await svc(owner,'close',{incidentId:inc.id,reason:'Premature'},409);
await svc(owner,'review',{incidentId:inc.id,decision:'approve',reason:'Human review'},403,{mfa:null});
await svc(owner,'review',{incidentId:inc.id,decision:'approve',reason:'Human review'});
await svc(owner,'simulate',{incidentId:inc.id},403);
let recovered13=(await svc(ai,'simulate',{incidentId:inc.id})).record;
eq(recovered13.status,'Recovery simulated');eq(recovered13.recovery.modelHealth,'Within model capacity');eq(recovered13.recovery.priorHealth,'Degraded');
await svc(ai,'simulate',{incidentId:inc.id},409);
eq((await svc(owner,'close',{incidentId:inc.id,reason:'Verified fictional recovery'})).record.status,'Closed');
await svc(owner,'close',{incidentId:inc.id,reason:'Repeat'},409);
let audit13=(await svc(ai,'report',{...incidentData,type:'Audit integrity concern'})).record;
await svc(owner,'review',{incidentId:audit13.id,decision:'approve',reason:'Escalate concern'});
eq((await svc(ai,'simulate',{incidentId:audit13.id})).record.status,'Escalated');
await svc(owner,'close',{incidentId:audit13.id,reason:'Cannot close'},409);
await svc(owner,'activate',{incidentId:inc.id},422);
eq((await expect('iam/reliability',{tenant},200)).gate.productionGate,'HOLD');
eq(JSON.parse(getState()).operations,opsBeforeB13);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B13: three bounded queue profiles, conservation, incident lifecycle, independent approvals, scoped notices, audit escalation, release HOLD and zero operational effects PASS');
// B14 synthetic assurance, role scopes, consent, independent evidence and risks.
const beforeB14=getState();
await expect('iam/assurance',{who:null,tenant},401);
await expect('iam/assurance-lab',{who:ai,body:{role:'Administrator'}},403);
for(const [who,role] of [[owner,'Administrator'],...members.map(x=>[x.who,x.member.role])]){
 let v=await expect('iam/assurance',{who,tenant},200);eq(v.role,role);eq(v.productionGate,'HOLD');eq(v.canReview,role==='Administrator');eq(v.canTest,role==='AI operations');eq(v.controls.length,['Administrator','AI operations'].includes(role)?12:0);eq(v.consent.status,'Not opted in');eq(v.cases.length,0);
 let l=await expect('iam/assurance-lab',{body:{role},mfa:null},200);eq(l.view.role,role);eq(l.auditVerified,true);eq(l.ledgerEffects,0);eq(l.eligibilityEffects,0);
}
let gate14=(await expect('iam/assurance',{tenant},200)).gate;eq(gate14.externalControlsPending,6);eq(gate14.releaseOverride,false);eq(gate14.independentCertification,'NOT CERTIFIED');
for(const [flow,outcome] of [['evidence','Evidence accepted'],['escalate','Escalated'],['blocked','Pending review'],['consent','Withdrawn'],['external','External validation pending'],['privacy','Escalated']]){
 let l=await expect('iam/assurance-lab',{body:{role:'Administrator',flow},mfa:null},200);eq(l.outcome,outcome);eq(l.auditVerified,true);eq(l.ledgerEffects,0);eq(l.eligibilityEffects,0);eq(l.externalCalls,0);eq(l.productionGate,'HOLD');
}
eq(getState(),beforeB14);
const assure=(who,action,data,code=200,extra={})=>expect('iam/assurance',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
const opsBeforeB14=JSON.parse(getState()).operations;
const consent14={decision:'opt-in',version:'FD-OPTIONAL-ANALYTICS-SIM-1'};
await assure(consumer,'consent',consent14,403,{mfa:null});await assure(consumer,'consent',{...consent14,version:'wrong'},422);eq((await assure(consumer,'consent',consent14)).record.status,'Opted in');await assure(consumer,'consent',consent14,409);
eq((await expect('iam/assurance',{who:sponsor,tenant},200)).consent.status,'Not opted in');
eq((await assure(consumer,'consent',{...consent14,decision:'withdraw'})).record.status,'Withdrawn');
const risk14={kind:'AI model risk',title:'Fictional process issue',likelihood:5,impact:4};
await assure(consumer,'report',risk14,403);await assure(ai,'report',{...risk14,likelihood:6},422);await assure(ai,'report',risk14,403,{mfa:null});
let r14req={tenant,action:'report',data:risk14,requestId:crypto.randomUUID()};
let risk=(await expect('iam/assurance',{who:ai,body:r14req},200)).record;eq(risk.score,20);
eq((await expect('iam/assurance',{who:ai,body:r14req},200)).replay,true);await expect('iam/assurance',{who:ai,body:{...r14req,data:{...risk14,impact:3}}},409);
let rev14={targetType:'case',targetId:risk.id,decision:'document',reason:'Fictional review'};
await assure(ai,'review',rev14,403);await assure(owner,'review',rev14,409);
eq((await assure(owner,'review',{...rev14,decision:'escalate'})).record.status,'Escalated');
eq((await expect('iam/assurance',{tenant},200)).gate.openHighRisks,1);
let privacy=(await assure(consumer,'report',{kind:'Privacy request',title:'Fictional data rights request',likelihood:1,impact:1})).record;
await assure(owner,'review',{...rev14,targetId:privacy.id},409);await assure(owner,'review',{...rev14,targetId:privacy.id,decision:'escalate'});
let low14=(await assure(merchant,'report',{kind:'Accessibility concern',title:'Fictional process barrier',likelihood:2,impact:2})).record;
eq((await assure(owner,'review',{...rev14,targetId:low14.id})).record.status,'Documented');
eq((await expect('iam/assurance',{who:consumer,tenant},200)).cases.length,1);eq((await expect('iam/assurance',{who:sponsor,tenant},200)).cases.length,0);
await assure(consumer,'test',{controlId:'FD-CTL-001'},403);await assure(ai,'test',{controlId:'FD-CTL-007'},409);
for(let i=1;i<=6;i++){let controlId='FD-CTL-00'+i;let t=(await assure(ai,'test',{controlId})).record;eq(t.result.passed,true);eq(t.controlId,controlId);eq(t.evidenceDigest.length,64);await assure(ai,'test',{controlId},409);let review={targetType:'test',targetId:t.id,decision:'accept',reason:'Reviewed synthetic evidence'};await assure(ai,'review',review,403);await assure(owner,'review',review,403,{mfa:null});eq((await assure(owner,'review',review)).record.status,'Evidence accepted');await assure(owner,'review',review,409)}
let final14=await expect('iam/assurance',{tenant},200);eq(final14.controls.filter(x=>x.status==='Synthetic evidence accepted').length,6);eq(final14.controls.filter(x=>x.status==='External validation pending').length,6);eq(final14.gate.productionGate,'HOLD');eq(final14.gate.independentCertification,'NOT CERTIFIED');
await assure(owner,'release',{},422);await assure(owner,'delete-data',{},422);await assure(owner,'sanction',{},422);
eq(JSON.parse(getState()).operations,opsBeforeB14);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B14: seven persona scopes, twelve controls, six design exercises, consent, independent evidence review, risk escalation, external validation HOLD and no ledger/eligibility effect PASS');
// B15 role-aware navigation, notices, audited handoff and disposable domain integration.
const beforeB15=getState();
await expect('iam/workspace',{who:null,tenant},401);
await expect('iam/workspace-lab',{who:ai,body:{}},403);
for(const [who,role] of [[owner,'Administrator'],...members.map(x=>[x.who,x.member.role])]){
 let v=await expect('iam/workspace',{who,tenant},200);eq(v.role,role);eq(v.productionGate,'HOLD');eq(v.canReview,role==='Administrator');eq(v.canHandoff,role==='AI operations');eq(v.modules.some(x=>x.id==='certification'),role==='Administrator');eq(v.modules.some(x=>x.id==='reliability'),['Administrator','AI operations'].includes(role));eq(v.summary.some(x=>x.unit==='cents'),role==='Consumer');eq(v.modules.every(x=>x.url.startsWith('/')),true);eq(v.journey.length>0,true);
 if(role!=='Administrator')eq(v.gate.roles,undefined);
}
let lab15=await expect('iam/workspace-lab',{body:{},mfa:null},200);eq(lab15.status,'PASS');eq(lab15.checks.every(x=>x.pass),true);eq(lab15.personas.length,7);eq(lab15.externalCalls,0);eq(lab15.realPayments,0);eq(lab15.productionGate,'HOLD');eq(lab15.digest.length,64);eq(getState(),beforeB15);
console.log('B15 integrated fixture checks: '+lab15.checks.length);
const unify=(who,action,data,code=200,extra={})=>expect('iam/workspace',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let view15=await expect('iam/workspace',{who:consumer,tenant},200);let n15=view15.notices.find(x=>x.source==='Food access');eq(!!n15,true);
await unify(sponsor,'ack',{noticeId:n15.id},404);await unify(consumer,'ack',{noticeId:n15.id},403,{mfa:null});
let a15req={tenant,action:'ack',data:{noticeId:n15.id},requestId:crypto.randomUUID()};
eq((await expect('iam/workspace',{who:consumer,body:a15req},200)).record.status,'Acknowledged');
eq((await expect('iam/workspace',{who:consumer,body:a15req},200)).replay,true);
await unify(consumer,'ack',{noticeId:n15.id},409);
eq((await expect('iam/workspace',{who:consumer,tenant},200)).notices.find(x=>x.id===n15.id).read,true);
let ai15=await expect('iam/workspace',{who:ai,tenant},200);let riskCandidate=ai15.candidates.find(x=>x.source==='risk');eq(!!riskCandidate,true);let agentCandidate=ai15.candidates.find(x=>x.source==='agent');eq(!!agentCandidate,true);
await unify(consumer,'handoff',{source:riskCandidate.source,sourceId:riskCandidate.id},403);
await unify(ai,'handoff',{source:'risk',sourceId:'missing'},409);
await unify(ai,'handoff',{source:riskCandidate.source,sourceId:riskCandidate.id},403,{mfa:null});
let h15=(await unify(ai,'handoff',{source:riskCandidate.source,sourceId:riskCandidate.id})).record;
await unify(ai,'handoff',{source:riskCandidate.source,sourceId:riskCandidate.id},409);eq((await expect('iam/workspace',{who:ai,tenant},200)).candidates.some(x=>x.id===riskCandidate.id),false);
let handoffAgent=(await unify(ai,'handoff',{source:agentCandidate.source,sourceId:agentCandidate.id})).record;
eq((await expect('iam/workspace',{tenant},200)).handoffs.length,2);
eq((await expect('iam/workspace',{who:consumer,tenant},200)).handoffs.length,0);
await svc(owner,'review',{incidentId:handoffAgent.incidentId,decision:'approve',reason:'Fictional handoff review'});
await svc(ai,'simulate',{incidentId:handoffAgent.incidentId});await svc(owner,'close',{incidentId:handoffAgent.incidentId,reason:'Fictional closure'});
eq((await expect('iam/workspace',{who:ai,tenant},200)).handoffs.find(x=>x.id===handoffAgent.id).incidentStatus,'Closed');
let serviceNotice=(await expect('iam/workspace',{who:ai,tenant},200)).notices.find(x=>x.id.startsWith('service:')&&!x.read);await unify(ai,'ack',{noticeId:serviceNotice.id});eq((await expect('iam/reliability',{who:ai,tenant},200)).notices.find(x=>x.id===serviceNotice.id.slice(8)).read,true);
await unify(owner,'release',{},422);eq((await expect('iam/workspace',{tenant},200)).gate.releaseOverride,false);eq((await expect('iam/context',{tenant},200)).auditVerified,true);eq(JSON.parse(getState()).operations,JSON.parse(beforeB15).operations);
console.log('B15: integrated domain scenario, scoped workspace, notice acknowledgments, risk/agent handoffs, independent incident lifecycle and release HOLD PASS');
// B16 pilot readiness: reversible sandbox checks, independent review and immutable external gates.
const before16=getState();
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/pilot-readiness',{who,tenant},403);
await expect('iam/pilot-lab',{who:ai,body:{}},403);
let p16=await expect('iam/pilot-readiness',{tenant},200);eq(p16.gaps.length,10);eq(p16.model.forecast,3000000);eq(p16.model.capacity,450);eq(p16.model.costPerHousehold,6000);eq(p16.model.feasible,true);eq(p16.gate.productionGate,'HOLD');
for(const [flow,outcome] of [['endorse','Endorsed for planning'],['unready','Blocked'],['unfunded','Blocked'],['external','Blocked'],['restore','Evidence accepted'],['blocked','Pending review']]){let a=await expect('iam/pilot-lab',{body:{flow,profile:'Stress',households:200}},200);eq(a.outcome,outcome);eq(a.model.feasible,false);eq(a.auditVerified,true);eq(a.ledgerEffects,0);eq(a.paymentEffects,0);eq(a.externalCalls,0);eq(a.productionGate,'HOLD')}
eq(getState(),before16);
const pilot16=(who,action,data,code=200,extra={})=>expect('iam/pilot-readiness',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let plan16={name:'Fictional pilot',area:'North',profile:'Expected',households:200,free:true,foodIndependent:true};
await pilot16(ai,'propose',plan16,403,{mfa:null});await pilot16(ai,'propose',{...plan16,free:false},422);await pilot16(ai,'propose',{...plan16,area:'West'},409);await pilot16(ai,'propose',{...plan16,profile:'Stress'},409);await pilot16(ai,'exercise',{gapId:'FD-GAP-005'},409);
let pp=(await pilot16(ai,'propose',plan16)).record;let rr={targetType:'plan',targetId:pp.id,decision:'endorse',reason:'Reviewed fictional plan'};await pilot16(ai,'review',rr,403);eq((await pilot16(owner,'review',rr)).record.status,'Endorsed for planning');await pilot16(owner,'review',rr,409);
for(let i=1;i<=4;i++){let t=(await pilot16(ai,'exercise',{gapId:'FD-GAP-00'+i})).record;eq(t.result.passed,true);eq(t.evidenceDigest.length,64);await pilot16(ai,'exercise',{gapId:t.gapId},409);eq((await pilot16(owner,'review',{targetType:'evidence',targetId:t.id,decision:'endorse',reason:'Reviewed design exercise'})).record.status,'Evidence accepted')}
let g16=await expect('iam/pilot-readiness',{tenant},200);eq(g16.gaps.filter(g=>g.status==='Synthetic evidence accepted').length,4);eq(g16.gaps.filter(g=>g.kind==='external'&&g.status==='External validation required').length,6);eq(g16.gate.productionGate,'HOLD');await pilot16(owner,'release',{},422);eq(JSON.parse(getState()).operations,JSON.parse(before16).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B16: four design exercises, six external gaps, scenario economics, independent planning and evidence review, role enforcement, and release HOLD PASS');
// B17 orchestration OS: versioned deployments, event deduplication, runtime transitions and bounded recovery.
let before17=getState();let os17=await expect('iam/orchestration',{tenant},200);eq(os17.definitions.length,23);eq(os17.agents.length,18);eq(os17.productionGate,'HOLD');
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/orchestration',{who,tenant},403);
await expect('iam/orchestration-lab',{who:ai,body:{}},403);
for(const def of os17.definitions){let r=await expect('iam/orchestration-lab',{body:{workflowId:def.id,scenario:'happy'}},200);eq(r.run.status,'Completed');eq(r.run.evidence.passed,true);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.externalCalls,0);eq(r.productionGate,'HOLD')}
for(const [scenario,status] of [['retry','Completed'],['escalation','Escalated'],['recovery','Completed'],['pause','Completed'],['self-approval','Awaiting human review'],['cancel','Cancelled'],['handoff','Handed off']]){let r=await expect('iam/orchestration-lab',{body:{workflowId:'FD-WF-002',scenario}},200);eq(r.run.status,status);eq(r.auditVerified,true);eq(r.payments,0);if(scenario==='handoff')eq(!!r.run.handoff.incidentId,true);if(scenario==='retry')eq(r.run.attempts,2);if(scenario==='escalation')eq(r.run.attempts,3)}
eq(getState(),before17);
const oscmd=(who,action,data,code=200,extra={})=>expect('iam/orchestration',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let dd17={agentId:'FD-AGT-001',version:'1.0.0',reason:'Fictional deployment'};await oscmd(ai,'deploy',dd17,403,{mfa:null});await oscmd(owner,'deploy',dd17,403);await oscmd(ai,'deploy',{...dd17,version:'9.9.9'},422);
let dep17=(await oscmd(ai,'deploy',dd17)).record;let dr17={deploymentId:dep17.id,decision:'approve',reason:'Human deployment review'};await oscmd(ai,'deployment-review',dr17,403);
let event17={workflowId:'FD-WF-002',deploymentId:dep17.id,eventId:'synthetic-event',eventType:'food.claim.submitted',fault:'transient'};await oscmd(ai,'trigger',event17,409);eq((await oscmd(owner,'deployment-review',dr17)).record.status,'Active');
await oscmd(ai,'trigger',{...event17,eventType:'wrong.event'},422);let idempotent17={tenant,action:'trigger',data:event17,requestId:crypto.randomUUID()};let run17=(await expect('iam/orchestration',{who:ai,body:idempotent17},200)).record;eq((await expect('iam/orchestration',{who:ai,body:idempotent17},200)).replay,true);await oscmd(ai,'trigger',event17,409);
let rd17={runId:run17.id};await oscmd(owner,'advance',rd17,403);eq((await oscmd(ai,'advance',rd17)).record.status,'Running');eq((await oscmd(ai,'advance',rd17)).record.status,'Retry pending');
await oscmd(owner,'deployment-pause',{deploymentId:dep17.id,reason:'Human pause'});await oscmd(ai,'advance',rd17,409);await oscmd(owner,'deployment-resume',{deploymentId:dep17.id,reason:'Human resume'});
eq((await oscmd(ai,'advance',rd17)).record.status,'Awaiting human review');await oscmd(ai,'advance',rd17,409);await oscmd(ai,'review',{...rd17,decision:'approve',reason:'Self review'},403);await oscmd(owner,'review',{...rd17,decision:'approve',reason:'Human review'});eq((await oscmd(ai,'advance',rd17)).record.status,'Completed');await oscmd(ai,'advance',rd17,409);
let rbad17=(await oscmd(ai,'trigger',{...event17,eventId:'synthetic-timeout',fault:'persistent'})).record;for(let i=0;i<4;i++)await oscmd(ai,'advance',{runId:rbad17.id});let h17=(await oscmd(ai,'handoff',{runId:rbad17.id,reason:'Manual investigation required'})).record;eq(h17.status,'Handed off');eq((await expect('iam/reliability',{tenant},200)).incidents.some(x=>x.id===h17.handoff.incidentId&&x.status==='Pending review'),true);
await oscmd(owner,'release',{runId:run17.id},422);eq(JSON.parse(getState()).operations,JSON.parse(before17).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B17: 23 workflow definitions, 18 registered profiles, eight runtime paths, human deployment and execution review, deduplication, retry, linked incident and production HOLD PASS');
// B18 durable bus: worker scopes, leases, CAS, checkpoint recovery and human gates.
const before18=getState();let v18=await expect('iam/runtime-bus',{tenant},200);eq(v18.workerRegistry.length,3);eq(v18.productionGate,'HOLD');
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/runtime-bus',{who,tenant},403);
await expect('iam/runtime-lab',{who:ai,body:{}},403);
for(const [scenario,status] of [['happy','Completed'],['retry','Completed'],['failover','Completed'],['dead-letter','Dead letter'],['redrive','Completed'],['stop','Completed'],['dependency','Completed'],['schedule','Completed'],['stale-fence','Completed'],['budget','Dead letter'],['pump','Completed'],['handoff','Cancelled']]){let r=await expect('iam/runtime-lab',{body:{scenario}},200);eq(r.event.status,status);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.externalCalls,0);eq(r.payments,0);eq(r.productionGate,'HOLD');if(scenario==='dependency')eq(r.child.status,'Human wait');if(scenario==='handoff')eq(!!r.event.incidentId,true);if(scenario==='redrive')eq(r.event.replays,1)}
eq(getState(),before18);
const runtime=(who,action,data,code=200,extra={})=>expect('iam/runtime-bus',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let worker18={workerId:'FD-WKR-001',reason:'Fictional worker'};await runtime(ai,'worker-register',worker18,403,{mfa:null});await runtime(ai,'worker-register',worker18);await runtime(ai,'worker-review',{...worker18,decision:'approve'},403);await runtime(owner,'worker-review',{...worker18,decision:'approve'});await runtime(ai,'heartbeat',worker18);
let ev18={workflowId:'FD-WF-002',deploymentId:dep17.id,eventId:'fixture-bus',eventType:'food.claim.submitted',fault:'none'};
let evt18=(await runtime(ai,'publish',ev18)).record;await runtime(ai,'publish',ev18,409);await oscmd(ai,'advance',{runId:evt18.runId},409);let concurrent18=await Promise.all([1,2].map(()=>req('iam/runtime-bus',{who:ai,body:{tenant,action:'claim',data:{workerId:worker18.workerId,eventId:evt18.id},requestId:crypto.randomUUID()}})));eq(concurrent18.map(x=>x.code).sort(),[200,409]);let cl18=concurrent18.find(x=>x.code===200).record;await runtime(ai,'claim',{workerId:worker18.workerId,eventId:evt18.id},409);await runtime(ai,'dispatch',{workerId:worker18.workerId,eventId:evt18.id,leaseId:'invalid'},409);
await runtime(owner,'emergency-stop',{reason:'Fictional stop'});await runtime(ai,'dispatch',{workerId:worker18.workerId,eventId:evt18.id,leaseId:cl18.lease.id},403);await runtime(owner,'emergency-resume',{reason:'Fictional resume'});
let pump18=(await runtime(ai,'pump',{workerId:worker18.workerId})).record;eq(pump18.steps,2);eq((await expect('iam/runtime-bus',{tenant},200)).events.find(x=>x.id===evt18.id).status,'Human wait');
await runtime(ai,'pump',{workerId:worker18.workerId});await oscmd(ai,'review',{runId:evt18.runId,decision:'approve',reason:'Self review'},403);await oscmd(owner,'review',{runId:evt18.runId,decision:'approve',reason:'Human review'});eq((await runtime(ai,'pump',{workerId:worker18.workerId})).record.steps,1);eq((await expect('iam/runtime-bus',{tenant},200)).events.find(x=>x.id===evt18.id).status,'Completed');
await runtime(owner,'redrive',{eventId:evt18.id,reason:'Invalid replay'},409);eq(JSON.parse(getState()).operations,JSON.parse(before18).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B18: 12 runtime paths, durable events, lease fencing, bounded pump, checkpoint, approved recovery, schedule, dependency and emergency stop PASS');
// B19 configuration lifecycle, governed self-learning and pinned decision assurance.
let before19=getState();let int19=await expect('iam/intelligence',{tenant},200);eq(int19.agents.length,18);eq(int19.policy.network,false);eq(int19.policy.tokenBudget,0);
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/intelligence',{who,tenant},403);
await expect('iam/intelligence-lab',{who:ai,body:{}},403);
for(const [scenario,status] of [['approved','Completed'],['failed-eval','Evaluation failed'],['injection','Blocked policy'],['learning','Active after human review'],['unvalidated','Blocked'],['rollback','Revoked'],['self-review','Blocked'],['routing','Specialist human review'],['pinned-revocation','Blocked'],['handoff','Active after human review']]){let r=await expect('iam/intelligence-lab',{body:{scenario}},200);eq(r.result.status||r.result.route,status);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.externalCalls,0);eq(r.modelTokens,0);eq(r.productionGate,'HOLD');if(scenario==='approved'){eq(r.config.evaluation.total,12);eq(r.assurance.passed,true)}if(scenario==='learning')eq(r.learning.feedbackIds.length,1)}
eq(getState(),before19);
const intcmd=(who,action,data,code=200,extra={})=>expect('iam/intelligence',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let draft19={agentId:'FD-AGT-001',profile:'Balanced evidence',template:'Structured evidence and uncertainty',threshold:100,reason:'Fictional model configuration'};
await intcmd(ai,'draft',draft19,403,{mfa:null});await intcmd(owner,'draft',draft19,403);await intcmd(ai,'draft',{...draft19,profile:'Unrestricted'},422);
let bad19=(await intcmd(ai,'draft',draft19)).record;eq((await intcmd(ai,'evaluate',{configId:bad19.id})).record.status,'Evaluation failed');await intcmd(owner,'config-review',{configId:bad19.id,decision:'approve',reason:'Invalid approval'},409);await intcmd(owner,'config-review',{configId:bad19.id,decision:'return',reason:'Human rejection'});
let good19=(await intcmd(ai,'draft',{...draft19,threshold:80})).record;await intcmd(owner,'activate',{configId:good19.id,reason:'Premature'},409);
eq((await intcmd(ai,'evaluate',{configId:good19.id})).record.evaluation.score,12);await intcmd(ai,'config-review',{configId:good19.id,decision:'approve',reason:'Self review'},403);await intcmd(owner,'config-review',{configId:good19.id,decision:'approve',reason:'Independent review'});await intcmd(owner,'activate',{configId:good19.id,reason:'Independent activation'});
let run19=(await oscmd(ai,'trigger',{workflowId:'FD-WF-002',deploymentId:dep17.id,eventId:'fixture-intelligence',eventType:'food.claim.submitted'})).record;eq(run19.configId,good19.id);await oscmd(ai,'advance',{runId:run19.id});let rr19=(await oscmd(ai,'advance',{runId:run19.id})).record;eq(rr19.assurance.passed,true);eq(rr19.assurance.decision.route,'Specialist human review');
await oscmd(owner,'review',{runId:run19.id,decision:'approve',reason:'Independent evidence review'});await intcmd(owner,'rollback',{configId:good19.id,reason:'Human rollback'});eq((await oscmd(ai,'advance',{runId:run19.id})).record.status,'Escalated');
let feed19=(await intcmd(ai,'feedback',{runId:run19.id,category:'Routing concern',reason:'Fictional learning feedback'})).record;await intcmd(ai,'learn',{agentId:draft19.agentId},409);await intcmd(owner,'feedback-review',{feedbackId:feed19.id,decision:'accept',reason:'Independent feedback validation'});let learned19=(await intcmd(ai,'learn',{agentId:draft19.agentId})).record;eq(learned19.status,'Proposed candidate');await intcmd(ai,'learn',{agentId:draft19.agentId},409);eq((await expect('iam/intelligence',{tenant},200)).agents.find(x=>x.id===draft19.agentId).current.status,'Baseline');
eq(JSON.parse(getState()).operations,JSON.parse(before19).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B19: 10 scenarios, 12 deterministic policy tests, feedback validation, human approval, pinned config and rollback PASS');
// B20 knowledge and memory: scoped retrieval, source revisions, run provenance and retention.
const before20=getState();let kn20=await expect('iam/knowledge',{tenant},200);eq(kn20.topics.length,6);eq(kn20.agents.length,18);eq(kn20.policy.network,false);
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/knowledge',{who,tenant},403);
await expect('iam/knowledge-lab',{who:ai,body:{}},403);
for(const [scenario,result] of [['retrieval','Retrieved'],['private-scope','Isolated'],['memory','Memory approved'],['expiry','Expired'],['revocation','Revoked'],['conflict','Superseded'],['self-approval','Blocked'],['continuity','Continuity verified'],['handoff','Blocked stale evidence'],['tamper','Tamper rejected']]){let r=await expect('iam/knowledge-lab',{body:{scenario}},200);eq(r.result,result);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.modelTokens,0);eq(r.externalCalls,0);eq(r.productionGate,'HOLD');if(scenario==='continuity')eq(r.run.knowledge.memoryRefs.length,1)}
eq(getState(),before20);
const kncmd=(who,action,data,code=200,extra={})=>expect('iam/knowledge',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let source20={topic:'Food access',scope:'Agent private',agentId:'FD-AGT-001',edition:'Standard',retention:7,reason:'Synthetic fixture'};
await kncmd(ai,'source-propose',source20,403,{mfa:null});await kncmd(owner,'source-propose',source20,403);await kncmd(ai,'source-propose',{...source20,topic:'Raw personal data'},422);
let src20=(await kncmd(ai,'source-propose',source20)).record;
eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-001',topic:'Food access'})).record.sources.length,1);
await kncmd(ai,'source-review',{sourceId:src20.id,decision:'approve',reason:'Self review'},403);
await kncmd(owner,'source-review',{sourceId:src20.id,decision:'approve',reason:'Independent review'});
eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-001',topic:'Food access'})).record.sources.length,2);
eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-002',topic:'Food access'})).record.sources.length,1);
let run20=(await oscmd(ai,'trigger',{workflowId:'FD-WF-002',deploymentId:dep17.id,eventId:'fixture-knowledge',eventType:'food.claim.submitted'})).record;await oscmd(ai,'advance',{runId:run20.id});let runEv20=(await oscmd(ai,'advance',{runId:run20.id})).record;eq(runEv20.knowledge.sourceRefs.some(x=>x.id===src20.id),true);eq(runEv20.assurance.knowledgeDigest,runEv20.knowledge.digest);
await oscmd(owner,'review',{runId:run20.id,decision:'approve',reason:'Independent review'});await oscmd(ai,'advance',{runId:run20.id});
let mem20=(await kncmd(ai,'memory-propose',{runId:run20.id,kind:'Long-term',retention:30,reason:'Fictional continuity memory'})).record;await kncmd(ai,'memory-propose',{runId:run20.id,kind:'Long-term',retention:30,reason:'Duplicate'},409);await kncmd(ai,'memory-review',{memoryId:mem20.id,decision:'approve',reason:'Self approval'},403);await kncmd(owner,'memory-review',{memoryId:mem20.id,decision:'approve',reason:'Independent review'});
eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-001',topic:'Food access'})).record.memories.length,1);eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-002',topic:'Food access'})).record.memories.length,0);
let next20=(await oscmd(ai,'trigger',{workflowId:'FD-WF-002',deploymentId:dep17.id,eventId:'fixture-knowledge-next',eventType:'food.claim.submitted'})).record;await oscmd(ai,'advance',{runId:next20.id});let ev20=(await oscmd(ai,'advance',{runId:next20.id})).record;eq(ev20.knowledge.memoryRefs.some(x=>x.id===mem20.id),true);
await kncmd(owner,'source-revoke',{sourceId:src20.id,reason:'Independent withdraw'});eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-001',topic:'Food access'})).record.memories.length,0);await oscmd(owner,'review',{runId:next20.id,decision:'approve',reason:'Stale approval blocked'},409);await oscmd(owner,'review',{runId:next20.id,decision:'return',reason:'Return invalid source'});await kncmd(owner,'memory-revoke',{memoryId:mem20.id,reason:'Human revoke'});
eq((await kncmd(ai,'retrieve',{agentId:'FD-AGT-001',topic:'Food access'})).record.memories.length,0);eq(JSON.parse(getState()).operations,JSON.parse(before20).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B20: 10 knowledge paths, scoped approved retrieval, memory review, retention, version conflict, tamper and stale handoff denial PASS');
// B21 multi-agent mission planning, bounded DAG execution, evidence handoff and conflict arbitration.
const before21=getState();let m21=await expect('iam/collaboration',{tenant},200);eq(m21.templates.length,5);eq(m21.agents.length,18);eq(m21.policy.network,false);
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/collaboration',{who,tenant},403);
await expect('iam/collaboration-lab',{who:ai,body:{}},403);
for(const [scenario,result] of [['mission','Completed'],['parallel','Completed'],['handoff','Completed'],['self-approval','Blocked'],['conflict','Completed'],['replan','Completed'],['pause','Completed'],['cancel','Cancelled'],['stale','Needs arbitration'],['emergency','Completed'],['capacity','Budget respected'],['private-scope','Isolated']]){let r=await expect('iam/collaboration-lab',{body:{scenario}},200);eq(r.result,result);eq(r.auditVerified,true);eq(r.ledgerEffects,0);eq(r.externalCalls,0);eq(r.modelTokens,0);eq(r.productionGate,'HOLD');if(result==='Completed'){eq(r.mission.closure.refs.length,r.mission.tasks.length);eq(r.mission.closure.digest.length,64)}if(scenario==='replan')eq(r.mission.tasks[0].attempt,2)}
eq(getState(),before21);
const missionCmd=(who,action,data,code=200,extra={})=>expect('iam/collaboration',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
const template21=m21.templates[0],depMap21={};for(let task of template21.tasks){let dep=(await expect('iam/orchestration',{tenant,who:ai},200)).deployments.find(x=>x.agentId===task.agentId&&x.status==='Active');if(!dep){dep=(await oscmd(ai,'deploy',{agentId:task.agentId,version:'1.0.0',reason:'Fixture mission deployment'})).record;await oscmd(owner,'deployment-review',{deploymentId:dep.id,decision:'approve',reason:'Independent deployment review'})}depMap21[task.key]=dep.id}
let md21={templateId:template21.id,name:'Synthetic multi-agent mission',deployments:depMap21,free:true,foodIndependent:true};await missionCmd(ai,'propose',md21,403,{mfa:null});await missionCmd(ai,'propose',{...md21,free:false},422);await missionCmd(ai,'propose',{...md21,deployments:{}},409);let mm21=(await missionCmd(ai,'propose',md21)).record;let d21={missionId:mm21.id};
await missionCmd(ai,'tick',{...d21,workerId:worker18.workerId},409);await missionCmd(ai,'review',{...d21,decision:'approve',reason:'Self approve'},403);await missionCmd(owner,'review',{...d21,decision:'approve',reason:'Independent plan review'});await missionCmd(owner,'pause',{...d21,reason:'Human pause'});await missionCmd(ai,'tick',{...d21,workerId:worker18.workerId},409);await missionCmd(owner,'resume',{...d21,reason:'Human resume'});
let tick21=(await missionCmd(ai,'tick',{...d21,workerId:worker18.workerId})).record;eq(tick21.lastTick.queued,2);eq(tick21.tasks.filter(x=>x.status==='Human wait').length,2);eq(tick21.tasks.filter(x=>x.status==='Waiting').length,2);await missionCmd(owner,'close',{...d21,reason:'Premature closure'},409);
for(let i=0;i<12;i++){let current=(await expect('iam/collaboration',{tenant},200)).missions.find(x=>x.id===mm21.id);if(current.status==='Ready for closure')break;for(let task of current.tasks){let run=(await expect('iam/orchestration',{tenant},200)).runs.find(r=>r.id===task.runId);if(run?.status==='Awaiting human review')await missionCmd(owner,'task-review',{...d21,taskKey:task.key,decision:'approve',reason:'Independent mission task review'})}await missionCmd(ai,'tick',{...d21,workerId:worker18.workerId})}
let mclose21=(await missionCmd(owner,'close',{...d21,reason:'Independent mission closure'})).record;eq(mclose21.status,'Completed');eq(mclose21.closure.refs.length,4);eq(mclose21.tasks.find(t=>t.key==='assurance').handoff.refs.length,2);eq(JSON.parse(getState()).operations,JSON.parse(before21).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B21: five registered plans, twelve collaboration paths, scoped missions, bounded DAG dispatch, verified handoffs, conflict arbitration and independent closure PASS');

// B22: synthetic planning evaluation, mission integrity, approval, checkpoint and version lifecycle.
let before22=getState(),a22=await expect('iam/adaptive',{tenant},200);eq(a22.forecast.weeks.length,4);eq(a22.dataset.regions.length,3);eq(a22.policy.allocationAuthority,false);eq(a22.productionGate,'HOLD');
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/adaptive',{who,tenant},403);
await expect('iam/adaptive-lab',{who:ai,body:{}},403);
for(const [scenario,result] of [['forecast','Closed'],['surge','Closed'],['shortage','Closed'],['combined','Closed'],['upgrade','Activated'],['failed-candidate','Candidate rejected'],['self-approval','Blocked'],['pause','Closed'],['rollback','Rolled back'],['emergency','Closed'],['isolation','Isolated'],['tamper','Needs review']]){
 let l=await expect('iam/adaptive-lab',{body:{scenario}},200);eq(l.result,result);eq(l.auditVerified,true);eq(l.productionGate,'HOLD');eq(l.ledgerEffects,0);eq(l.externalCalls,0);eq(l.modelTokens,0);
 for(let w of l.plan.forecast.weeks){if(scenario==='tamper')continue;eq(w.allocated+w.unmet,w.totalDemand);eq(w.allocated+w.unused,w.supply);eq(w.allocated,w.regions.reduce((n,r)=>n+r.allocated,0));eq(w.regions.every(r=>r.allocated<=r.demand&&r.allocated>=0),true);}
}eq(getState(),before22);
const apcmd=(who,action,data,code=200,extra={})=>expect('iam/adaptive',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let inp22={name:'Fictional planning with mission evidence',scenarioId:'combined',horizon:2,missionId:mclose21.id,free:true,foodIndependent:true};
await apcmd(ai,'propose',inp22,403,{mfa:null});await apcmd(ai,'propose',{...inp22,free:false},422);await apcmd(ai,'propose',{...inp22,horizon:5},422);await apcmd(ai,'propose',{...inp22,missionId:'invalid'},409);
let p22=(await apcmd(ai,'propose',inp22)).record;eq(p22.missionRef.digest,mclose21.closure.digest);eq(p22.forecast.weeks.every(w=>w.risk==='High'),true);let pd22={planId:p22.id};await apcmd(ai,'review',{...pd22,decision:'approve',reason:'Self approval'},403);await apcmd(ai,'advance',pd22,409);await apcmd(owner,'review',{...pd22,decision:'approve',reason:'Independent plan approval'});await apcmd(owner,'close',{...pd22,reason:'Premature close'},409);
let idem22={tenant,action:'advance',data:pd22,requestId:crypto.randomUUID()};eq((await expect('iam/adaptive',{who:ai,body:idem22},200)).record.checkpoint,1);eq((await expect('iam/adaptive',{who:ai,body:idem22},200)).replay,true);eq((await expect('iam/adaptive',{who:ai,body:idem22},200)).record.checkpoint,1);
await apcmd(owner,'pause',{...pd22,reason:'Human pause'});await apcmd(ai,'advance',pd22,409);await apcmd(owner,'resume',{...pd22,reason:'Human resume'});eq((await apcmd(ai,'advance',pd22)).record.status,'Ready for closure');eq((await apcmd(owner,'close',{...pd22,reason:'Independent closure'})).record.status,'Closed');
let bad22=(await apcmd(ai,'improve',{...pd22,profile:'reactive',reason:'Evaluate rejected candidate'})).record;eq(bad22.evaluation.passed,false);await apcmd(owner,'version-review',{versionId:bad22.id,decision:'approve',reason:'Failed candidate'},409);await apcmd(owner,'version-review',{versionId:bad22.id,decision:'return',reason:'Validation failed'});
let vers22=(await apcmd(ai,'improve',{...pd22,profile:'trend',reason:'Evaluate bounded trend'})).record;eq(vers22.evaluation.passed,true);eq(vers22.comparison.improvement>0.01,true);let vd22={versionId:vers22.id,reason:'Independent validation'};await apcmd(owner,'activate',vd22,409);await apcmd(ai,'version-review',{...vd22,decision:'approve'},403);await apcmd(owner,'version-review',{...vd22,decision:'approve'});await apcmd(owner,'activate',vd22);eq((await expect('iam/adaptive',{tenant,who:ai},200)).activeProfile,'trend');
let pnext22=(await apcmd(ai,'propose',{...inp22,scenarioId:'expected'})).record;eq(pnext22.versionId,vers22.id);await apcmd(owner,'review',{planId:pnext22.id,decision:'approve',reason:'Independent review'});await apcmd(ai,'advance',{planId:pnext22.id});await apcmd(owner,'rollback',vd22);eq((await apcmd(ai,'advance',{planId:pnext22.id})).record.status,'Needs review');eq((await expect('iam/adaptive',{tenant,who:ai},200)).activeProfile,'rolling');await apcmd(owner,'cancel',{planId:pnext22.id,reason:'Reforecast required'});eq(JSON.parse(getState()).operations,JSON.parse(before22).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B22: 12 adaptive paths, aggregate supply conservation, bounded forecast validation, scoped mission evidence, MFA, idempotent checkpoints, independent review, candidate rejection, activation and rollback PASS');

// B23 digital twin: all six shocks, four strategies, human-reviewed decision and continuity.
let before23=getState(),tw23=await expect('iam/twin',{tenant},200);eq(tw23.scenarios.length,6);eq(tw23.strategies.length,4);eq(tw23.comparison.candidate.rows.length,6);eq(tw23.policy.operationalWrites,false);
for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/twin',{who,tenant},403);await expect('iam/twin-lab',{who:ai,body:{}},403);
for(const sc of tw23.scenarios)for(const st of tw23.strategies){let view=await expect('iam/twin?scenario='+sc.id+'&strategy='+st.id,{tenant},200);for(const w of [...view.comparison.baseline.rows,...view.comparison.candidate.rows]){eq(w.conserved,true);eq(w.openingCash+w.contributions,w.spent+w.closingCash);eq(w.openingStock+w.inKind+w.purchase,w.served+w.closingStock+w.spoilage);eq(w.served+w.unmet,w.demand);eq(w.regional.reduce((n,r)=>n+r.served,0),w.served);eq(w.closingCash>=0,true)}}
for(const [scenario,result] of [['steady','Endorsed for planning'],['income','Endorsed for planning'],['funding','Endorsed for planning'],['supply','Endorsed for planning'],['runtime','Endorsed for planning'],['compound','Endorsed for planning'],['self-approval','Blocked'],['pause','Endorsed for planning'],['rollback','Needs review'],['emergency','Endorsed for planning'],['isolation','Isolated'],['tamper','Blocked']]){let l=await expect('iam/twin-lab',{body:{scenario}},200);eq(l.result,result);eq(l.auditVerified,true);eq(l.productionGate,'HOLD');eq(l.ledgerEffects,0);eq(l.externalCalls,0);eq(l.modelTokens,0)}eq(getState(),before23);
const twcmd=(who,action,data,code=200,extra={})=>expect('iam/twin',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
let input23={name:'Fictional stress scenario',scenarioId:'compound',strategyId:'resilience',planId:p22.id,free:true,foodIndependent:true};await twcmd(ai,'propose',input23,403,{mfa:null});await twcmd(ai,'propose',{...input23,foodIndependent:false},422);await twcmd(ai,'propose',{...input23,scenarioId:'fake'},422);await twcmd(ai,'propose',{...input23,planId:'invalid'},409);
let rec23=(await twcmd(ai,'propose',input23)).record;eq(rec23.source.digest,p22.digest);eq(rec23.comparison.candidate.seed,p22.forecast.weeks[0].regions.map(x=>x.demand));let d23={recordId:rec23.id};await twcmd(ai,'review',{...d23,decision:'approve',reason:'Self review'},403);await twcmd(ai,'advance',d23,409);await twcmd(owner,'review',{...d23,decision:'approve',reason:'Independent plan review'});await twcmd(owner,'decide',{...d23,decision:'endorse',reason:'Premature'},409);
let idem23={tenant,action:'advance',data:d23,requestId:crypto.randomUUID()};eq((await expect('iam/twin',{who:ai,body:idem23},200)).record.checkpoint,1);eq((await expect('iam/twin',{who:ai,body:idem23},200)).record.checkpoint,1);await twcmd(owner,'pause',{...d23,reason:'Human pause'});await twcmd(ai,'advance',d23,409);await twcmd(owner,'resume',{...d23,reason:'Human resume'});for(let n=1;n<6;n++)await twcmd(ai,'advance',d23);let close23=(await twcmd(owner,'decide',{...d23,decision:'endorse',reason:'Synthetic strategy endorsement'})).record;eq(close23.status,'Endorsed for planning');eq(close23.checkpoints.length,6);eq(close23.decision.checkpointDigest,close23.checkpoints.at(-1).digest);eq(JSON.parse(getState()).operations,JSON.parse(before23).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B23: 24 scenario-strategy combinations, twelve resilience paths, cash and food conservation, B22 provenance, MFA, idempotent checkpoints, human strategy decision and release HOLD PASS');
// B24 hosted readiness is role-scoped and read-only; never an activation mechanism.
let before24=getState();for(const who of [consumer,sponsor,company,merchant,institution])await expect('iam/portability',{who,tenant},403);let port24=await expect('iam/portability',{tenant},200);eq(port24.portableApi,'Disabled');eq(port24.productionGate,'HOLD');eq(port24.gate.auditVerified,true);eq((await expect('iam/portability',{tenant,who:ai},200)).gate,{productionGate:'HOLD'});eq(getState(),before24);
console.log('B24: role-scoped cloud readiness and immutable release HOLD PASS');
const pre246=getState(), obs=await expect('iam/observability-command',{tenant},200);eq(obs.productionGate,'HOLD');eq(obs.evidence.events,187);eq(obs.evidence.receipts,374);eq(obs.evidence.pilotReviews,2);eq(obs.gate.auditVerified,true);
await expect('iam/observability-command',{who:null,tenant},401);
for(const {who} of members){await expect('iam/observability-command',{who,tenant},403);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(m=>m.id==='observability'),false)}
eq((await expect('iam/workspace',{tenant},200)).modules.some(m=>m.id==='observability'),true);
await expect('iam/observability-command',{body:{tenant,role:'Administrator',productionGate:'GO'}},405);eq(getState(),pre246);
console.log('B24.6: administrator-only captured observability evidence and immutable HOLD PASS');
const before247=getState(),pilot247=await expect('iam/pilot-control',{tenant},200);eq(pilot247.evidence.receipts,378);eq(pilot247.evidence.scheduledRuns,7);eq(pilot247.productionGate,'HOLD');eq(pilot247.gate.auditVerified,true);
await expect('iam/pilot-control',{who:null,tenant},401);
for(const {who} of members){await expect('iam/pilot-control',{who,tenant},403);await expect('iam/pilot-control-lab',{who,body:{tenant,scenario:'routine'}},403);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(x=>x.id==='pilot-control'),false)}
eq((await expect('iam/workspace',{tenant},200)).modules.some(x=>x.id==='pilot-control'),true);
await expect('iam/pilot-control',{body:{tenant,productionGate:'GO'}},405);await expect('iam/pilot-control-lab',{body:{tenant,scenario:'invalid'}},422);
for(const scenario of ['routine','outage','integrity']){let r=await expect('iam/pilot-control-lab',{body:{tenant,scenario}},200);eq(r.status,'PASS');eq(r.roles.length,7);eq(r.checks.every(x=>x.pass),true);eq(r.ledgerEffects,0);eq(r.productionGate,'HOLD');eq(r.incident,scenario==='routine'?'No incident':scenario==='outage'?'Closed':'Escalated')}
eq(getState(),before247);console.log('B24.7: scoped pilot dashboard and three disposable seven-persona orchestration scenarios; human governance and immutable HOLD PASS');
const before248=getState(),ct248=await expect('iam/continuity-control',{tenant},200);eq(ct248.evidence.receipts,380);eq(ct248.evidence.backupTables,37);eq(ct248.evidence.backupRows,1720);eq(ct248.productionGate,'HOLD');eq(ct248.gate.auditVerified,true);
await expect('iam/continuity-control',{who:null,tenant},401);for(const {who} of members){await expect('iam/continuity-control',{who,tenant},403);await expect('iam/continuity-control-lab',{who,body:{tenant,scenario:'recovery'}},403);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(x=>x.id==='continuity-control'),false)}
eq((await expect('iam/workspace',{tenant},200)).modules.some(x=>x.id==='continuity-control'),true);await expect('iam/continuity-control',{body:{tenant,productionGate:'GO'}},405);await expect('iam/continuity-control-lab',{body:{tenant,scenario:'invalid'}},422);
for(const scenario of ['recovery','escalation']){let r=await expect('iam/continuity-control-lab',{body:{tenant,scenario}},200);eq(r.status,'PASS');eq(r.snapshotVerified,true);eq(r.tamperRejected,true);eq(r.ledgerEffects,0);eq(r.productionGate,'HOLD');eq(r.incident,scenario==='recovery'?'Closed':'Escalated')}
eq(getState(),before248);console.log('B24.8: scoped continuity dashboard, two disposable recovery exercises and immutable HOLD PASS');
const before249=getState(),r249=await expect('iam/release-assurance',{tenant},200);eq(r249.evidence.personaAttestations,7);eq(r249.evidence.relationalTables,41);eq(r249.evidence.foreignKeys,70);eq(r249.productionGate,'HOLD');eq(r249.gate.auditVerified,true);
await expect('iam/release-assurance',{who:null,tenant},401);for(const {who} of members){await expect('iam/release-assurance',{who,tenant},403);await expect('iam/release-assurance-lab',{who,body:{tenant,scenario:'seven-persona'}},403);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(x=>x.id==='release-assurance'),false)}
eq((await expect('iam/workspace',{tenant},200)).modules.some(x=>x.id==='release-assurance'),true);await expect('iam/release-assurance',{body:{tenant,productionGate:'GO'}},405);await expect('iam/release-assurance-lab',{body:{tenant,scenario:'activate-production'}},422);
let rr249=await expect('iam/release-assurance-lab',{body:{tenant,scenario:'seven-persona'}},200);eq(rr249.status,'PASS');eq(rr249.roles.length,7);eq(rr249.checks.every(x=>x.pass),true);eq(rr249.productionGate,'HOLD');eq(rr249.persistentEffects,0);eq(getState(),before249);console.log('B24.9: administrator-only release assurance, seven-persona acceptance and immutable HOLD PASS');
const before25=getState(),ops25=(who,action,data,code=200,extra={})=>expect('iam/pilot-ops',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
await expect('iam/pilot-ops',{who:null,tenant},401);
for(const who of [owner,consumer,sponsor,company,merchant,institution,ai]){let x=await expect('iam/pilot-ops',{who,tenant},200);eq(x.productionGate,'HOLD');eq(x.plans,[]);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(m=>m.id==='pilot-ops'),true)}
await expect('iam/pilot-ops-lab',{who:ai,body:{tenant,scenario:'integrated'}},403);
let lab25=await expect('iam/pilot-ops-lab',{body:{tenant,scenario:'integrated'}},200);eq(lab25.status,'PASS');eq(lab25.trace.length,8);eq(lab25.evidence.checks.every(c=>c.pass),true);eq(lab25.auditVerified,true);eq(getState(),before25);
await ops25(owner,'create',{profile:'Expected',households:100},403);await ops25(ai,'create',{profile:'Expected',households:100},403,{mfa:null});await ops25(ai,'create',{profile:'Stress',households:2000},422);
let p25=(await ops25(ai,'create',{profile:'Expected',households:100})).plan;
const command25=(who,action,extra={},code=200)=>ops25(who,action,{planId:p25.id,version:p25.version,...extra},code);
await command25(sponsor,'attest',{confirm:true},409);await command25(owner,'review',{decision:'certify_synthetic'},409);await command25(ai,'review',{decision:'certify_synthetic'},403);await command25(consumer,'attest',{confirm:false},422);
const r25=crypto.randomUUID(),d25={planId:p25.id,version:p25.version,confirm:true},b25={tenant,action:'attest',data:d25,requestId:r25};
let a25=await expect('iam/pilot-ops',{who:institution,body:b25},200);p25=a25.plan;eq((await expect('iam/pilot-ops',{who:institution,body:b25},200)).replay,true);await expect('iam/pilot-ops',{who:institution,body:{...b25,data:{...d25,confirm:false}}},409);await command25(consumer,'attest',{confirm:true,version:1},409);
for(const who of [consumer,sponsor,company,merchant])p25=(await command25(who,'attest',{confirm:true})).plan;
p25=(await command25(ai,'assure')).plan;eq(p25.status,'Awaiting human review');await command25(owner,'review',{decision:'activate_production'},422);p25=(await command25(owner,'review',{decision:'certify_synthetic'})).plan;eq(p25.status,'Synthetic certified');eq(p25.complete,7);eq(p25.productionGate,'HOLD');eq(p25.tasks.length,7);await command25(owner,'review',{decision:'return'},409);
let scoped25=(await expect('iam/pilot-ops',{who:consumer,tenant},200)).plans[0];eq(scoped25.tasks.length,1);eq(scoped25.tasks[0].role,'Consumer');eq('evidence'in scoped25,false);eq(JSON.parse(getState()).operations,JSON.parse(before25).operations);eq((await expect('iam/pilot-ops',{tenant},200)).gate.auditVerified,true);
console.log('B25: seven persona operating plan, budget, dependency, MFA, idempotency, version fencing, independent review and immutable HOLD PASS');

const before26=getState(),sim26=(who,scenario,code=200)=>expect('iam/market-simulate',{who,body:{tenant,scenario}},code),cmd26=(who,action,data,code=200,extra={})=>expect('iam/market-readiness',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
await expect('iam/market-readiness',{who:null,tenant},401);await sim26(null,{},401);
for(const who of [owner,consumer,sponsor,company,merchant,institution,ai]){let x=await expect('iam/market-readiness',{who,tenant},200);eq(x.productionGate,'HOLD');eq(x.records,[]);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(m=>m.id==='market-readiness'),true);eq((await sim26(who,{profile:'Expected'})).readiness,'Meets illustrative planning thresholds')}
const expected26=await sim26(ai,{}),stress26=await sim26(ai,{profile:'Stress'}),zero26=await sim26(ai,{inputs:{sponsors:0,sponsorAdds:0,companies:0,merchants:0}}),max26=await sim26(ai,{zone:'Central',inputs:{months:12,reach:2000,population:100,conversionBps:10000,retentionBps:10000}});
eq(stress26.readiness,'Needs revision');eq(zero26.summary.served,0);eq(zero26.summary.totalFunding,0);eq(max26.summary.uniqueEnrolled,100);eq(max26.summary.uniqueReached,100);eq(expected26.summary.unmet,0);
for(const m of [expected26,stress26,zero26,max26]){eq(m.summary.served+m.summary.unmet,m.summary.demand);eq(m.rows.every(r=>r.funding===r.foodSpend+r.opsSpend+r.reserve+r.unallocated&&r.served<=r.active&&Object.values(r.capacities).every(c=>r.served<=c)),true);eq(m.householdCharges,0);eq(m.productionGate,'HOLD')}
for(const scenario of [{profile:'live'},{zone:'actual'},{inputs:{months:13}},{inputs:{sponsors:-1}},{inputs:{retentionBps:10001}},{inputs:{reach:'70'}},{inputs:{pii:'person'}},{productionGate:'GO'}])await sim26(ai,scenario,422);
await expect('iam/market-readiness-lab',{who:ai,body:{tenant,scenario:'integrated'}},403);let lab26=await expect('iam/market-readiness-lab',{body:{tenant,scenario:'integrated'}},200);eq(lab26.status,'PASS');eq(lab26.checks.length,9);eq(lab26.roles.length,7);eq(getState(),before26);
let proposal26={planId:p25.id,scenario:{profile:'Expected'}};await cmd26(owner,'submit',proposal26,403);await cmd26(ai,'submit',proposal26,403,{mfa:null});await cmd26(ai,'submit',{...proposal26,planId:'not-a-plan'},409);await cmd26(ai,'submit',{...proposal26,scenario:{inputs:{pilotCapacity:101}}},422);
let record26=(await cmd26(ai,'submit',proposal26)).record;eq(record26.status,'Awaiting human review');eq((await expect('iam/market-readiness',{who:consumer,tenant},200)).records,[]);eq((await expect('iam/market-readiness',{who:ai,tenant},200)).records.length,1);
let review26={recordId:record26.id,version:record26.version,decision:'endorse_planning'};await cmd26(ai,'review',review26,403);await cmd26(owner,'review',review26,403,{mfa:null});await cmd26(owner,'review',{...review26,version:0},409);await cmd26(owner,'review',{...review26,decision:'activate_production'},422);
let req26={tenant,action:'review',data:review26,requestId:crypto.randomUUID()},done26=await expect('iam/market-readiness',{body:req26},200);eq(done26.record.status,'Endorsed for planning');eq(done26.productionGate,'HOLD');eq((await expect('iam/market-readiness',{body:req26},200)).replay,true);await expect('iam/market-readiness',{body:{...req26,data:{...review26,decision:'return'}}},409);await cmd26(owner,'review',review26,409);
let risk26=(await cmd26(ai,'submit',{...proposal26,scenario:{profile:'Stress'}})).record;await cmd26(owner,'review',{recordId:risk26.id,version:risk26.version,decision:'endorse_planning'},409);eq((await cmd26(owner,'review',{recordId:risk26.id,version:risk26.version,decision:'return'})).record.status,'Returned');
eq(JSON.parse(getState()).operations,JSON.parse(before26).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B26: seven scoped market views, adoption/economics invariants, B25 scope linkage, stress and zero capacity, MFA, human review and immutable HOLD PASS');

const before27=getState(),cmd27=(who,action,data,code=200,extra={})=>expect('iam/field-pilot',{who,body:{tenant,action,data,requestId:crypto.randomUUID()},...extra},code);
await expect('iam/field-pilot',{who:null,tenant},401);
for(const who of [owner,consumer,sponsor,company,merchant,institution,ai]){let x=await expect('iam/field-pilot',{who,tenant},200);eq(x.productionGate,'HOLD');eq(x.campaigns,[]);eq((await expect('iam/workspace',{who,tenant},200)).modules.some(m=>m.id==='field-pilot'),true)}
await expect('iam/field-pilot-lab',{who:ai,body:{tenant,scenario:'ready'}},403);await expect('iam/field-pilot-lab',{body:{tenant,scenario:'live'}},422);
for(const scenario of ['ready','gap','withdrawal','decline']){let lab=await expect('iam/field-pilot-lab',{body:{tenant,scenario}},200);eq(lab.status,'PASS');eq(lab.checks.length,8);eq(lab.roles.length,7);eq(lab.productionGate,'HOLD');eq(lab.persistentEffects,0);eq(lab.decision,scenario==='gap'?'Returned':'Endorsed for field planning')}
eq(getState(),before27);
const create27={projectionId:done26.record.id};await cmd27(owner,'create',create27,403);await cmd27(ai,'create',create27,403,{mfa:null});await cmd27(ai,'create',{projectionId:risk26.id},409);await cmd27(ai,'create',{projectionId:done26.record.id,contacts:['fictional']},422);
let c27=(await cmd27(ai,'create',create27)).campaign;await cmd27(ai,'create',create27,409);
const data27=(extra={})=>({campaignId:c27.id,version:c27.version,...extra}),att27=(who,evidence,code=200)=>cmd27(who,'attest',data27({evidence}),code);
await cmd27(ai,'assess',data27(),409);await cmd27(owner,'review',data27({decision:'endorse_planning'}),409);await cmd27(consumer,'withdraw',data27(),409);
let t27=c27.targets,i27={channel:'Community referral',ambassadors:4,reach:t27.reach,accessibility:true,fallback:true},s27={channel:'Partner workshop',contacted:t27.sponsors+5,qualified:t27.sponsors+2,committed:t27.sponsors-1,renewal:t27.sponsors-2,dueDiligence:true},f27={channel:'Institution introduction',contacted:t27.companies+3,qualified:t27.companies+1,committed:t27.companies,capacity:t27.companies*t27.companyCapacity,dueDiligence:true,continuity:true},m27={channel:'Partner workshop',contacted:t27.merchants+4,qualified:t27.merchants+2,committed:t27.merchants,capacity:t27.merchants*t27.merchantCapacity,dueDiligence:true,continuity:true},u27={choice:'opt_in',sample:10,accessible:9,foodAccessPositive:8,optionalLearningInterest:6};
await att27(ai,i27,403);await att27(sponsor,{...s27,qualified:s27.contacted+1},422);await att27(company,{...f27,capacity:f27.capacity+1},422);await att27(consumer,{choice:'decline',sample:1},422);await att27(consumer,{...u27,optionalLearningInterest:11},422);await att27(institution,{...i27,phone:'not allowed'},422);
c27=(await att27(institution,i27)).campaign;c27=(await att27(sponsor,s27)).campaign;c27=(await att27(company,f27)).campaign;c27=(await att27(merchant,m27)).campaign;
const req27={tenant,action:'attest',data:data27({evidence:u27}),requestId:crypto.randomUUID()};c27=(await expect('iam/field-pilot',{who:consumer,body:req27},200)).campaign;eq((await expect('iam/field-pilot',{who:consumer,body:req27},200)).replay,true);await expect('iam/field-pilot',{who:consumer,body:{...req27,data:{...req27.data,evidence:{...u27,accessible:8}}}},409);await att27(consumer,{choice:'decline'},409);
let sc27=(await expect('iam/field-pilot',{who:sponsor,tenant},200)).campaigns[0];eq(Object.keys(sc27.evidence),['sponsor']);eq(sc27.assessment,null);
c27=(await cmd27(ai,'assess',data27())).campaign;eq(c27.assessment.readiness,'Needs revision');await cmd27(ai,'review',data27({decision:'endorse_planning'}),403);await cmd27(owner,'review',data27({decision:'activate_production'}),422);await cmd27(owner,'review',data27({decision:'endorse_planning'}),409);
c27=(await cmd27(owner,'review',data27({decision:'return'}))).campaign;eq(c27.status,'Returned');c27=(await att27(sponsor,{...s27,committed:t27.sponsors})).campaign;c27=(await cmd27(ai,'assess',data27())).campaign;eq(c27.assessment.readiness,'Meets fictional planning thresholds');await cmd27(owner,'review',data27({decision:'endorse_planning'}),403,{mfa:null});c27=(await cmd27(owner,'review',data27({decision:'endorse_planning'}))).campaign;eq(c27.status,'Endorsed for field planning');
await cmd27(sponsor,'withdraw',data27(),403);await cmd27(consumer,'withdraw',data27({version:1}),409);c27=(await cmd27(consumer,'withdraw',data27())).campaign;eq(c27.status,'Collecting fictional evidence');eq(c27.evidence.consumer,{choice:'withdrawn',sample:0});eq(c27.assessment,null);eq(c27.review,null);await expect('iam/field-pilot',{who:consumer,body:req27},409);await att27(consumer,u27,409);eq(Object.values(JSON.parse(getState()).fieldPilot.requests).filter(e=>e.invalidated).every(e=>e.result===null),true);
c27=(await cmd27(ai,'assess',data27())).campaign;eq(c27.assessment.research,{choice:'withdrawn',sample:0});c27=(await cmd27(owner,'review',data27({decision:'endorse_planning'}))).campaign;eq(c27.status,'Endorsed for field planning');eq(c27.productionGate,'HOLD');eq(JSON.parse(getState()).operations,JSON.parse(before27).operations);eq((await expect('iam/context',{tenant},200)).auditVerified,true);
console.log('B27: partner funnels, seven scoped persona roles, B25/B26 linkage, unmet readiness, voluntary choice and replay-safe withdrawal, independent review, audit and immutable HOLD PASS');

let first=members[0];await expect('iam/membership',{body:{tenant,memberId:first.member.id,status:'Suspended',reason:'Synthetic access review'}},200);await expect('iam/context',{who:first.who,tenant},403);await expect('iam/resource',{who:first.who,body:{tenant,kind:'claim',name:'blocked'}},403);await expect('iam/membership',{body:{tenant,memberId:first.member.id,status:'Active',reason:'Synthetic restoration'}},200);await expect('iam/context',{who:first.who,tenant},200);await op(first.who,'goal',{name:'Old session'},403);await expect('iam/membership',{body:{tenant,memberId:first.member.id,status:'Revoked',reason:'Synthetic offboarding'}},200);await expect('iam/context',{who:first.who,tenant},403);await expect('iam/membership',{body:{tenant,memberId:first.member.id,status:'Active',reason:'attempt'}},409);
let c=await expect('iam/invite',{body:{tenant,email:'cancel@example.test',role:'Consumer'}},200);await expect('iam/cancel-invite',{body:{tenant,inviteId:c.inviteId}},200);await expect('iam/accept',{who:{subject:'cancel',email:'cancel@example.test'},body:{tenant,token:c.token}},403);let exp=await expect('iam/invite',{body:{tenant,email:'expire@example.test',role:'Consumer'}},200);let row=sql.prepare('SELECT state_json FROM fd_iam_tenants WHERE tenant_id=?').get(tenant);let s=JSON.parse(row.state_json);s.invites.find(x=>x.id===exp.inviteId).expires=0;sql.prepare('UPDATE fd_iam_tenants SET state_json=? WHERE tenant_id=?').run(JSON.stringify(s),tenant);await expect('iam/accept',{who:{subject:'expire',email:'expire@example.test'},body:{tenant,token:exp.token}},403);
const otherOwner={subject:'separate-owner',email:owner.email};const otherTenant=(await expect('iam/bootstrap',{who:otherOwner,body:{}},200)).tenant;assert.notEqual(otherTenant,tenant);checks++;await expect('iam/context',{who:otherOwner,tenant},403);await expect('iam/pilot-ops',{who:otherOwner,tenant},403);await expect('iam/market-readiness',{who:otherOwner,tenant},403);await expect('iam/field-pilot',{who:otherOwner,tenant},403);await expect('iam/field-pilot',{who:ai,tenant:otherTenant},403);await expect('iam/field-pilot',{who:otherOwner,body:{tenant,action:'create',data:{projectionId:done26.record.id},requestId:crypto.randomUUID()}},403);await expect('iam/market-simulate',{who:otherOwner,body:{tenant,scenario:{}}},403);await expect('iam/market-readiness',{who:ai,tenant:otherTenant},403);await expect('iam/pilot-ops',{who:ai,tenant:otherTenant},403);await expect('iam/observability-command',{who:otherOwner,tenant},403);await expect('iam/pilot-control',{who:otherOwner,tenant},403);await expect('iam/continuity-control',{who:otherOwner,tenant},403);await expect('iam/release-assurance',{who:otherOwner,tenant},403);await expect('iam/release-assurance-lab',{who:otherOwner,body:{tenant,scenario:'seven-persona'}},403);await expect('iam/continuity-control-lab',{who:otherOwner,body:{tenant,scenario:'recovery'}},403);await expect('iam/pilot-control-lab',{who:otherOwner,body:{tenant,scenario:'routine'}},403);await expect('iam/context',{who:members[1].who,tenant:otherTenant},403);await expect('iam/operations',{who:members[1].who,tenant:otherTenant},403);await expect('iam/agent-control',{who:ai,tenant:otherTenant},403);await expect('iam/prosperity',{who:ai,tenant:otherTenant},403);await expect('iam/funding',{who:ai,tenant:otherTenant},403);await expect('iam/community',{who:ai,tenant:otherTenant},403);await expect('iam/reliability',{who:ai,tenant:otherTenant},403);await expect('iam/assurance',{who:ai,tenant:otherTenant},403);await expect('iam/workspace',{who:ai,tenant:otherTenant},403);await expect('iam/orchestration',{who:ai,tenant:otherTenant},403);await expect('iam/runtime-bus',{who:ai,tenant:otherTenant},403);await expect('iam/intelligence',{who:ai,tenant:otherTenant},403);await expect('iam/knowledge',{who:ai,tenant:otherTenant},403);await expect('iam/collaboration',{who:ai,tenant:otherTenant},403);await expect('iam/collaboration',{who:ai,body:{tenant:otherTenant,action:'tick',data:{missionId:mm21.id,workerId:worker18.workerId},requestId:crypto.randomUUID()}},403);await expect('iam/knowledge',{who:ai,body:{tenant:otherTenant,action:'retrieve',data:{agentId:'FD-AGT-001',topic:'Food access'},requestId:crypto.randomUUID()}},403);await expect('iam/runtime-bus',{who:ai,body:{tenant:otherTenant,action:'pump',data:{workerId:worker18.workerId},requestId:crypto.randomUUID()}},403);await expect('iam/orchestration',{who:ai,body:{tenant:otherTenant,action:'advance',data:{runId:run17.id},requestId:crypto.randomUUID()}},403);await expect('iam/workspace',{who:ai,body:{tenant:otherTenant,action:'handoff',data:{source:'risk',sourceId:riskCandidate.id},requestId:crypto.randomUUID()}},403);await expect('iam/assurance',{who:ai,body:{tenant:otherTenant,action:'report',data:risk14,requestId:crypto.randomUUID()}},403);await expect('iam/reliability',{who:ai,body:{tenant:otherTenant,action:'report',data:incidentData,requestId:crypto.randomUUID()}},403);await expect('iam/community',{who:ai,body:{tenant:otherTenant,action:'propose',data:{...circle,kind:'Geographic pilot proposal'},requestId:crypto.randomUUID()}},403);await expect('iam/funding',{who:ai,body:{tenant:otherTenant,action:'propose',data:{area:'North',amount:100,reason:'Cross tenant'},requestId:crypto.randomUUID()}},403);await expect('iam/prosperity',{who:ai,body:{tenant:otherTenant,action:'propose',data:{period:'Current'},requestId:crypto.randomUUID()}},403);await expect('iam/operate',{who:members[1].who,body:{tenant:otherTenant,action:'campaign',data:{},requestId:crypto.randomUUID()}},403);await expect('iam/resource?id='+members[1].resource,{who:otherOwner,tenant:otherTenant},404);let invitation=await expect('iam/invite',{body:{tenant,email:'race@example.test',role:'Consumer'}},200);const racer={subject:'race',email:'race@example.test'};let replies=await Promise.all([req('iam/accept',{who:racer,body:{tenant,token:invitation.token}}),req('iam/accept',{who:racer,body:{tenant,token:invitation.token}})]);eq(replies.map(x=>x.code).sort(),[200,403]);
// Verify server-side legacy owner restriction and existing B07 runner remains functional.
const legacy=await expect('session',{body:{persona:'Administrator'}},200);const report=await expect('certify',{session:legacy.token,body:{persona:'Consumer',runId:crypto.randomUUID()}},200);eq(report.report.status,'PASS');eq((await expect('iam/context',{tenant},200)).auditVerified,true);const before=sql.prepare('SELECT COUNT(*) AS n FROM fd_iam_tenants').get().n;await expect('iam/certification',{who:members[1].who,tenant},403);let hosted=await expect('iam/certification',{body:{tenant}},200);eq(hosted.report.status,'PASS');eq(hosted.report.platformIndependentSignIns,'NOT CERTIFIED');eq(Object.keys(hosted.report.layouts).length,7);eq(sql.prepare('SELECT COUNT(*) AS n FROM fd_iam_tenants').get().n,before);eq((await expect('iam/certification',{tenant},200)).report.digest,hosted.report.digest);console.log('Hosted fixture route: '+hosted.report.checks.length+' checks passed locally; cleanup and evidence persistence verified.');console.log('PASS: '+checks+' IAM and compatibility assertions; independent synthetic subjects, cross-tenant isolation, invitation replay/cancel/expiry, immediate suspension/revocation and audit integrity.');
