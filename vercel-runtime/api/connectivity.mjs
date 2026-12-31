import {neon} from '@neondatabase/serverless';
import {certifyConnectivity} from '../server/probe.mjs';
// The protected preview only; no token issuance, user/tenant data, or ledger mutation.
export default async function handler(req,res){
 const out=await certifyConnectivity({method:req.method,env:process.env,queryFactory:uri=>{
   const sql=neon(uri,{fullResults:true,fetchOptions:{signal:AbortSignal.timeout(8000)}});
   return (text,params)=>sql.query(text,params);
 }});
 res.setHeader('Cache-Control','no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 res.setHeader('Referrer-Policy','no-referrer');
 res.setHeader('Content-Security-Policy',"default-src 'none'; frame-ancestors 'none'");
 if(out.status===405)res.setHeader('Allow','GET');
 res.status(out.status).json(out.body);
}
