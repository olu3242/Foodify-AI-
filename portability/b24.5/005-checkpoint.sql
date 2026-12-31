WITH m AS (SELECT jsonb_build_object(
 'bus',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,seq) FROM fd245.bus x),
 'partitions',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,subscriber) FROM fd245.partitions x),
 'workers',(SELECT jsonb_agg(to_jsonb(x) ORDER BY db_role) FROM fd245.workers x),
 'leases',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,subscriber,token) FROM fd245.leases x),
 'receipts',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,subscriber,seq) FROM fd245.receipts x),
 'config',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,subscriber,id) FROM fd245.config_proposals x),
 'controls',(SELECT jsonb_agg(to_jsonb(x) ORDER BY tenant,seq) FROM fd245.control_log x)
 ) state)
SELECT encode(sha256(convert_to(state::text,'UTF8')),'hex') manifest_sha256,pg_current_wal_lsn()::text checkpoint_lsn,clock_timestamp()::text observed_at FROM m;
