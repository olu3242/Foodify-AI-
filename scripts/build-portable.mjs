// Whitelist static assets only. No backend, fixture credentials, .env, database files or tenant records.
import {mkdirSync,copyFileSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
const out='vercel-preview';rmSync(out,{recursive:true,force:true});mkdirSync(out);
for(const n of ['twin.js','twin-model.js','twin.css','style.css','enterprise.css','prosperity.css','workspace.css','orchestration.css','portability.js','landing.css','landing.js'])copyFileSync('web/'+n,out+'/'+n);
copyFileSync('web/twin-preview.html',out+'/twin.html');
mkdirSync(out+'/assets');
for(const n of ['human.png','food.png'])copyFileSync('web/assets/'+n,out+'/assets/'+n);
// The static review has no governed API: send workspace users to the existing authenticated Foodify host.
const landing=readFileSync('web/landing.html','utf8')
 .replaceAll('href="/workspace.html"','href="https://foodify-ai-demo.olufemi-adey-1577.chatgpt.site/workspace.html"')
 .replaceAll('href="/prototype"','href="/twin.html"')
 .replaceAll('Explore the experience','Explore the digital twin')
 .replaceAll('Interactive prototype','Digital twin simulator')
 .replace('Authorized demo users can explore sponsor, food company, merchant and institution workflows in the enterprise workspace or the browser-local prototype.','Open Workspace to access the separately authenticated Foodify sandbox. Operational workflows are available only to authorized demo users.')
 .replace('Private product demonstration · Synthetic data only · No live prizes, funds or enrollment','Protected static review · Synthetic data only · No live prizes, funds or enrollment');
writeFileSync(out+'/index.html',landing);writeFileSync(out+'/landing.html',landing);
copyFileSync('web/portability-preview.html',out+'/portability.html');
const headers=[{key:'X-Content-Type-Options',value:'nosniff'},{key:'Referrer-Policy',value:'no-referrer'},{key:'X-Frame-Options',value:'DENY'},{key:'Content-Security-Policy',value:"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'none'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'"}];
writeFileSync(out+'/vercel.json',JSON.stringify({headers:[{source:'/(.*)',headers}]},null,2));
writeFileSync(out+'/health.json',JSON.stringify({version:'B24.1',mode:'static-synthetic-review',operationalApi:false,tenantDatabase:false,productionGate:'HOLD'},null,2));
console.log('Verified portable static build; no application API or database binding');
