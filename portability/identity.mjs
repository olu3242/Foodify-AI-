import {createPublicKey,verify,createHash} from 'node:crypto';
const error=()=>Object.assign(new Error('Verified identity required'),{status:401});
const decode=s=>{if(!/^[A-Za-z0-9_-]+$/.test(s))throw error();return JSON.parse(Buffer.from(s,'base64url').toString('utf8'))};
export function verifyIdentity(token,{issuer,audience,publicJwk,nowSeconds=Math.floor(Date.now()/1000)}){
 try{
  if(typeof token!=='string'||token.length>8192||typeof issuer!=='string'||!issuer.startsWith('https://')||!audience||!publicJwk||publicJwk.kty!=='RSA'||!publicJwk.kid||publicJwk.d)throw error();
  const parts=token.split('.');if(parts.length!==3||!parts.every(x=>/^[A-Za-z0-9_-]+$/.test(x)))throw error();
  const [h,p,s]=parts,header=decode(h),claims=decode(p);
  if(header.alg!=='RS256'||header.kid!==publicJwk.kid||header.crit||header.jku||header.x5u||header.jwk||header.typ!=='at+jwt')throw error();
  if(!verify('RSA-SHA256',Buffer.from(h+'.'+p),createPublicKey({key:publicJwk,format:'jwk'}),Buffer.from(s,'base64url')))throw error();
  if(claims.iss!==issuer||claims.aud!==audience||typeof claims.sub!=='string'||!claims.sub||claims.sub.length>200||claims.email_verified!==true||typeof claims.email!=='string'||claims.email.length>254||!/^\S+@\S+\.\S+$/.test(claims.email))throw error();
  if(!Number.isInteger(claims.exp)||!Number.isInteger(claims.iat)||claims.exp<=nowSeconds||claims.iat>nowSeconds+30||claims.exp-claims.iat>900||claims.exp<=claims.iat||claims.nbf!==undefined&&(!Number.isInteger(claims.nbf)||claims.nbf>nowSeconds+30))throw error();
  return {subject:createHash('sha256').update(issuer+'\0'+claims.sub).digest('hex'),email:claims.email.toLowerCase()};
 }catch{throw error()}
}
