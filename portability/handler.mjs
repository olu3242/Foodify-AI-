// NOT a deployed endpoint yet. Bind to an independently certified identity provider
// and a dedicated synthetic DB through a server-side driver. No fallback identity.
import {api} from '../worker/backend.mjs';
import {verifyIdentity} from './identity.mjs';
const reply=(status,message)=>new Response(JSON.stringify({message,productionGate:'HOLD'}),{status,headers:{'content-type':'application/json','cache-control':'no-store','x-content-type-options':'nosniff'}});
export function createPortableHandler({environment,mode,origin,identity,db,ownerEmail,mfaKey}){
 return async request=>{
  // Production is always blocked, regardless of configuration.
  if(environment!=='preview'||mode!=='synthetic-preview')return reply(503,'Portable API disabled; B08.1 HOLD');
  if(!origin||!origin.startsWith('https://')||!db?.prepare||!db?.verify||!ownerEmail||!mfaKey||!identity)return reply(503,'Portable security dependencies unavailable');
  let url=new URL(request.url);if(url.origin!==origin||!url.pathname.startsWith('/api/iam/')||!['GET','POST'].includes(request.method))return reply(403,'Route unavailable');
  if(request.method==='POST'&&request.headers.get('origin')!==origin)return reply(403,'Cross-origin write blocked');
  let principal;try{const auth=request.headers.get('authorization')||'';if(!auth.startsWith('Bearer '))throw Error();principal=verifyIdentity(auth.slice(7),identity)}catch{return reply(401,'Verified identity required')}
  // Never forward externally supplied platform identity/role headers. Reconstruct only after signature verification.
  const headers=new Headers({'oai-authenticated-user-id':principal.subject,'oai-authenticated-user-email':principal.email});
  for(const k of ['origin','content-type','x-foodify-mfa']){let value=request.headers.get(k);if(value)headers.set(k,value)}
  let body;try{if(request.method==='POST'){if(!/^application\/json(?:;|$)/i.test(headers.get('content-type')||''))return reply(415,'JSON required');const reader=request.body?.getReader();let chunks=[],size=0;if(reader){while(true){let {value,done}=await reader.read();if(done)break;size+=value.byteLength;if(size>6000){await reader.cancel();return reply(413,'Request too large')}chunks.push(value)}}body=Buffer.concat(chunks.map(x=>Buffer.from(x)))}await db.verify()}catch{return reply(503,'Synthetic database unavailable')}
  return api(new Request(url,{method:request.method,headers,...(body?{body}:{})}),{DB:db,FD_OWNER_EMAIL:ownerEmail,FD_IAM_MFA_KEY:mfaKey})
 }
}
