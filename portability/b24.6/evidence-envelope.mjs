import {createCipheriv, createDecipheriv, randomBytes, createHash} from 'node:crypto';
const aad=Buffer.from('foodify-synthetic-evidence/v1');
export function sealEvidence(evidence,key){
 if(!Buffer.isBuffer(key)||key.length!==32)throw Error('A 32-byte archive key is required');
 const iv=randomBytes(12),clear=Buffer.from(JSON.stringify(evidence)),cipher=createCipheriv('aes-256-gcm',key,iv);cipher.setAAD(aad);
 const ciphertext=Buffer.concat([cipher.update(clear),cipher.final()]);
 return {format:'foodify-synthetic-evidence/v1',iv:iv.toString('hex'),tag:cipher.getAuthTag().toString('hex'),ciphertext:ciphertext.toString('base64'),digest:createHash('sha256').update(clear).digest('hex')};
}
export function openEvidence(envelope,key){
 if(envelope.format!=='foodify-synthetic-evidence/v1'||!Buffer.isBuffer(key)||key.length!==32||!/^[0-9a-f]{24}$/.test(envelope.iv)||!/^[0-9a-f]{32}$/.test(envelope.tag))throw Error('Invalid evidence envelope');
 const decipher=createDecipheriv('aes-256-gcm',key,Buffer.from(envelope.iv,'hex'));decipher.setAAD(aad);decipher.setAuthTag(Buffer.from(envelope.tag,'hex'));
 const clear=Buffer.concat([decipher.update(Buffer.from(envelope.ciphertext,'base64')),decipher.final()]);
 if(createHash('sha256').update(clear).digest('hex')!==envelope.digest)throw Error('Evidence digest mismatch');
 return JSON.parse(clear.toString());
}
