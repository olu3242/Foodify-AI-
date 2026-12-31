-- B24.7 only: isolated synthetic branch, no production connections.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 OR EXISTS(SELECT 1 FROM fd246.incidents WHERE state<>'resolved')
 THEN RAISE EXCEPTION 'Synthetic prerequisites required';END IF;
END $$;
-- unit
CREATE SCHEMA fd247 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd247 FROM PUBLIC;
-- unit
CREATE TABLE fd247.policy(tenant text PRIMARY KEY REFERENCES fd243.tenants(id),version int NOT NULL DEFAULT 1 CHECK(version>0),retry_enabled boolean NOT NULL DEFAULT false,next_due timestamptz NOT NULL DEFAULT clock_timestamp());
-- unit
INSERT INTO fd247.policy(tenant) SELECT id FROM fd243.tenants;
-- unit
CREATE TABLE fd247.policy_history(tenant text NOT NULL,version int NOT NULL,reviewer name NOT NULL,enabled boolean NOT NULL,reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,version),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd247.runs(tenant text NOT NULL,id bigint GENERATED ALWAYS AS IDENTITY,scan_id bigint NOT NULL,policy_version int NOT NULL,scheduled_at timestamptz NOT NULL,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),upstream_gap bigint NOT NULL CHECK(upstream_gap>=0),integrity_ok boolean NOT NULL,disposition text NOT NULL CHECK(disposition IN ('healthy','monitor_only','retry_requested','human_review')),PRIMARY KEY(tenant,id),UNIQUE(tenant,scheduled_at),FOREIGN KEY(tenant,scan_id) REFERENCES fd246.scans(tenant,id));
-- unit
CREATE TABLE fd247.tickets(tenant text NOT NULL,run_id bigint NOT NULL,subscriber text NOT NULL,policy_version int NOT NULL,state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','committed','idle','blocked','quarantined')),worker name,finished_at timestamptz,PRIMARY KEY(tenant,run_id,subscriber),FOREIGN KEY(tenant,run_id) REFERENCES fd247.runs(tenant,id),FOREIGN KEY(tenant,subscriber) REFERENCES fd245.partitions(tenant,subscriber),FOREIGN KEY(tenant,subscriber,worker) REFERENCES fd245.workers(tenant,subscriber,db_role),CHECK((state='pending')=(worker IS NULL AND finished_at IS NULL)));
-- unit
CREATE FUNCTION fd247.authorize_retry(expected int,enabled boolean) RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd247 AS $$
DECLARE a fd243.actors;p fd247.policy;BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Human administrator required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO p FROM fd247.policy WHERE tenant=a.tenant FOR UPDATE;
 IF p.version IS DISTINCT FROM expected OR enabled IS NULL OR enabled=p.retry_enabled THEN RAISE EXCEPTION 'Stale or unchanged retry policy';END IF;
 UPDATE fd247.policy SET version=version+1,retry_enabled=enabled WHERE tenant=a.tenant;
 INSERT INTO fd247.policy_history(tenant,version,reviewer,enabled) VALUES(a.tenant,p.version+1,a.db_role,enabled);RETURN p.version+1;
END $$;
-- unit
CREATE FUNCTION fd247.tick() RETURNS TABLE(run_id bigint,outcome text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd247 AS $$
DECLARE t text;p fd247.policy;s fd246.scans;r bigint;gap bigint;state text;sub record;planned int:=0;stamp timestamptz;sid bigint;
BEGIN
 t:=fd246.monitor_tenant();PERFORM 1 FROM fd243.tenants WHERE id=t AND gate='HOLD' FOR UPDATE;
 SELECT * INTO p FROM fd247.policy WHERE tenant=t FOR UPDATE;stamp:=clock_timestamp();
 IF p.next_due>stamp THEN RETURN QUERY SELECT NULL::bigint,'not_due'::text;RETURN;END IF;
 sid:=fd246.scan();SELECT * INTO s FROM fd246.scans WHERE tenant=t AND id=sid;
 SELECT count(*) INTO gap FROM fd244.outbox o LEFT JOIN fd244.inbox i USING(tenant,seq) WHERE o.tenant=t AND i.seq IS NULL;
 state:=CASE WHEN NOT s.integrity_ok OR gap>0 OR s.stopped_partitions>0 THEN 'human_review' WHEN cardinality(s.findings)=0 AND s.backlog=0 THEN 'healthy' ELSE 'monitor_only' END;
 INSERT INTO fd247.runs(tenant,scan_id,policy_version,scheduled_at,upstream_gap,integrity_ok,disposition) VALUES(t,s.id,p.version,p.next_due,gap,s.integrity_ok,state) RETURNING id INTO r;
 IF p.retry_enabled AND state<>'human_review' THEN
 FOR sub IN SELECT q.subscriber FROM fd245.partitions q WHERE q.tenant=t AND q.mode='running' AND q.cursor_seq<s.source_events AND NOT EXISTS(SELECT 1 FROM fd245.leases l WHERE l.tenant=t AND l.subscriber=q.subscriber AND l.status='active' AND l.expires_at>stamp) LOOP
 INSERT INTO fd247.tickets(tenant,run_id,subscriber,policy_version) VALUES(t,r,sub.subscriber,p.version);planned:=planned+1;
 END LOOP;
 END IF;
 IF planned>0 THEN state:='retry_requested';UPDATE fd247.runs SET disposition=state WHERE tenant=t AND id=r;END IF;
 UPDATE fd247.policy SET next_due=stamp+interval '60 seconds' WHERE tenant=t;
 RETURN QUERY SELECT r,state;
END $$;
-- unit
CREATE FUNCTION fd247.retry(requested_run bigint) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd247 AS $$
DECLARE w fd245.workers;p fd247.policy;j fd247.tickets;r fd247.runs;q fd245.partitions;e record;outcome text;
BEGIN
 w:=fd245.worker();PERFORM 1 FROM fd243.tenants WHERE id=w.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO p FROM fd247.policy WHERE tenant=w.tenant FOR UPDATE;
 PERFORM 1 FROM fd244.cursor_state WHERE tenant=w.tenant FOR UPDATE;
 SELECT * INTO q FROM fd245.partitions WHERE tenant=w.tenant AND subscriber=w.subscriber FOR UPDATE;
 SELECT * INTO j FROM fd247.tickets WHERE tenant=w.tenant AND run_id=requested_run AND subscriber=w.subscriber FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Scoped recovery ticket unavailable' USING ERRCODE='42501';END IF;
 IF j.state<>'pending' THEN RETURN 'replay';END IF;
 SELECT * INTO r FROM fd247.runs WHERE tenant=w.tenant AND id=j.run_id;
 IF NOT p.retry_enabled OR j.policy_version<>p.version OR r.observed_at<=clock_timestamp()-interval '5 minutes' OR q.mode<>'running'
 OR EXISTS(SELECT 1 FROM fd244.outbox o LEFT JOIN fd244.inbox i USING(tenant,seq) WHERE o.tenant=w.tenant AND i.seq IS NULL)
 OR EXISTS(SELECT 1 FROM fd245.leases l WHERE l.tenant=w.tenant AND l.subscriber=w.subscriber AND l.status='active' AND l.expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM fd246.scans s WHERE s.tenant=w.tenant AND s.id>=r.scan_id AND NOT s.integrity_ok)
 THEN outcome:='blocked';
 ELSE
 SELECT * INTO e FROM fd245.claim();
 IF FOUND THEN IF fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Retry acknowledgement invariant';END IF;outcome:='committed';
 ELSE SELECT CASE WHEN mode='quarantined' THEN 'quarantined' ELSE 'idle' END INTO outcome FROM fd245.partitions WHERE tenant=w.tenant AND subscriber=w.subscriber;END IF;
 END IF;
 UPDATE fd247.tickets SET state=outcome,worker=w.db_role,finished_at=clock_timestamp() WHERE tenant=w.tenant AND run_id=requested_run AND subscriber=w.subscriber;
 RETURN outcome;
END $$;
-- unit
CREATE FUNCTION fd247.pilot_gate() RETURNS TABLE(review_state text,production_gate text,upstream_gap bigint,last_tick timestamptz,recovery_pending bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd247 AS $$
DECLARE a fd243.actors;x record;r fd247.runs;gap bigint;n bigint;BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501';END IF;
 SELECT * INTO x FROM fd246.readiness();SELECT * INTO r FROM fd247.runs WHERE tenant=a.tenant ORDER BY id DESC LIMIT 1;
 SELECT count(*) INTO gap FROM fd244.outbox o LEFT JOIN fd244.inbox i USING(tenant,seq) WHERE o.tenant=a.tenant AND i.seq IS NULL;
 SELECT count(*) INTO n FROM fd247.tickets WHERE tenant=a.tenant AND state='pending';
 RETURN QUERY SELECT CASE WHEN x.review_state='synthetic_review_ready' AND gap=0 AND n=0 AND r.observed_at>clock_timestamp()-interval '120 seconds' AND r.disposition='healthy' AND EXISTS(SELECT 1 FROM fd246.pilot_reviews pr WHERE pr.tenant=a.tenant AND pr.scan_id=x.scan_id AND pr.decision='synthetic_review_ready') THEN 'synthetic_review_ready' ELSE 'hold' END,'HOLD'::text,gap,r.observed_at,n;
END $$;
-- unit
DO $$ DECLARE t text;BEGIN
 FOREACH t IN ARRAY ARRAY['policy','policy_history','runs','tickets'] LOOP
 EXECUTE format('ALTER TABLE fd247.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd247.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd247.%I TO foodify_migrator USING(true) WITH CHECK(true)',t);
 END LOOP;
END $$;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd247 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd247 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd247 TO fd243_admin,fd246_admin_b,fd246_monitor_a,fd246_monitor_b,fd245_a_ops1,fd245_a_ops2,fd245_a_assure,fd245_b_ops,fd245_b_assure;
-- unit
GRANT EXECUTE ON FUNCTION fd247.authorize_retry(int,boolean),fd247.pilot_gate() TO fd243_admin,fd246_admin_b;
-- unit
GRANT EXECUTE ON FUNCTION fd247.tick() TO fd246_monitor_a,fd246_monitor_b;
-- unit
GRANT EXECUTE ON FUNCTION fd247.retry(bigint) TO fd245_a_ops1,fd245_a_ops2,fd245_a_assure,fd245_b_ops,fd245_b_assure;
