WITH expected AS (
 SELECT b.tenant,p.subscriber,b.seq,b.envelope_hash FROM fd245.bus b JOIN fd245.partitions p ON p.tenant=b.tenant
), q AS (
 SELECT count(*) count_batches,round(avg(extract(epoch FROM finished_at-claimed_at)*1000)::numeric,3) mean_batch_ms,
 round(percentile_cont(0.95) WITHIN GROUP(ORDER BY extract(epoch FROM finished_at-claimed_at)*1000)::numeric,3) p95_batch_ms
 FROM fd245.leases WHERE status='applied'
)
SELECT (SELECT count(*) FROM fd244.inbox) upstream_events,
 (SELECT count(*) FROM fd245.bus) published_events,
 (SELECT count(*) FROM fd245.partitions) partitions,
 (SELECT count(*) FROM fd245.workers) worker_principals,
 (SELECT count(*) FROM expected) expected_receipts,
 (SELECT count(*) FROM fd245.receipts) actual_receipts,
 (SELECT count(*) FROM fd245.leases WHERE status='active') outstanding_leases,
 (SELECT count(*) FROM fd245.leases WHERE status='expired') expired_leases,
 (SELECT count(*) FROM fd245.leases WHERE status='failed') failed_leases,
 (SELECT count(*) FROM fd245.leases WHERE status='cancelled') cancelled_leases,
 (SELECT count(*) FROM fd245.control_log) human_control_records,
 (SELECT count(*) FROM fd245.config_proposals WHERE status='approved') approved_configs,
 (SELECT count(*) FROM fd245.partitions WHERE mode<>'running') stopped_partitions,
 NOT EXISTS(SELECT 1 FROM fd244.inbox i FULL JOIN fd245.bus b USING(tenant,seq) WHERE i.seq IS NULL OR b.seq IS NULL OR i.envelope_hash<>b.envelope_hash) bus_matches,
 NOT EXISTS(SELECT 1 FROM expected e FULL JOIN fd245.receipts r USING(tenant,subscriber,seq) WHERE e.seq IS NULL OR r.seq IS NULL OR e.envelope_hash<>r.envelope_hash) receipts_match,
 NOT EXISTS(SELECT 1 FROM fd245.partitions p WHERE p.cursor_seq<>coalesce((SELECT max(seq) FROM fd245.bus b WHERE b.tenant=p.tenant),0)) cursor_match,
 NOT EXISTS(SELECT 1 FROM fd245.receipts r JOIN fd245.leases l ON l.token=r.lease_token WHERE l.status<>'applied' OR r.tenant<>l.tenant OR r.subscriber<>l.subscriber OR r.seq NOT BETWEEN l.first_seq AND l.last_seq) lease_receipts_match,
 (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='fd245' AND c.relkind='r' AND c.relrowsecurity AND c.relforcerowsecurity) forced_rls_tables,
 NOT has_schema_privilege('foodify_connectivity_probe','fd245','USAGE') AND NOT has_schema_privilege('foodify_runtime','fd245','USAGE') existing_runtime_denied,
 NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') gate_hold,
 q.count_batches,q.mean_batch_ms,q.p95_batch_ms
FROM q;
