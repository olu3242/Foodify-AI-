// Not deployed. Inject an already authorized, role-bound SQL client; never accept a caller-supplied URL.
const roles = Object.freeze({fd244_worker_a:'synthetic-a',fd244_worker_b:'synthetic-b'});
const actions = new Set(['apply','approve_case','deny_case','propose_funding','approve_funding','credit','authorize_redemption','redeem','propose_workflow','checkpoint','approve_workflow','handoff','open_draw','free_entry','simulate_selection']);
const hash = /^[a-f0-9]{64}$/;
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const decimal = /^[1-9][0-9]{0,18}$/;
export async function pumpOne(client, {mode, releaseGate, expectedTenant} = {}) {
 if (mode !== 'synthetic-event-sync' || releaseGate !== 'HOLD' || !Object.values(roles).includes(expectedTenant)) return {status:'blocked',productionGate:'HOLD'};
 try {
  const view = await client.query('SELECT current_database() AS db,current_user::text AS role,fd244.worker_tenant() AS tenant',[]);
  const identity = view?.rows?.[0];
  if (identity?.db !== 'foodify_synthetic' || roles[identity.role] !== expectedTenant || identity.tenant !== expectedTenant) return {status:'blocked',productionGate:'HOLD'};
  const result = await client.query('SELECT * FROM fd244.claim($1)',[30]);
  if (!Array.isArray(result?.rows) || result.rows.length > 1) return {status:'retry',productionGate:'HOLD'};
  if (!result.rows.length) return {status:'idle',productionGate:'HOLD'};
  const event = result.rows[0], seq = String(event.seq);
  if (!decimal.test(seq) || BigInt(seq)>9223372036854775807n || !uuid.test(event.lease_token) || !hash.test(event.envelope_hash) || !actions.has(event.action) || !Number.isInteger(event.attempt) || event.attempt<1 || event.attempt>3) return {status:'retry',productionGate:'HOLD'};
  // The database atomically projects and acknowledges. No external network call or notifications are sent.
  const ack = await client.query('SELECT fd244.complete($1::bigint,$2::uuid,$3::text) AS outcome',[seq,event.lease_token,event.envelope_hash]);
  const outcome=ack?.rows?.[0]?.outcome;
  return {status:outcome==='committed'||outcome==='replay'?outcome:'retry',productionGate:'HOLD'};
 } catch {
  // Ambiguous commit: never auto-ack or force a retry. Expiry and fenced idempotent replay handle it.
  return {status:'retry',productionGate:'HOLD'};
 }
}
