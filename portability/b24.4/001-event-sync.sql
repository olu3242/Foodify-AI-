-- Apply only to a verified non-default synthetic child of B24.3.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR NOT EXISTS(SELECT 1 FROM fd243.tenants) OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 THEN RAISE EXCEPTION 'Wrong synthetic branch'; END IF;
END $$;
-- unit
CREATE SCHEMA fd244 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd244 FROM PUBLIC;
-- unit
CREATE ROLE fd244_worker_a NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
-- unit
CREATE ROLE fd244_worker_b NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
-- unit
GRANT fd244_worker_a,fd244_worker_b TO foodify_migrator;
-- unit
CREATE TABLE fd244.workers(db_role name PRIMARY KEY,tenant text NOT NULL UNIQUE REFERENCES fd243.tenants(id));
-- unit
INSERT INTO fd244.workers VALUES('fd244_worker_a','synthetic-a'),('fd244_worker_b','synthetic-b');
-- unit
CREATE TABLE fd244.outbox(tenant text NOT NULL,seq bigint NOT NULL,action text NOT NULL CHECK(action IN ('apply','approve_case','deny_case','propose_funding','approve_funding','credit','authorize_redemption','redeem','propose_workflow','checkpoint','approve_workflow','handoff','open_draw','free_entry','simulate_selection')),object_id text NOT NULL,source_hash text NOT NULL CHECK(source_hash~'^[a-f0-9]{64}$'),envelope_hash text NOT NULL CHECK(envelope_hash~'^[a-f0-9]{64}$'),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,seq) REFERENCES fd243.audit(tenant,seq));
-- unit
CREATE TABLE fd244.cursor_state(tenant text PRIMARY KEY REFERENCES fd243.tenants(id),delivered_seq bigint NOT NULL DEFAULT 0 CHECK(delivered_seq>=0));
-- unit
INSERT INTO fd244.cursor_state(tenant) SELECT id FROM fd243.tenants;
-- unit
CREATE TABLE fd244.delivery(tenant text NOT NULL,seq bigint NOT NULL,status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','leased','applied','dead')),attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 3),lease_token uuid,lease_until timestamptz,available_at timestamptz NOT NULL DEFAULT clock_timestamp(),last_error text CHECK(last_error IN ('transient','projection_failure','lease_expired')),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,seq) REFERENCES fd244.outbox(tenant,seq),CHECK((status='leased')=(lease_until IS NOT NULL)),CHECK((status IN ('leased','applied'))=(lease_token IS NOT NULL)));
-- unit
CREATE TABLE fd244.inbox(tenant text NOT NULL,seq bigint NOT NULL,envelope_hash text NOT NULL,processed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,seq) REFERENCES fd244.outbox(tenant,seq));
-- unit
-- Internal synthetic notification intent, never email/SMS/push or a public winner announcement.
CREATE TABLE fd244.notification_intents(tenant text NOT NULL,seq bigint NOT NULL,kind text NOT NULL CHECK(kind IN ('approve_case','deny_case','credit','redeem','handoff','simulate_selection')),channel text NOT NULL DEFAULT 'synthetic-in-app' CHECK(channel='synthetic-in-app'),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,seq) REFERENCES fd244.inbox(tenant,seq));
-- unit
CREATE TABLE fd244.review_log(tenant text NOT NULL,seq bigint NOT NULL,review_number bigint GENERATED ALWAYS AS IDENTITY,reviewer name NOT NULL,reason text NOT NULL CHECK(reason IN ('transient_recovered','projection_reviewed')),reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,review_number),FOREIGN KEY(tenant,seq) REFERENCES fd244.outbox(tenant,seq),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role));
-- unit
-- Staged legacy JSON is strictly bounded and shadow-only; never changes ledger, identity or source tables.
CREATE TABLE fd244.imports(tenant text NOT NULL,id text NOT NULL,proposer name NOT NULL,payload jsonb NOT NULL,source_hash text NOT NULL,status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','denied')),reviewer name,PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),CHECK((status='pending')=(reviewer IS NULL)),CHECK(reviewer IS DISTINCT FROM proposer),UNIQUE(tenant,source_hash));
-- unit
CREATE TABLE fd244.legacy_shadow(tenant text NOT NULL,id text NOT NULL,legacy_id text NOT NULL,revision integer NOT NULL CHECK(revision>=0),state text NOT NULL CHECK(state IN ('proposed','checkpointed')),source_hash text NOT NULL,PRIMARY KEY(tenant,id),UNIQUE(tenant,legacy_id),FOREIGN KEY(tenant,id) REFERENCES fd244.imports(tenant,id));
-- unit
CREATE FUNCTION fd244.digest(t text,n bigint,a text,o text,h text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$ SELECT encode(sha256(convert_to(jsonb_build_array('fd244.v1',t,n,a,o,h)::text,'UTF8')),'hex') $$;
-- unit
CREATE FUNCTION fd244.capture() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
BEGIN
 INSERT INTO fd244.outbox VALUES(NEW.tenant,NEW.seq,NEW.action,NEW.object_id,NEW.hash,fd244.digest(NEW.tenant,NEW.seq,NEW.action,NEW.object_id,NEW.hash));
 INSERT INTO fd244.delivery(tenant,seq) VALUES(NEW.tenant,NEW.seq);
 RETURN NEW;
END $$;
-- unit
-- Hold writers while backfill and trigger are installed in one transaction.
LOCK TABLE fd243.audit IN SHARE ROW EXCLUSIVE MODE;
-- unit
INSERT INTO fd244.outbox SELECT tenant,seq,action,object_id,hash,fd244.digest(tenant,seq,action,object_id,hash) FROM fd243.audit ORDER BY tenant,seq;
-- unit
INSERT INTO fd244.delivery(tenant,seq) SELECT tenant,seq FROM fd244.outbox;
-- unit
CREATE TRIGGER fd244_transactional_outbox AFTER INSERT ON fd243.audit FOR EACH ROW EXECUTE FUNCTION fd244.capture();
-- unit
CREATE FUNCTION fd244.worker_tenant() RETURNS text LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path=pg_catalog,fd244 AS $$
DECLARE t text;r name;
BEGIN
 r:=CASE WHEN current_setting('role')='none' THEN session_user::name ELSE current_setting('role')::name END;
 SELECT tenant INTO t FROM fd244.workers WHERE db_role=r;
 IF NOT FOUND THEN RAISE EXCEPTION 'Worker denied' USING ERRCODE='42501'; END IF;
 RETURN t;
END $$;
-- unit
-- A cursor lock serializes delivery strictly in sequence per tenant, not across tenants.
CREATE FUNCTION fd244.claim(lease_seconds integer DEFAULT 30) RETURNS TABLE(seq bigint,action text,object_id text,envelope_hash text,lease_token uuid,attempt integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE t text;n bigint;d fd244.delivery; e fd244.outbox; token uuid; now_at timestamptz;
BEGIN
 t:=fd244.worker_tenant();
 IF lease_seconds IS NULL OR lease_seconds NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Lease bounds'; END IF;
 SELECT c.delivered_seq+1 INTO n FROM fd244.cursor_state c WHERE c.tenant=t FOR UPDATE;
 SELECT * INTO d FROM fd244.delivery v WHERE v.tenant=t AND v.seq=n FOR UPDATE;
 IF NOT FOUND OR d.status IN ('applied','dead') THEN RETURN; END IF;
 now_at:=clock_timestamp();
 IF d.status='leased' AND d.lease_until>now_at THEN RETURN; END IF;
 IF d.status='pending' AND d.available_at>now_at THEN RETURN; END IF;
 IF d.attempts>=3 THEN UPDATE fd244.delivery v SET status='dead',lease_token=NULL,lease_until=NULL,last_error='lease_expired' WHERE v.tenant=t AND v.seq=n;RETURN;END IF;
 token:=gen_random_uuid();
 UPDATE fd244.delivery v SET status='leased',attempts=d.attempts+1,lease_token=token,lease_until=now_at+make_interval(secs=>lease_seconds) WHERE v.tenant=t AND v.seq=n;
 SELECT * INTO e FROM fd244.outbox o WHERE o.tenant=t AND o.seq=n;
 RETURN QUERY SELECT n,e.action,e.object_id,e.envelope_hash,token,d.attempts+1;
END $$;
-- unit
CREATE FUNCTION fd244.complete(n bigint,token uuid,proof text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE t text;c bigint;d fd244.delivery;e fd244.outbox;
BEGIN
 t:=fd244.worker_tenant();
 SELECT delivered_seq INTO c FROM fd244.cursor_state WHERE tenant=t FOR UPDATE;
 SELECT * INTO d FROM fd244.delivery WHERE tenant=t AND seq=n FOR UPDATE;
 IF NOT FOUND OR token IS NULL OR d.lease_token IS DISTINCT FROM token THEN RAISE EXCEPTION 'Invalid lease' USING ERRCODE='42501'; END IF;
 SELECT * INTO e FROM fd244.outbox WHERE tenant=t AND seq=n;
 IF proof IS DISTINCT FROM e.envelope_hash OR e.envelope_hash<>fd244.digest(t,n,e.action,e.object_id,e.source_hash) THEN RAISE EXCEPTION 'Integrity mismatch'; END IF;
 IF d.status='applied' THEN RETURN 'replay'; END IF;
 IF d.status<>'leased' OR d.lease_until<=clock_timestamp() OR n<>c+1 THEN RAISE EXCEPTION 'Expired or out-of-order lease' USING ERRCODE='42501'; END IF;
 INSERT INTO fd244.inbox(tenant,seq,envelope_hash) VALUES(t,n,e.envelope_hash);
 IF e.action IN ('approve_case','deny_case','credit','redeem','handoff','simulate_selection') THEN
 INSERT INTO fd244.notification_intents(tenant,seq,kind) VALUES(t,n,e.action); END IF;
 UPDATE fd244.delivery SET status='applied',lease_until=NULL,last_error=NULL WHERE tenant=t AND seq=n;
 UPDATE fd244.cursor_state SET delivered_seq=n WHERE tenant=t;
 RETURN 'committed';
END $$;
-- unit
CREATE FUNCTION fd244.fail(n bigint,token uuid,reason text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE t text;c bigint;d fd244.delivery;next_state text;
BEGIN
 t:=fd244.worker_tenant();
 IF reason IS NULL OR reason NOT IN ('transient','projection_failure') THEN RAISE EXCEPTION 'Error code only'; END IF;
 SELECT delivered_seq INTO c FROM fd244.cursor_state WHERE tenant=t FOR UPDATE;
 SELECT * INTO d FROM fd244.delivery WHERE tenant=t AND seq=n FOR UPDATE;
 IF NOT FOUND OR token IS NULL OR d.lease_token IS DISTINCT FROM token OR d.status<>'leased' OR d.lease_until<=clock_timestamp() OR n<>c+1 THEN RAISE EXCEPTION 'Invalid lease' USING ERRCODE='42501'; END IF;
 next_state:=CASE WHEN d.attempts=3 THEN 'dead' ELSE 'pending' END;
 UPDATE fd244.delivery SET status=next_state,lease_token=NULL,lease_until=NULL,available_at=clock_timestamp()+make_interval(secs=>d.attempts),last_error=reason WHERE tenant=t AND seq=n;
 RETURN next_state;
END $$;
-- unit
CREATE FUNCTION fd244.review(n bigint,reason text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE a fd243.actors;c bigint;
BEGIN
 a:=fd243.actor();
 IF a.persona<>'admin' THEN RAISE EXCEPTION 'Human administrator required' USING ERRCODE='42501'; END IF;
 IF reason IS NULL OR reason NOT IN ('transient_recovered','projection_reviewed') THEN RAISE EXCEPTION 'Review reason required'; END IF;
 SELECT delivered_seq INTO c FROM fd244.cursor_state WHERE tenant=a.tenant FOR UPDATE;
 UPDATE fd244.delivery SET status='pending',attempts=0,available_at=clock_timestamp(),last_error=NULL WHERE tenant=a.tenant AND seq=n AND n=c+1 AND status='dead';
 IF NOT FOUND THEN RAISE EXCEPTION 'No quarantined event at checkpoint'; END IF;
 INSERT INTO fd244.review_log(tenant,seq,reviewer,reason) VALUES(a.tenant,n,a.db_role,reason);
 RETURN 'approved_retry';
END $$;
-- unit
CREATE FUNCTION fd244.stage_import(idempotency_id text,payload jsonb) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE a fd243.actors; h text;i fd244.imports;
BEGIN
 a:=fd243.actor();
 IF a.persona<>'institution' THEN RAISE EXCEPTION 'Import proposer denied' USING ERRCODE='42501'; END IF;
 IF idempotency_id IS NULL OR idempotency_id !~ '^synthetic-[a-z0-9-]{1,64}$' OR payload IS NULL OR jsonb_typeof(payload)<>'object' OR octet_length(payload::text)>512
 OR NOT payload ?& ARRAY['schema_version','legacy_id','revision','state']
 OR (payload - ARRAY['schema_version','legacy_id','revision','state'])<>'{}'::jsonb
 OR payload->'schema_version' IS DISTINCT FROM '1'::jsonb
 OR jsonb_typeof(payload->'legacy_id')<>'string' OR payload->>'legacy_id' !~ '^synthetic-[a-z0-9-]{1,64}$'
 OR jsonb_typeof(payload->'revision')<>'number' OR payload->>'revision' !~ '^[0-9]{1,6}$'
 OR jsonb_typeof(payload->'state')<>'string' OR payload->>'state' NOT IN ('proposed','checkpointed')
 THEN RAISE EXCEPTION 'Invalid synthetic envelope'; END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 h:=encode(sha256(convert_to(payload::text,'UTF8')),'hex');
 SELECT * INTO i FROM fd244.imports WHERE tenant=a.tenant AND id=idempotency_id;
 IF FOUND THEN IF i.source_hash=h THEN RETURN 'replay'; END IF;RAISE EXCEPTION 'Import idempotency conflict';END IF;
 INSERT INTO fd244.imports(tenant,id,proposer,payload,source_hash) VALUES(a.tenant,idempotency_id,a.db_role,payload,h);
 RETURN 'staged';
END $$;
-- unit
CREATE FUNCTION fd244.review_import(idempotency_id text,decision text,expected_hash text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
DECLARE a fd243.actors;i fd244.imports;
BEGIN
 a:=fd243.actor();
 IF a.persona<>'admin' THEN RAISE EXCEPTION 'Independent human approval required' USING ERRCODE='42501'; END IF;
 IF decision IS NULL OR decision NOT IN ('approved','denied') THEN RAISE EXCEPTION 'Invalid decision';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO i FROM fd244.imports WHERE tenant=a.tenant AND id=idempotency_id FOR UPDATE;
 IF NOT FOUND OR i.status<>'pending' OR i.proposer=a.db_role OR i.source_hash IS DISTINCT FROM expected_hash OR i.source_hash<>encode(sha256(convert_to(i.payload::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'Import not pending or hash mismatch'; END IF;
 UPDATE fd244.imports SET status=decision,reviewer=a.db_role WHERE tenant=a.tenant AND id=idempotency_id;
 IF decision='approved' THEN INSERT INTO fd244.legacy_shadow VALUES(a.tenant,idempotency_id,i.payload->>'legacy_id',(i.payload->>'revision')::integer,i.payload->>'state',i.source_hash); END IF;
 RETURN decision;
END $$;
-- unit
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['workers','outbox','cursor_state','delivery','inbox','notification_intents','review_log','imports','legacy_shadow'] LOOP
 EXECUTE format('ALTER TABLE fd244.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd244.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd244.%I TO foodify_migrator USING (true) WITH CHECK (true)',t);
 END LOOP;
END $$;
-- unit
-- Worker scope has no direct table writes, no business-function grants, and no cross-tenant reads.
CREATE POLICY worker_delivery_read ON fd244.delivery FOR SELECT TO fd244_worker_a,fd244_worker_b USING(tenant=fd244.worker_tenant());
-- unit
CREATE POLICY worker_cursor_read ON fd244.cursor_state FOR SELECT TO fd244_worker_a,fd244_worker_b USING(tenant=fd244.worker_tenant());
-- unit
CREATE POLICY import_read ON fd244.imports FOR SELECT TO fd243_institution,fd243_admin USING(tenant=fd243.tenant_scope() AND (proposer=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd244 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd244 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd244 TO fd244_worker_a,fd244_worker_b,fd243_admin,fd243_institution;
-- unit
GRANT SELECT ON fd244.delivery,fd244.cursor_state TO fd244_worker_a,fd244_worker_b;
-- unit
GRANT EXECUTE ON FUNCTION fd244.worker_tenant(),fd244.claim(integer),fd244.complete(bigint,uuid,text),fd244.fail(bigint,uuid,text) TO fd244_worker_a,fd244_worker_b;
-- unit
GRANT SELECT ON fd244.imports TO fd243_admin,fd243_institution;
-- unit
GRANT EXECUTE ON FUNCTION fd244.stage_import(text,jsonb) TO fd243_institution;
-- unit
GRANT EXECUTE ON FUNCTION fd244.review(bigint,text),fd244.review_import(text,text,text) TO fd243_admin;
