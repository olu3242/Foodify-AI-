// Synthetic-only distributed subscriber adapter. No network or deployment credentials.
const assignments=Object.freeze({fd245_a_ops1:['synthetic-a','operations'],fd245_a_ops2:['synthetic-a','operations'],fd245_a_assure:['synthetic-a','assurance'],fd245_b_ops:['synthetic-b','operations'],fd245_b_assure:['synthetic-b','assurance']});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const hash=/^[0-9a-f]{64}$/;
const integer=/^[1-9][0-9]{0,18}$/;
export async function runBatch(client,{mode,releaseGate,worker,tenant,subscriber}={}){
 const result=status=>({status,productionGate:'HOLD'});
 const assignment=assignments[worker];
 if(mode!=='synthetic-enterprise-bus'||releaseGate!=='HOLD'||!Array.isArray(assignment)||assignment[0]!==tenant||assignment[1]!==subscriber)return result('blocked');
 try{
  const identity=(await client.query('SELECT current_database() AS db,current_user::text AS role',[]))?.rows?.[0];
  if(identity?.db!=='foodify_synthetic'||identity.role!==worker)return result('blocked');
  const rows=(await client.query('SELECT * FROM fd245.claim()',[]))?.rows;
  if(!Array.isArray(rows)||rows.length>1)return result('retry');
  if(!rows.length)return result('idle-or-contained');
  const e=rows[0],first=String(e.first_seq),last=String(e.last_seq);
  if(!uuid.test(e.token)||!hash.test(e.batch_hash)||!integer.test(first)||!integer.test(last)||BigInt(last)>9223372036854775807n||!Number.isInteger(e.event_count)||e.event_count<1||e.event_count>32||BigInt(last)-BigInt(first)+1n!==BigInt(e.event_count))return result('retry');
  const ack=(await client.query('SELECT fd245.ack($1::uuid,$2::text) AS outcome',[e.token,e.batch_hash]))?.rows?.[0]?.outcome;
  return result(ack==='committed'||ack==='replay'?ack:'retry');
 }catch{return result('retry');} // Never publish external messages or return SQL errors or lease tokens.
}
