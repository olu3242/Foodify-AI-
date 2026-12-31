-- Branch-only observability extension; no production credentials.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 OR EXISTS(SELECT 1 FROM fd245.partitions WHERE mode<>'running')
 THEN RAISE EXCEPTION 'Invalid synthetic prerequisite';END IF;
END $$;
-- unit
CREATE SCHEMA fd246 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd246 FROM PUBLIC;
-- unit
DO $$ DECLARE r text;BEGIN
 FOREACH r IN ARRAY ARRAY['fd246_monitor_a','fd246_monitor_b','fd246_admin_b'] LOOP
 EXECUTE format('CREATE ROLE %I NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',r);
 EXECUTE format('GRANT %I TO foodify_migrator',r);
 EXECUTE format('GRANT USAGE ON SCHEMA fd246 TO %I',r);
 END LOOP;
END $$;
-- unit
INSERT INTO fd243.actors(db_role,tenant,persona) VALUES('fd246_admin_b','synthetic-b','admin');
-- unit
CREATE TABLE fd246.monitors(db_role name PRIMARY KEY,tenant text NOT NULL UNIQUE REFERENCES fd243.tenants(id));
-- unit
INSERT INTO fd246.monitors VALUES('fd246_monitor_a','synthetic-a'),('fd246_monitor_b','synthetic-b');
-- unit
CREATE TABLE fd246.scans(tenant text NOT NULL REFERENCES fd243.tenants(id),id bigint GENERATED ALWAYS AS IDENTITY,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),source_events bigint NOT NULL,receipts bigint NOT NULL,backlog bigint NOT NULL CHECK(backlog>=0),stale_workers bigint NOT NULL,stopped_partitions bigint NOT NULL,expired_active_leases bigint NOT NULL,integrity_ok boolean NOT NULL,findings text[] NOT NULL,PRIMARY KEY(tenant,id));
-- unit
CREATE TABLE fd246.incidents(tenant text NOT NULL,id bigint GENERATED ALWAYS AS IDENTITY,code text NOT NULL CHECK(code IN ('backlog','stale_workers','partition_stopped','expired_lease','integrity')),severity text NOT NULL CHECK(severity IN ('warning','critical')),state text NOT NULL DEFAULT 'open' CHECK(state IN ('open','acknowledged','resolved')),opened_scan bigint NOT NULL,last_seen_scan bigint NOT NULL,ack_by name,resolved_by name,resolved_scan bigint,PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,opened_scan) REFERENCES fd246.scans(tenant,id),FOREIGN KEY(tenant,last_seen_scan) REFERENCES fd246.scans(tenant,id),FOREIGN KEY(tenant,resolved_scan) REFERENCES fd246.scans(tenant,id),FOREIGN KEY(tenant,ack_by) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,resolved_by) REFERENCES fd243.actors(tenant,db_role),CHECK((state='open')=(ack_by IS NULL)),CHECK((state='resolved')=(resolved_by IS NOT NULL AND resolved_scan IS NOT NULL)));
-- unit
CREATE UNIQUE INDEX one_active_finding ON fd246.incidents(tenant,code) WHERE state<>'resolved';
-- unit
CREATE TABLE fd246.incident_history(tenant text NOT NULL,seq bigint GENERATED ALWAYS AS IDENTITY,incident_id bigint NOT NULL,actor name NOT NULL,action text NOT NULL CHECK(action IN ('acknowledge','resolve')),reason text NOT NULL CHECK(reason IN ('triage_review','verification_complete')),at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,incident_id) REFERENCES fd246.incidents(tenant,id),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd246.pilot_reviews(tenant text NOT NULL,id bigint GENERATED ALWAYS AS IDENTITY,scan_id bigint NOT NULL,reviewer name NOT NULL,decision text NOT NULL CHECK(decision IN ('synthetic_review_ready','hold')),production_gate text NOT NULL CHECK(production_gate='HOLD'),reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,scan_id) REFERENCES fd246.scans(tenant,id),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE FUNCTION fd246.monitor_tenant() RETURNS text LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path=pg_catalog,fd246 AS $$
DECLARE t text;r name;BEGIN
 r:=CASE WHEN current_setting('role')='none' THEN session_user::name ELSE current_setting('role')::name END;
 SELECT tenant INTO t FROM fd246.monitors WHERE db_role=r;
 IF NOT FOUND THEN RAISE EXCEPTION 'Monitor denied' USING ERRCODE='42501';END IF;RETURN t;
