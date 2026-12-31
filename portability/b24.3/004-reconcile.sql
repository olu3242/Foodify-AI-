-- Read-only certification checkpoint; run as migration auditor, not app principal.
WITH audit_check AS (
 SELECT *,lag(hash,1,'GENESIS') OVER(PARTITION BY tenant ORDER BY seq) actual_prev,
 row_number() OVER(PARTITION BY tenant ORDER BY seq) actual_seq FROM fd243.audit
), manifest AS (
 SELECT jsonb_build_object(
 'tenants',(SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM fd243.tenants t),
 'actors',(SELECT jsonb_agg(to_jsonb(t) ORDER BY db_role) FROM fd243.actors t),
 'cases',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.cases t),
 'funding',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.funding t),
 'cards',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.cards t),
 'redemptions',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.redemptions t),
 'ledger',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.ledger t),
 'workflow',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.workflow t),
 'draws',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,id) FROM fd243.draws t),
 'entries',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,draw,entrant) FROM fd243.entries t),
 'audit',(SELECT jsonb_agg(to_jsonb(t) ORDER BY tenant,seq) FROM fd243.audit t)) AS state
)
SELECT
 encode(sha256(convert_to(state::text,'UTF8')),'hex') manifest_sha256,
 pg_current_wal_lsn()::text checkpoint_lsn,
 clock_timestamp()::text observed_at,
 (SELECT count(*) FROM fd243.tenants) tenants,
 (SELECT count(*) FROM fd243.actors) principals,
 (SELECT count(*) FROM fd243.cases) cases,
 (SELECT count(*) FROM fd243.cards) cards,
 (SELECT sum(balance) FROM fd243.cards) balance_cents,
 (SELECT count(*) FROM fd243.ledger) ledger_entries,
 (SELECT sum(amount) FROM fd243.ledger) ledger_net_cents,
 (SELECT count(*) FROM fd243.redemptions WHERE status='completed') completed_redemptions,
 (SELECT count(*) FROM fd243.workflow WHERE state='handed_off') handed_off,
 (SELECT count(*) FROM fd243.draws WHERE state='simulated_closed') simulated_draws,
 (SELECT count(*) FROM fd243.audit) audit_events,
 NOT EXISTS(SELECT 1 FROM audit_check WHERE seq<>actual_seq OR previous_hash<>actual_prev OR hash<>encode(sha256(convert_to(jsonb_build_array(tenant,seq,actor,action,object_id,previous_hash)::text,'UTF8')),'hex')) audit_chain_valid,
 NOT EXISTS(SELECT 1 FROM fd243.cards c WHERE c.balance<>coalesce((SELECT sum(l.amount) FROM fd243.ledger l WHERE l.tenant=c.tenant AND l.card=c.id),0)) ledger_reconciled,
 NOT EXISTS(SELECT 1 FROM fd243.funding f WHERE f.amount-f.remaining<>coalesce((SELECT sum(l.amount) FROM fd243.ledger l WHERE l.tenant=f.tenant AND l.funding_id=f.id),0)) funding_reconciled,
 NOT EXISTS(SELECT 1 FROM fd243.redemptions r WHERE (r.status='completed') IS DISTINCT FROM EXISTS(SELECT 1 FROM fd243.ledger l WHERE l.tenant=r.tenant AND l.redemption_id=r.id AND l.amount=-r.amount)) redemptions_reconciled,
 NOT EXISTS(SELECT 1 FROM fd243.redemptions WHERE item_category<>'food') food_only,
 NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') gate_hold,
 (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='fd243' AND c.relkind='r' AND c.relrowsecurity AND c.relforcerowsecurity) forced_rls_tables,
 NOT has_schema_privilege('foodify_connectivity_probe','fd243','USAGE') AND NOT has_schema_privilege('foodify_runtime','fd243','USAGE') existing_runtime_denied
FROM manifest;
