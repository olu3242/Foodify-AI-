-- Synthetic clone only; no production activation or real service integrations.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 OR EXISTS(SELECT 1 FROM fd247.policy WHERE retry_enabled)
 OR EXISTS(SELECT 1 FROM fd247.tickets WHERE state='pending')
 THEN RAISE EXCEPTION 'Isolated B24.7 fixture required';END IF;
END $$;
-- unit
CREATE SCHEMA fd248 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd248 FROM PUBLIC;
-- unit
CREATE TABLE fd248.observations(tenant text NOT NULL REFERENCES fd243.tenants(id),id bigint GENERATED ALWAYS AS IDENTITY,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),upstream_gap bigint NOT NULL,fanout_gap bigint NOT NULL,expired_leases bigint NOT NULL,stale_workers bigint NOT NULL,stopped_partitions bigint NOT NULL,integrity boolean NOT NULL,objective text NOT NULL CHECK(objective IN ('within_fixture_objective','breach')),PRIMARY KEY(tenant,id));
-- unit
CREATE TABLE fd248.runbooks(tenant text NOT NULL,id text NOT NULL CHECK(id~'^synthetic-[a-z0-9-]{1,60}$'),scenario text NOT NULL CHECK(scenario IN ('worker_failover','upstream_outage','checkpoint_rehearsal')),proposer name NOT NULL,status text NOT NULL CHECK(status IN ('proposed','approved','rejected','verified')),reviewer name,verified_by name,baseline_events bigint NOT NULL,baseline_expired bigint NOT NULL,observation_id bigint,PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,verified_by) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,observation_id) REFERENCES fd248.observations(tenant,id),CHECK(reviewer IS DISTINCT FROM proposer),CHECK((status='proposed')=(reviewer IS NULL)),CHECK((status='verified')=(verified_by IS NOT NULL AND observation_id IS NOT NULL)));
-- unit
CREATE TABLE fd248.runbook_audit(tenant text NOT NULL,id bigint GENERATED ALWAYS AS IDENTITY,runbook_id text NOT NULL,actor name NOT NULL,action text NOT NULL CHECK(action IN ('propose','approve','reject','verify')),at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,runbook_id) REFERENCES fd248.runbooks(tenant,id),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd248.restore_evidence(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),manifest_digest text NOT NULL CHECK(manifest_digest~'^[a-f0-9]{64}$'),tables_checked int NOT NULL CHECK(tables_checked>0),rows_checked bigint NOT NULL CHECK(rows_checked>0),kind text NOT NULL CHECK(kind='logical_data_rehearsal'),production_gate text NOT NULL CHECK(production_gate='HOLD'));
-- unit
CREATE FUNCTION fd248.observe() RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd248 AS $$
DECLARE t text;sid bigint;s fd246.scans;u bigint;r bigint;BEGIN
 t:=fd246.monitor_tenant();PERFORM 1 FROM fd243.tenants WHERE id=t AND gate='HOLD' FOR UPDATE;
 sid:=fd246.scan();SELECT * INTO s FROM fd246.scans WHERE tenant=t AND id=sid;
 SELECT count(*) INTO u FROM fd244.outbox o LEFT JOIN fd244.inbox i USING(tenant,seq) WHERE o.tenant=t AND i.seq IS NULL;
 INSERT INTO fd248.observations(tenant,upstream_gap,fanout_gap,expired_leases,stale_workers,stopped_partitions,integrity,objective) VALUES(t,u,s.backlog,s.expired_active_leases,s.stale_workers,s.stopped_partitions,s.integrity_ok,CASE WHEN u=0 AND s.backlog=0 AND s.expired_active_leases=0 AND s.stale_workers=0 AND s.stopped_partitions=0 AND s.integrity_ok THEN 'within_fixture_objective' ELSE 'breach' END) RETURNING id INTO r;RETURN r;
