import {createPublicKey,createPrivateKey,publicEncrypt,privateDecrypt,randomBytes,createCipheriv,createDecipheriv,createHash,constants} from 'node:crypto';
const DAY=86400000,hash=b=>createHash('sha256').update(b).digest('hex'),pub=k=>k?.type==='public'?k:createPublicKey(k),priv=k=>k?.type==='private'?k:createPrivateKey(k);
function ensureRsa(k){if(k.asymmetricKeyType!=='rsa'||(k.asymmetricKeyDetails?.modulusLength||0)<3072)throw Error('Approved RSA-3072+ custody key required');return k;}
const fingerprint=k=>hash(pub(k).export({type:'spki',format:'der'}));
export function sealDump(data,publicKey,{now=Date.now(),retentionDays=7}={}){
 if(!Buffer.isBuffer(data)||data.length===0||data.length>64*1024*1024||!Number.isSafeInteger(now)||!Number.isInteger(retentionDays)||retentionDays<1||retentionDays>30)throw Error('Invalid synthetic backup policy');
 const pk=ensureRsa(pub(publicKey)),key=randomBytes(32),iv=randomBytes(12),header={format:'foodify-synthetic-relational/v1',productionGate:'HOLD',algorithm:'RSA-OAEP-SHA256/AES-256-GCM',fingerprint:fingerprint(pk),createdAt:now,expiresAt:now+retentionDays*DAY,retentionDays,digest:hash(data),bytes:data.length};
 try{const wrapped=publicEncrypt({key:pk,padding:constants.RSA_PKCS1_OAEP_PADDING,oaepHash:'sha256'},key),cipher=createCipheriv('aes-256-gcm',key,iv);cipher.setAAD(Buffer.from(JSON.stringify(header)));const ct=Buffer.concat([cipher.update(data),cipher.final()]);return {header,wrappedKey:wrapped.toString('base64'),iv:iv.toString('hex'),tag:cipher.getAuthTag().toString('hex'),ciphertext:ct.toString('base64')};}finally{key.fill(0)}
}
export function openDump(envelope,privateKey,{now=Date.now()}={}){
 const sk=ensureRsa(priv(privateKey)),h=envelope?.header;
 if(!h||h.format!=='foodify-synthetic-relational/v1'||h.productionGate!=='HOLD'||h.algorithm!=='RSA-OAEP-SHA256/AES-256-GCM'||h.fingerprint!==fingerprint(sk)||!Number.isSafeInteger(now)||!Number.isSafeInteger(h.createdAt)||!Number.isInteger(h.retentionDays)||h.retentionDays<1||h.retentionDays>30||h.expiresAt!==h.createdAt+h.retentionDays*DAY||now<h.createdAt||now>=h.expiresAt||!Number.isSafeInteger(h.bytes)||h.bytes<1||h.bytes>64*1024*1024||!(/^[a-f0-9]{64}$/.test(h.digest))||!(/^[a-f0-9]{24}$/.test(envelope.iv))||!(/^[a-f0-9]{32}$/.test(envelope.tag)))throw Error('Custody manifest, key or retention rejected');
 const key=privateDecrypt({key:sk,padding:constants.RSA_PKCS1_OAEP_PADDING,oaepHash:'sha256'},Buffer.from(envelope.wrappedKey,'base64'));
 try{const d=createDecipheriv('aes-256-gcm',key,Buffer.from(envelope.iv,'hex'));d.setAAD(Buffer.from(JSON.stringify(h)));d.setAuthTag(Buffer.from(envelope.tag,'hex'));const data=Buffer.concat([d.update(Buffer.from(envelope.ciphertext,'base64')),d.final()]);if(data.length!==h.bytes||hash(data)!==h.digest)throw Error('Relational dump integrity mismatch');return data;}finally{key.fill(0)}
}
