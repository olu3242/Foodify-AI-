import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
import {translate,makePostgresAdapter} from '../portability/postgres.mjs';
import {createPortableHandler} from '../portability/handler.mjs';
import {verifyIdentity} from '../portability/identity.mjs';
let checks=0;const eq=(a,b)=>{assert.deepEqual(a,b);checks++};
const origin='https://preview.example.test',issuer='https://identity.example.test',audience='foodify-synthetic-preview',now=Math.floor(Date.now()/1000);
const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});let jwk={...publicKey.export({format:'jwk'}),kid:'test-key'},identity={issuer,audience,publicJwk:jwk,nowSeconds:now};
const user={iss:issuer,aud:audience,sub:'fixture-admin',email:'admin@example.test',email_verified:true,iat:now,exp:now+400};
function token(claims=user,h={alg:'RS256',kid:jwk.kid,typ:'at+jwt'}){const b=x=>Buffer.from(JSON.stringify(x)).toString('base64url'),msg=b(h)+'.'+b(claims);return msg+'.'+sign('RSA-SHA256',Buffer.from(msg),privateKey).toString('base64url')}
let valid=token();eq(verifyIdentity(valid,identity).email,user.email);for(const claims of [{...user,iss:'https://evil.test'},{...user,aud:'wrong'},{...user,email_verified:false},{...user,exp:now-1},{...user,iat:now+100,exp:now+500},{...user,exp:now+10000},{...user,nbf:now+100}]){assert.throws(()=>verifyIdentity(token(claims),identity));checks++}
for(const h of [{alg:'none',kid:jwk.kid,typ:'at+jwt'},{alg:'RS256',kid:'wrong',typ:'at+jwt'},{alg:'RS256',kid:jwk.kid,typ:'JWT'},{alg:'RS256',kid:jwk.kid,typ:'at+jwt',jku:'https://evil.test'}]){assert.throws(()=>verifyIdentity(token(user,h),identity));checks++}
assert.throws(()=>verifyIdentity(valid.slice(0,-5)+'aaaaa',identity));checks++;
let sql=new DatabaseSync(':memory:');for(const f of ['0001_backend.sql','0002_enterprise_iam.sql'])sql.exec(readFileSync('drizzle/'+f,'utf8'));let marker=true;
// Contract fixture executes the translated parameters and CAS semantics against SQLite.
// No claim of live PostgreSQL compatibility/certification.
async function query(q,args){if(q.startsWith('SELECT purpose,version FROM foodify_synthetic.fd_environment'))return {rows:marker?[{purpose:'synthetic-preview',version:1}]:[],rowCount:marker?1:0};let stmt=q.replace(/foodify_synthetic\./g,'').replace(/\$\d+/g,'?').replace('fd_workspaces.revision+1','revision+1');if(stmt.startsWith('SELECT')){let rows=sql.prepare(stmt).all(...args);return {rows,rowCount:rows.length}}let r=sql.prepare(stmt).run(...args);return {rows:[],rowCount:Number(r.changes)}}
const db=makePostgresAdapter(query);
eq(translate('UPDATE fd_iam_tenants SET state_json=?,revision=revision+1 WHERE tenant_id=? AND revision=?').sql,'UPDATE foodify_synthetic.fd_iam_tenants SET state_json=$1,revision=revision+1 WHERE tenant_id=$2 AND revision=$3');
assert.throws(()=>translate('SELECT * FROM users'));checks++;
assert.throws(()=>db.prepare('DELETE FROM fd_iam_tenants WHERE tenant_id=?').bind());checks++;
let cfg={environment:'preview',mode:'synthetic-preview',origin,identity,db,ownerEmail:user.email,mfaKey:'b'.repeat(64)},handler=createPortableHandler(cfg);
const call=async(h,path,opts={})=>h(new Request(origin+'/api/iam/'+path,{method:opts.body?'POST':'GET',headers:{...(opts.token===null?{}:{authorization:'Bearer '+(opts.token||valid)}),...(opts.body?{'content-type':'application/json',origin:opts.origin||origin}:{}),...opts.headers},...(opts.body?{body:JSON.stringify(opts.body)}:{})}));
for(const environment of ['production','development','staging',undefined])eq((await call(createPortableHandler({...cfg,environment}),'bootstrap',{body:{}})).status,503);
eq((await call(createPortableHandler({...cfg,mode:'disabled'}),'bootstrap',{body:{}})).status,503);
eq((await call(handler,'bootstrap',{body:{},token:null,headers:{'oai-authenticated-user-id':'fixture-admin','oai-authenticated-user-email':user.email}})).status,401);
eq((await call(handler,'bootstrap',{body:{},origin:'https://evil.test'})).status,403);
eq((await call(handler,'bootstrap',{body:{},token:token({...user,sub:'other',email:'other@example.test'}),headers:{'oai-authenticated-user-email':user.email}})).status,403);
marker=false;eq((await call(handler,'bootstrap',{body:{}})).status,503);marker=true;
let res=await call(handler,'bootstrap',{body:{}});eq(res.status,200);let {tenant}=await res.json();let ctx=await call(handler,'context?tenant='+tenant);eq(ctx.status,200);eq((await ctx.json()).member.role,'Administrator');eq((await call(handler,'context?tenant='+tenant,{token:token({...user,sub:'other',email:'other@example.test'})})).status,403);
eq((await call(handler,'invite',{body:{tenant,email:'new@example.test',role:'Consumer'}})).status,403);
eq((await call(handler,'bootstrap',{body:{huge:'x'.repeat(8000)}})).status,413);
let a=await db.prepare('SELECT revision,state_json FROM fd_iam_tenants WHERE tenant_id=?').bind(tenant).first();let cas=()=>db.prepare('UPDATE fd_iam_tenants SET state_json=?,revision=revision+1 WHERE tenant_id=? AND revision=?').bind(a.state_json,tenant,a.revision).run();let outcomes=await Promise.all([cas(),cas()]);eq(outcomes.map(x=>x.meta.changes).sort(),[0,1]);eq((await db.prepare('SELECT revision,state_json FROM fd_iam_tenants WHERE tenant_id=?').bind(tenant).first()).revision,a.revision+1);
console.log('PASS: '+checks+' portability contract assertions; signed identity, forged header denial, preview-only routing, isolated DB marker, SQL allowlist, MFA denial, cross-tenant and CAS. Local fixture only; no live IdP or PostgreSQL.');