END $$;
-- unit
-- Infra and financial checks are tenant-scoped. No event payloads or customer records are returned.
CREATE FUNCTION fd246.scan() RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd246 AS $$
DECLARE t text;s bigint;src bigint;rcpt bigint;b bigint;stale bigint;stopped bigint;expired bigint;valid boolean;f text[]:=ARRAY[]::text[];finding_code text;
BEGIN
 t:=fd246.monitor_tenant();PERFORM 1 FROM fd243.tenants WHERE id=t AND gate='HOLD' FOR UPDATE;
 PERFORM 1 FROM fd244.cursor_state WHERE tenant=t FOR UPDATE;
 PERFORM 1 FROM fd245.partitions WHERE tenant=t ORDER BY subscriber FOR UPDATE;
 SELECT count(*) INTO src FROM fd245.bus WHERE tenant=t;
 SELECT count(*) INTO rcpt FROM fd245.receipts WHERE tenant=t;
 SELECT coalesce(sum(greatest(0,src-cursor_seq)),0) INTO b FROM fd245.partitions WHERE tenant=t;
 SELECT count(*) INTO stale FROM fd245.workers WHERE tenant=t AND (heartbeat_at IS NULL OR heartbeat_at<=clock_timestamp()-interval '120 seconds');
 SELECT count(*) INTO stopped FROM fd245.partitions WHERE tenant=t AND mode<>'running';
 SELECT count(*) INTO expired FROM fd245.leases WHERE tenant=t AND status='active' AND expires_at<=clock_timestamp();
 SELECT
 NOT EXISTS(SELECT 1 FROM fd243.cards c WHERE c.tenant=t AND c.balance<>coalesce((SELECT sum(l.amount) FROM fd243.ledger l WHERE l.tenant=t AND l.card=c.id),0))
 AND NOT EXISTS(SELECT 1 FROM fd243.funding g WHERE g.tenant=t AND g.amount-g.remaining<>coalesce((SELECT sum(l.amount) FROM fd243.ledger l WHERE l.tenant=t AND l.funding_id=g.id),0))
 AND NOT EXISTS(SELECT 1 FROM (SELECT *,lag(hash,1,'GENESIS') OVER(ORDER BY seq) prev,row_number() OVER(ORDER BY seq) rn FROM fd243.audit WHERE tenant=t) a WHERE a.previous_hash<>a.prev OR a.seq<>a.rn OR a.hash<>encode(sha256(convert_to(jsonb_build_array(a.tenant,a.seq,a.actor,a.action,a.object_id,a.previous_hash)::text,'UTF8')),'hex'))
 AND NOT EXISTS(SELECT 1 FROM (SELECT * FROM fd244.inbox WHERE tenant=t) i FULL JOIN (SELECT * FROM fd245.bus WHERE tenant=t) v USING(tenant,seq) WHERE i.seq IS NULL OR v.seq IS NULL OR i.envelope_hash<>v.envelope_hash)
 AND NOT EXISTS(SELECT 1 FROM fd245.partitions p WHERE p.tenant=t AND (p.cursor_seq<>coalesce((SELECT max(r.seq) FROM fd245.receipts r WHERE r.tenant=t AND r.subscriber=p.subscriber),0) OR p.cursor_seq<>(SELECT count(*) FROM fd245.receipts r WHERE r.tenant=t AND r.subscriber=p.subscriber)))
 AND NOT EXISTS(SELECT 1 FROM fd245.receipts r JOIN fd245.bus v USING(tenant,seq) WHERE r.tenant=t AND r.envelope_hash<>v.envelope_hash)
 INTO valid;
 IF b>=32 THEN f:=array_append(f,'backlog');END IF;
 IF stale>0 THEN f:=array_append(f,'stale_workers');END IF;
 IF stopped>0 THEN f:=array_append(f,'partition_stopped');END IF;
 IF expired>0 THEN f:=array_append(f,'expired_lease');END IF;
 IF NOT valid THEN f:=array_append(f,'integrity');END IF;
 INSERT INTO fd246.scans(tenant,source_events,receipts,backlog,stale_workers,stopped_partitions,expired_active_leases,integrity_ok,findings) VALUES(t,src,rcpt,b,stale,stopped,expired,valid,f) RETURNING id INTO s;
 FOREACH finding_code IN ARRAY f LOOP
 INSERT INTO fd246.incidents(tenant,code,severity,opened_scan,last_seen_scan) VALUES(t,finding_code,CASE WHEN finding_code IN ('integrity','expired_lease') THEN 'critical' ELSE 'warning' END,s,s)
 ON CONFLICT(tenant,code) WHERE state<>'resolved' DO UPDATE SET last_seen_scan=excluded.last_seen_scan;
 END LOOP;
 RETURN s;
