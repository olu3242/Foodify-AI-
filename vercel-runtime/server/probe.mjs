const sql = `SELECT purpose,version,
 current_database()='foodify_synthetic' AS isolated_database,
 current_user='foodify_connectivity_probe' AS restricted_identity,
 current_setting('transaction_read_only')='on' AS read_only,
 NOT has_schema_privilege(current_user,'foodify_synthetic','CREATE') AS no_ddl,
 NOT has_table_privilege(current_user,'foodify_synthetic.fd_environment','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') AS marker_read_only,
 NOT pg_has_role(current_user,'foodify_runtime','MEMBER') AS no_runtime_membership,
 (SELECT bool_and(NOT has_table_privilege(current_user,'foodify_synthetic.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) FROM unnest(ARRAY['fd_workspaces','fd_sessions','fd_iam_tenants']) t) AS no_application_tables
 FROM foodify_synthetic.fd_environment WHERE singleton=1`;
const keys=['isolated_database','restricted_identity','read_only','no_ddl','marker_read_only','no_runtime_membership','no_application_tables'];
const result=(status, message, checks={})=>({status,body:{version:'B24.2',mode:'synthetic-readonly',productionGate:'HOLD',operationalApi:false,identityProvider:'existing-governed-host',message,checks}});
export async function certifyConnectivity({method,env,queryFactory}){
 if(env.VERCEL_ENV!=='preview'||env.FD_CONNECTIVITY_MODE!=='synthetic-readonly')return result(503,'Connectivity probe disabled outside synthetic preview');
 if(method!=='GET')return result(405,'GET only');
 try{
  const uri=new URL(env.FD_NEON_PROBE_URL);
  if(uri.protocol!=='postgresql:'||uri.username!=='foodify_connectivity_probe'||!uri.password||!uri.hostname.endsWith('.neon.tech')||uri.pathname!=='/foodify_synthetic'||uri.searchParams.get('sslmode')!=='verify-full'||uri.port||uri.hash)throw Error('Configuration');
  const query=queryFactory(uri.href);
  const response=await query(sql,[]);
  const row=response?.rows?.length===1?response.rows[0]:null;
  if(!row||row.purpose!=='synthetic-preview'||Number(row.version)!==1||!keys.every(k=>row[k]===true))throw Error('Boundary');
  return result(200,'Connected to isolated Neon PostgreSQL; read-only boundary verified',Object.fromEntries([['synthetic_marker',true],...keys.map(k=>[k,true])]));
 }catch{return result(503,'Connectivity or privilege verification failed')}
}
