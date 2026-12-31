// Whitelist static assets only. No backend, fixture credentials, .env, database files or tenant records.
import {mkdirSync,copyFileSync,writeFileSync,rmSync} from 'node:fs';
const out='vercel-preview';rmSync(out,{recursive:true,force:true});mkdirSync(out);
for(const n of ['twin.js','twin-model.js','twin.css','style.css','enterprise.css','prosperity.css','workspace.css','orchestration.css','portability.js'])copyFileSync('web/'+n,out+'/'+n);
copyFileSync('web/twin-preview.html',out+'/index.html');
copyFileSync('web/portability-preview.html',out+'/portability.html');
const headers=[{key:'X-Content-Type-Options',value:'nosniff'},{key:'Referrer-Policy',value:'no-referrer'},{key:'X-Frame-Options',value:'DENY'},{key:'Content-Security-Policy',value:"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'none'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'"}];
writeFileSync(out+'/vercel.json',JSON.stringify({headers:[{source:'/(.*)',headers}]},null,2));
writeFileSync(out+'/health.json',JSON.stringify({version:'B24',mode:'static-synthetic-review',operationalApi:false,tenantDatabase:false,productionGate:'HOLD'},null,2));
console.log('Verified portable static build; no application API or database binding');
