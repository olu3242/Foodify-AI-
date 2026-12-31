// Adapter contract for the existing worker. Host must supply a server-side bound
// PostgreSQL query function from a dedicated synthetic staging database.
const schema='foodify_synthetic';
const sqls=[
'SELECT revision,state_json FROM fd_workspaces WHERE owner_id=?',
'INSERT OR IGNORE INTO fd_workspaces(owner_id,revision,state_json,created_at) VALUES(?,0,?,?)',
'SELECT persona,owner_id,expires_at FROM fd_sessions WHERE token_hash=?',
'INSERT INTO fd_sessions(token_hash,owner_id,persona,created_at,expires_at) VALUES(?,?,?,?,?)',
'DELETE FROM fd_sessions WHERE owner_id=?',
'DELETE FROM fd_workspaces WHERE owner_id=?',
'INSERT INTO fd_workspaces(owner_id,revision,state_json,created_at) VALUES(?,0,?,?) ON CONFLICT(owner_id) DO UPDATE SET revision=revision+1,state_json=excluded.state_json',
'SELECT state_json FROM fd_workspaces WHERE owner_id=?',
'UPDATE fd_workspaces SET state_json=?,revision=revision+1 WHERE owner_id=? AND revision=?',
'SELECT revision,state_json FROM fd_iam_tenants WHERE tenant_id=?',
'INSERT OR IGNORE INTO fd_iam_tenants(tenant_id,revision,state_json,created_at) VALUES(?,0,?,?)',
'UPDATE fd_iam_tenants SET state_json=?,revision=revision+1 WHERE tenant_id=? AND revision=?',
'DELETE FROM fd_iam_tenants WHERE tenant_id=?'
];
const allowed=new Set(sqls);
export function translate(sql){
 if(!allowed.has(sql))throw Error('Unregistered SQL statement');
 let n=0,ignore=sql.startsWith('INSERT OR IGNORE');
 let out=sql.replace('INSERT OR IGNORE INTO','INSERT INTO').replace(/\b(fd_workspaces|fd_sessions|fd_iam_tenants)\b/g,schema+'.$1').replace(/\?/g,()=>'$'+(++n));
 if(ignore)out+=' ON CONFLICT DO NOTHING';
 if(out.includes('DO UPDATE SET revision=revision+1'))out=out.replace('DO UPDATE SET revision=revision+1','DO UPDATE SET revision=fd_workspaces.revision+1');
 return {sql:out,count:n};
}
export function makePostgresAdapter(query){
 if(typeof query!=='function')throw Error('Server database driver unavailable');
 async function ensureMarker(){const result=await query("SELECT purpose,version FROM foodify_synthetic.fd_environment WHERE singleton=1",[]);if(result.rows?.length!==1||result.rows[0].purpose!=='synthetic-preview'||Number(result.rows[0].version)!==1)throw Error('Isolated database marker unavailable')}
 return {async verify(){await ensureMarker()},prepare(input){const prepared=translate(input);return {bind(...args){if(args.length!==prepared.count)throw Error('Query parameter mismatch');return {async first(){const r=await query(prepared.sql,args),row=r.rows?.[0];if(!row)return undefined;const x={...row};if(x.expires_at!==undefined){x.expires_at=Number(x.expires_at);if(!Number.isSafeInteger(x.expires_at))throw Error('Invalid session expiry')}return x},async run(){const r=await query(prepared.sql,args);if(!Number.isInteger(r.rowCount)||r.rowCount<0)throw Error('Database row count unavailable');return {meta:{changes:r.rowCount}}}}}}}}
}
