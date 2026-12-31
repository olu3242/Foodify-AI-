import {sealEvidence,openEvidence} from '../b24.6/evidence-envelope.mjs';
const DAY=86_400_000;
export function createCheckpoint(snapshot,key,{now=Date.now(),retentionDays=7}={}){
 if(!Number.isSafeInteger(now)||!Number.isInteger(retentionDays)||retentionDays<1||retentionDays>30||snapshot?.productionGate!=='HOLD')throw Error('Invalid synthetic checkpoint policy');
 return sealEvidence({type:'foodify-synthetic-checkpoint/v1',createdAt:now,expiresAt:now+retentionDays*DAY,retentionDays,snapshot},key);
}
export function inspectCheckpoint(envelope,key,{now=Date.now()}={}){
 if(!Number.isSafeInteger(now))throw Error('Invalid clock');
 const m=openEvidence(envelope,key);
 if(m.type!=='foodify-synthetic-checkpoint/v1'||!Number.isSafeInteger(m.createdAt)||!Number.isInteger(m.retentionDays)||m.retentionDays<1||m.retentionDays>30||m.expiresAt!==m.createdAt+m.retentionDays*DAY||m.snapshot?.productionGate!=='HOLD'||now<m.createdAt)throw Error('Invalid checkpoint manifest');
 return {status:now>=m.expiresAt?'expired_review_required':'recoverable',createdAt:m.createdAt,expiresAt:m.expiresAt,retentionDays:m.retentionDays};
}
export function restoreCheckpoint(envelope,key,options){if(inspectCheckpoint(envelope,key,options).status!=='recoverable')throw Error('Retention expired; human review required');return openEvidence(envelope,key).snapshot;}
