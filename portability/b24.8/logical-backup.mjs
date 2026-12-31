import {createCheckpoint,restoreCheckpoint,inspectCheckpoint} from '../b24.7/checkpoint.mjs';
export function validateBundle(bundle){
 if(bundle?.productionGate!=='HOLD'||!Array.isArray(bundle.tables)||bundle.tables.length!==37) throw Error('Expected isolated B24.7 synthetic schema only');
 const names=new Set();
 for(const t of bundle.tables){
  if(!/^fd24[3-7]\.[a-z_]+$/.test(t.table_name)||names.has(t.table_name)||!Array.isArray(t.payload)||Number(t.row_count)!==t.payload.length||!/^([a-f0-9]{64})$/.test(t.table_digest))throw Error('Invalid table manifest');
  names.add(t.table_name);
 }
 return bundle;
}
export function archiveLogical(bundle,key,options){return createCheckpoint(validateBundle(bundle),key,options)}
export function restoreLogical(archive,key,options){return validateBundle(restoreCheckpoint(archive,key,options))}
export {inspectCheckpoint};
