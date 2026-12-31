// Operator-supplied external custody only; never generate or log a key.
import {readFileSync,writeFileSync} from 'node:fs';import {archiveLogical,restoreLogical} from './logical-backup.mjs';
const [mode,input,output]=process.argv.slice(2);const value=process.env.FOODIFY_EVIDENCE_KEY_HEX;
if(!['seal','restore'].includes(mode)||!input||!output||!value||!(/^[a-f0-9]{64}$/i.test(value)))throw Error('Usage: provide approved 32-byte external custody key through FOODIFY_EVIDENCE_KEY_HEX, then seal|restore <input> <new-private-output>');
const key=Buffer.from(value,'hex');delete process.env.FOODIFY_EVIDENCE_KEY_HEX;
try{const content=JSON.parse(readFileSync(input,'utf8')),result=mode==='seal'?archiveLogical(content,key,{retentionDays:7}):restoreLogical(content,key);writeFileSync(output,JSON.stringify(result),{flag:'wx',mode:0o600});console.log('Synthetic archive operation complete; key not written.');}finally{key.fill(0)}
