import assert from 'node:assert/strict';
import {readFileSync,readdirSync,existsSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
const read=p=>readFileSync(p,'utf8');
let checked=0;
for(const f of readdirSync('web').filter(f=>f.endsWith('.js'))){
 const s=read('web/'+f);
 for(const m of s.matchAll(/<(div|a) class="brand"[^>]*>/g)){
  assert.equal(m[1],'a',f+' logo semantic link');
  assert.match(m[0],/href="\/landing\.html"/,f+' home route');
  assert.match(m[0],/aria-label="Foodify AI home"/,f+' accessible name');checked++;
 }
}
for(const [path,base] of [['web/landing.html','web'],['vercel-preview/index.html','vercel-preview'],['vercel-preview/landing.html','vercel-preview']]){
 const s=read(path);
 assert.doesNotMatch(s,/cloud readiness/i,path+' landing must prioritize workspace');
 const workspace=base==='web'?'/workspace.html':'https://foodify-ai-demo.olufemi-adey-1577.chatgpt.site/workspace.html';
 assert.ok(s.includes('href="'+workspace+'">Workspace</a>'),path+' workspace CTA');
 assert.equal([...s.matchAll(/href="([^"]+)"[^>]*>(?:Workspace|Explore the governed workspace|Explore the workspace|Enterprise workspace)<\/a>/g)].filter(m=>m[1]===workspace).length,4,path+' all four workspace links');
 assert.match(s,/<header class="site-header">/);assert.match(s,/<nav id="main-nav"/);assert.match(s,/<footer class="site-footer">/);
 assert.match(s,/aria-controls="main-nav" aria-expanded="false"/);assert.equal([...s.matchAll(/class="brand" href="\/landing.html"/g)].length,2);
 for(const [,href] of s.matchAll(/href="([^"]+)"/g)){
  if(href.startsWith('#'))assert.match(s,new RegExp('id="'+href.slice(1)+'"'),href);
  else if(href==='/prototype'&&base==='web')assert.ok(existsSync('web/index.html'));
  else if(href.startsWith('/'))assert.ok(existsSync(base+href),path+' '+href);
 }
 for(const [,src] of s.matchAll(/(?:src)="(\/[^"]+)"/g))assert.ok(existsSync(base+src),path+' '+src);
}
assert.match(read('vercel-preview/portability.js'),/portable\?'\/twin\.html'/);
assert.equal(JSON.parse(read('vercel-preview/health.json')).productionGate,'HOLD');
assert.equal(JSON.parse(read('vercel-preview/health.json')).operationalApi,false);
if(!process.argv.includes('--static-only')){
const worker=(await import(pathToFileURL(process.cwd()+'/dist/server/index.js'))).default;
const fetchRoute=async path=>worker.fetch(new Request('https://foodify.example'+path),{});
for(const path of ['/','/landing.html']){let r=await fetchRoute(path);assert.equal(r.status,200);assert.match(await r.text(),/<header class="site-header">/)}
for(const path of ['/workspace.html','/prototype','/twin.html','/portability.html']){let r=await fetchRoute(path);assert.equal(r.status,200)}
}
console.log('PASS: '+checked+' dashboard logo instances; '+(process.argv.includes('--static-only')?'':'hosted root, home, workspace, prototype, twin and portability routes; ')+'static nav/footer links, images, and immutable HOLD.');