END $$;
-- unit
CREATE FUNCTION fd248.propose(run_id text,scenario_code text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd248 AS $$
DECLARE a fd243.actors;BEGIN
 a:=fd243.actor();IF a.persona<>'ai' THEN RAISE EXCEPTION 'AI operations proposer required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 IF (SELECT count(*) FROM fd248.runbooks WHERE tenant=a.tenant AND status IN ('proposed','approved'))>=10 THEN RAISE EXCEPTION 'Bounded runbook queue';END IF;
 INSERT INTO fd248.runbooks(tenant,id,scenario,proposer,status,baseline_events,baseline_expired) VALUES(a.tenant,run_id,scenario_code,a.db_role,'proposed',(SELECT count(*) FROM fd245.bus WHERE tenant=a.tenant),(SELECT count(*) FROM fd245.leases WHERE tenant=a.tenant AND status='expired'));
 INSERT INTO fd248.runbook_audit(tenant,runbook_id,actor,action) VALUES(a.tenant,run_id,a.db_role,'propose');RETURN 'proposed';
END $$;
-- unit
CREATE FUNCTION fd248.review(run_id text,decision text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd248 AS $$
DECLARE a fd243.actors;r fd248.runbooks;o fd248.observations;BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Human administrator required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO r FROM fd248.runbooks WHERE tenant=a.tenant AND id=run_id FOR UPDATE;
 IF NOT FOUND OR r.proposer=a.db_role THEN RAISE EXCEPTION 'Runbook denied' USING ERRCODE='42501';END IF;
 IF decision IN ('approve','reject') AND r.status='proposed' THEN
 UPDATE fd248.runbooks SET status=CASE WHEN decision='approve' THEN 'approved' ELSE 'rejected' END,reviewer=a.db_role WHERE tenant=a.tenant AND id=run_id;
 ELSIF decision='verify' AND r.status='approved' THEN
 PERFORM 1 FROM fd244.cursor_state WHERE tenant=a.tenant FOR UPDATE;
 PERFORM 1 FROM fd245.partitions WHERE tenant=a.tenant ORDER BY subscriber FOR UPDATE;
 SELECT * INTO o FROM fd248.observations WHERE tenant=a.tenant ORDER BY id DESC LIMIT 1;
 IF NOT FOUND OR o.objective<>'within_fixture_objective' OR o.observed_at<=clock_timestamp()-interval '120 seconds'
 OR EXISTS(SELECT 1 FROM fd246.incidents WHERE tenant=a.tenant AND state<>'resolved')
 OR EXISTS(SELECT 1 FROM fd247.tickets WHERE tenant=a.tenant AND state='pending')
 OR EXISTS(SELECT 1 FROM fd247.policy WHERE tenant=a.tenant AND retry_enabled)
 OR EXISTS(SELECT 1 FROM fd244.outbox x LEFT JOIN fd244.inbox y USING(tenant,seq) WHERE x.tenant=a.tenant AND y.seq IS NULL)
 OR EXISTS(SELECT 1 FROM fd245.partitions p WHERE p.tenant=a.tenant AND (p.mode<>'running' OR p.cursor_seq<>(SELECT count(*) FROM fd245.bus WHERE tenant=a.tenant)))
 OR EXISTS(SELECT 1 FROM fd245.leases WHERE tenant=a.tenant AND status='active')
 THEN RAISE EXCEPTION 'Current assurance incomplete';END IF;
 IF r.scenario='worker_failover' AND ((SELECT count(*) FROM fd245.leases WHERE tenant=a.tenant AND status='expired')<=r.baseline_expired OR (SELECT count(*) FROM fd245.bus WHERE tenant=a.tenant)<=r.baseline_events OR NOT EXISTS(SELECT 1 FROM fd245.leases e JOIN fd245.leases v ON e.tenant=v.tenant AND e.subscriber=v.subscriber AND e.first_seq=v.first_seq AND e.worker<>v.worker WHERE e.tenant=a.tenant AND e.status='expired' AND v.status='applied' AND e.first_seq>r.baseline_events)) THEN RAISE EXCEPTION 'Distinct worker failover evidence missing';END IF;
 IF r.scenario='upstream_outage' AND NOT EXISTS(SELECT 1 FROM fd248.observations x WHERE x.tenant=a.tenant AND x.upstream_gap>0 AND x.observed_at>(SELECT max(at) FROM fd248.runbook_audit WHERE tenant=a.tenant AND runbook_id=run_id AND action='approve')) THEN RAISE EXCEPTION 'No scoped upstream breach observed';END IF;
 IF r.scenario='checkpoint_rehearsal' THEN RAISE EXCEPTION 'Checkpoint verification remains separate from tenant review';END IF;
 UPDATE fd248.runbooks SET status='verified',verified_by=a.db_role,observation_id=o.id WHERE tenant=a.tenant AND id=run_id;
 ELSE RAISE EXCEPTION 'Invalid runbook transition';END IF;
 INSERT INTO fd248.runbook_audit(tenant,runbook_id,actor,action) VALUES(a.tenant,run_id,a.db_role,decision);RETURN decision;
END $$;
-- unit
-- Read-only aggregate for restricted scheduled monitoring; no business row payloads.
CREATE FUNCTION fd248.health_snapshot() RETURNS TABLE(observed_at timestamptz,events bigint,receipts bigint,upstream_gap bigint,active_leases bigint,open_incidents bigint,pending_tickets bigint,retry_enabled bigint,stopped_partitions bigint,stale_workers bigint,production_gate text) LANGUAGE sql SECURITY DEFINER STABLE SET search_path=pg_catalog,fd248 AS $$
 SELECT clock_timestamp(),(SELECT count(*) FROM fd245.bus),(SELECT count(*) FROM fd245.receipts),(SELECT count(*) FROM fd244.outbox o LEFT JOIN fd244.inbox i USING(tenant,seq) WHERE i.seq IS NULL),(SELECT count(*) FROM fd245.leases WHERE status='active'),(SELECT count(*) FROM fd246.incidents WHERE state<>'resolved'),(SELECT count(*) FROM fd247.tickets WHERE state='pending'),(SELECT count(*) FROM fd247.policy WHERE retry_enabled),(SELECT count(*) FROM fd245.partitions WHERE mode<>'running'),(SELECT count(*) FROM fd245.workers WHERE heartbeat_at IS NULL OR heartbeat_at<=clock_timestamp()-interval '120 seconds'),CASE WHEN NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') THEN 'HOLD' ELSE 'VIOLATION' END;
$$;
-- unit
-- Data-only logical export of all certified synthetic domain/control tables.
-- No platform IAM, sessions, connection strings, roles or production data.
CREATE FUNCTION fd248.export_snapshot() RETURNS TABLE(table_name text,row_count bigint,table_digest text,payload jsonb) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd248 AS $$
DECLARE v record;j jsonb;BEGIN
 IF current_setting('role') NOT IN ('none','foodify_migrator') OR session_user<>'foodify_migrator' THEN RAISE EXCEPTION 'Migrator only' USING ERRCODE='42501';END IF;
 FOR v IN SELECT n.nspname,c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE c.relkind='r' AND n.nspname IN ('fd243','fd244','fd245','fd246','fd247') ORDER BY n.nspname,c.relname LOOP
 EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM %I.%I t',v.nspname,v.relname) INTO j;
 table_name:=v.nspname||'.'||v.relname;row_count:=jsonb_array_length(j);table_digest:=encode(sha256(convert_to(j::text,'UTF8')),'hex');payload:=j;RETURN NEXT;
 END LOOP;
END $$;
-- unit
CREATE FUNCTION fd248.verify_restore(expected jsonb,restored jsonb) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd248 AS $$
DECLARE n bigint;cnt int;rec bigint;digest text;BEGIN
 IF current_setting('role') NOT IN ('none','foodify_migrator') OR session_user<>'foodify_migrator' THEN RAISE EXCEPTION 'Migrator only' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(expected)<>'array' OR jsonb_typeof(restored)<>'array' OR jsonb_array_length(expected)=0 OR jsonb_array_length(expected)<>jsonb_array_length(restored) THEN RAISE EXCEPTION 'Invalid restore bundle';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(expected) x WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(restored) y WHERE x->>'table_name'=y->>'table_name' AND x->>'row_count'=jsonb_array_length(y->'payload')::text AND x->>'table_digest'=encode(sha256(convert_to((y->'payload')::text,'UTF8')),'hex'))) THEN RAISE EXCEPTION 'Restore digest mismatch';END IF;
 IF EXISTS(SELECT 1 FROM fd248.export_snapshot() v WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(expected) x WHERE x->>'table_name'=v.table_name AND x->>'table_digest'=v.table_digest AND x->>'row_count'=v.row_count::text)) OR jsonb_array_length(expected)<>(SELECT count(*) FROM fd248.export_snapshot()) THEN RAISE EXCEPTION 'Manifest not current';END IF;
 SELECT count(*)::int,sum((x->>'row_count')::bigint) INTO cnt,n FROM jsonb_array_elements(expected) x;
 digest:=encode(sha256(convert_to(expected::text,'UTF8')),'hex');
 INSERT INTO fd248.restore_evidence(manifest_digest,tables_checked,rows_checked,kind,production_gate) VALUES(digest,cnt,n,'logical_data_rehearsal','HOLD') RETURNING id INTO rec;RETURN rec;
END $$;
-- unit
DO $$ DECLARE t text;BEGIN
 FOREACH t IN ARRAY ARRAY['observations','runbooks','runbook_audit','restore_evidence'] LOOP
 EXECUTE format('ALTER TABLE fd248.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd248.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd248.%I TO foodify_migrator USING(true) WITH CHECK(true)',t);
 END LOOP;
END $$;
-- unit
CREATE ROLE fd248_health_reader NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
-- unit
GRANT fd248_health_reader TO foodify_migrator;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd248 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd248 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd248 TO fd243_ai,fd243_admin,fd246_admin_b,fd246_monitor_a,fd246_monitor_b,fd248_health_reader;
-- unit
GRANT EXECUTE ON FUNCTION fd248.propose(text,text) TO fd243_ai;
-- unit
GRANT EXECUTE ON FUNCTION fd248.review(text,text) TO fd243_admin,fd246_admin_b;
-- unit
GRANT EXECUTE ON FUNCTION fd248.observe() TO fd246_monitor_a,fd246_monitor_b;
-- unit
GRANT EXECUTE ON FUNCTION fd248.health_snapshot() TO fd248_health_reader;