END $$;
-- unit
CREATE FUNCTION fd246.review_incident(incident bigint,command text,reason_code text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd246 AS $$
DECLARE a fd243.actors;i fd246.incidents;s fd246.scans;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO i FROM fd246.incidents WHERE tenant=a.tenant AND id=incident FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Incident unavailable' USING ERRCODE='42501';END IF;
 IF command='acknowledge' AND reason_code='triage_review' AND i.state='open' THEN
 UPDATE fd246.incidents SET state='acknowledged',ack_by=a.db_role WHERE tenant=a.tenant AND id=incident;
 ELSIF command='resolve' AND reason_code='verification_complete' AND i.state='acknowledged' THEN
 SELECT * INTO s FROM fd246.scans WHERE tenant=a.tenant ORDER BY id DESC LIMIT 1;
 IF NOT FOUND OR s.id<=i.last_seen_scan OR s.observed_at<=clock_timestamp()-interval '5 minutes' OR i.code=ANY(s.findings) THEN RAISE EXCEPTION 'Fresh cleared finding required';END IF;
 UPDATE fd246.incidents SET state='resolved',resolved_by=a.db_role,resolved_scan=s.id WHERE tenant=a.tenant AND id=incident;
 ELSE RAISE EXCEPTION 'Invalid incident transition';END IF;
 INSERT INTO fd246.incident_history(tenant,incident_id,actor,action,reason) VALUES(a.tenant,incident,a.db_role,command,reason_code);
 RETURN command;
END $$;
-- unit
CREATE FUNCTION fd246.readiness() RETURNS TABLE(scan_id bigint,observed_at timestamptz,source_events bigint,receipts bigint,backlog bigint,stale_workers bigint,integrity_ok boolean,open_incidents bigint,review_state text,production_gate text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd246 AS $$
DECLARE a fd243.actors;s fd246.scans;n bigint;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501';END IF;
 SELECT * INTO s FROM fd246.scans WHERE tenant=a.tenant ORDER BY id DESC LIMIT 1;
 SELECT count(*) INTO n FROM fd246.incidents WHERE tenant=a.tenant AND state<>'resolved';
 RETURN QUERY SELECT s.id,s.observed_at,s.source_events,s.receipts,s.backlog,s.stale_workers,s.integrity_ok,n,
 CASE WHEN s.id IS NOT NULL AND s.observed_at>clock_timestamp()-interval '5 minutes' AND cardinality(s.findings)=0 AND s.backlog=0 AND s.integrity_ok AND n=0
 AND s.source_events=(SELECT count(*) FROM fd245.bus WHERE tenant=a.tenant)
 AND s.receipts=(SELECT count(*) FROM fd245.receipts WHERE tenant=a.tenant)
 AND NOT EXISTS(SELECT 1 FROM fd245.partitions WHERE tenant=a.tenant AND mode<>'running')
 AND NOT EXISTS(SELECT 1 FROM fd245.workers WHERE tenant=a.tenant AND (heartbeat_at IS NULL OR heartbeat_at<=clock_timestamp()-interval '120 seconds'))
 AND NOT EXISTS(SELECT 1 FROM fd245.leases WHERE tenant=a.tenant AND status='active')
 THEN 'synthetic_review_ready' ELSE 'hold' END,'HOLD'::text;
END $$;
-- unit
CREATE FUNCTION fd246.record_pilot_review(scan bigint,decision text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd246 AS $$
DECLARE a fd243.actors;r record;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 PERFORM 1 FROM fd244.cursor_state WHERE tenant=a.tenant FOR UPDATE;
 PERFORM 1 FROM fd245.partitions WHERE tenant=a.tenant ORDER BY subscriber FOR UPDATE;
 SELECT * INTO r FROM fd246.readiness();
 IF r.scan_id IS DISTINCT FROM scan OR scan IS NULL OR decision IS NULL OR decision NOT IN ('hold','synthetic_review_ready') OR (decision='synthetic_review_ready' AND r.review_state<>'synthetic_review_ready') THEN RAISE EXCEPTION 'Pilot readiness incomplete';END IF;
 INSERT INTO fd246.pilot_reviews(tenant,scan_id,reviewer,decision,production_gate) VALUES(a.tenant,scan,a.db_role,decision,'HOLD');
 RETURN decision;
END $$;
-- unit
CREATE FUNCTION fd246.incident_list() RETURNS TABLE(id bigint,code text,severity text,state text,opened_scan bigint,last_seen_scan bigint) LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path=pg_catalog,fd246 AS $$
DECLARE a fd243.actors;BEGIN a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT i.id,i.code,i.severity,i.state,i.opened_scan,i.last_seen_scan FROM fd246.incidents i WHERE i.tenant=a.tenant ORDER BY i.id DESC LIMIT 100;
END $$;
-- unit
DO $$ DECLARE t text;BEGIN
 FOREACH t IN ARRAY ARRAY['monitors','scans','incidents','incident_history','pilot_reviews'] LOOP
 EXECUTE format('ALTER TABLE fd246.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd246.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd246.%I TO foodify_migrator USING(true) WITH CHECK(true)',t);
 END LOOP;
END $$;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd246 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd246 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd246 TO fd243_admin;
-- unit
GRANT EXECUTE ON FUNCTION fd246.scan() TO fd246_monitor_a,fd246_monitor_b;
-- unit
GRANT EXECUTE ON FUNCTION fd246.review_incident(bigint,text,text),fd246.readiness(),fd246.record_pilot_review(bigint,text),fd246.incident_list() TO fd243_admin,fd246_admin_b;
