-- Branch-only extension of a certified B24.4 synthetic database.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 OR EXISTS(SELECT 1 FROM fd244.delivery WHERE status<>'applied')
 THEN RAISE EXCEPTION 'Invalid synthetic prerequisite'; END IF;
END $$;
-- unit
CREATE SCHEMA fd245 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd245 FROM PUBLIC;
-- unit
DO $$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['fd245_a_ops1','fd245_a_ops2','fd245_a_assure','fd245_b_ops','fd245_b_assure'] LOOP
 EXECUTE format('CREATE ROLE %I NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',r);
 EXECUTE format('GRANT %I TO foodify_migrator',r);END LOOP;
END $$;
-- unit
CREATE TABLE fd245.bus(tenant text NOT NULL,seq bigint NOT NULL,kind text NOT NULL,envelope_hash text NOT NULL CHECK(envelope_hash~'^[0-9a-f]{64}$'),published_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,seq) REFERENCES fd244.inbox(tenant,seq));
-- unit
CREATE TABLE fd245.partitions(tenant text NOT NULL REFERENCES fd243.tenants(id),subscriber text NOT NULL CHECK(subscriber IN ('operations','assurance')),cursor_seq bigint NOT NULL DEFAULT 0 CHECK(cursor_seq>=0),mode text NOT NULL DEFAULT 'running' CHECK(mode IN ('running','paused','quarantined')),failures integer NOT NULL DEFAULT 0 CHECK(failures BETWEEN 0 AND 3),config_version integer NOT NULL DEFAULT 1 CHECK(config_version>0),batch_size integer NOT NULL DEFAULT 8 CHECK(batch_size BETWEEN 1 AND 32),lease_seconds integer NOT NULL DEFAULT 30 CHECK(lease_seconds BETWEEN 2 AND 120),PRIMARY KEY(tenant,subscriber));
-- unit
INSERT INTO fd245.partitions(tenant,subscriber) SELECT id,s FROM fd243.tenants CROSS JOIN (VALUES ('operations'),('assurance')) v(s);
-- unit
CREATE TABLE fd245.workers(db_role name PRIMARY KEY,tenant text NOT NULL,subscriber text NOT NULL,heartbeat_at timestamptz,last_outcome text CHECK(last_outcome IN ('idle','claimed','applied','failed','blocked','expired')),FOREIGN KEY(tenant,subscriber) REFERENCES fd245.partitions(tenant,subscriber),UNIQUE(tenant,subscriber,db_role));
-- unit
INSERT INTO fd245.workers(db_role,tenant,subscriber) VALUES ('fd245_a_ops1','synthetic-a','operations'),('fd245_a_ops2','synthetic-a','operations'),('fd245_a_assure','synthetic-a','assurance'),('fd245_b_ops','synthetic-b','operations'),('fd245_b_assure','synthetic-b','assurance');
-- unit
CREATE TABLE fd245.leases(tenant text NOT NULL,subscriber text NOT NULL,token uuid PRIMARY KEY,worker name NOT NULL,first_seq bigint NOT NULL,last_seq bigint NOT NULL CHECK(last_seq>=first_seq),batch_hash text NOT NULL CHECK(batch_hash~'^[0-9a-f]{64}$'),claimed_at timestamptz NOT NULL,expires_at timestamptz NOT NULL CHECK(expires_at>claimed_at),finished_at timestamptz,status text NOT NULL CHECK(status IN ('active','applied','failed','expired','cancelled')),FOREIGN KEY(tenant,subscriber,worker) REFERENCES fd245.workers(tenant,subscriber,db_role),CHECK((status='active')=(finished_at IS NULL)));
-- unit
CREATE UNIQUE INDEX one_active_partition_lease ON fd245.leases(tenant,subscriber) WHERE status='active';
-- unit
CREATE TABLE fd245.receipts(tenant text NOT NULL,subscriber text NOT NULL,seq bigint NOT NULL,envelope_hash text NOT NULL,lease_token uuid NOT NULL REFERENCES fd245.leases(token),processed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,subscriber,seq),FOREIGN KEY(tenant,subscriber) REFERENCES fd245.partitions(tenant,subscriber),FOREIGN KEY(tenant,seq) REFERENCES fd245.bus(tenant,seq));
-- unit
CREATE TABLE fd245.config_proposals(tenant text NOT NULL,subscriber text NOT NULL,id text NOT NULL,proposer name NOT NULL,expected_version int NOT NULL,batch_size int NOT NULL CHECK(batch_size BETWEEN 1 AND 32),lease_seconds int NOT NULL CHECK(lease_seconds BETWEEN 2 AND 120),status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','denied')),reviewer name,PRIMARY KEY(tenant,subscriber,id),FOREIGN KEY(tenant,subscriber) REFERENCES fd245.partitions(tenant,subscriber),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),CHECK((status='pending')=(reviewer IS NULL)),CHECK(reviewer IS DISTINCT FROM proposer));
-- unit
CREATE TABLE fd245.control_log(tenant text NOT NULL,subscriber text NOT NULL,seq bigint GENERATED ALWAYS AS IDENTITY,actor name NOT NULL,action text NOT NULL CHECK(action IN ('pause','resume','approve_config','deny_config')),reason text NOT NULL CHECK(reason IN ('incident_containment','human_review','configuration_review')),occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,subscriber) REFERENCES fd245.partitions(tenant,subscriber),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE FUNCTION fd245.publish() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
BEGIN
 INSERT INTO fd245.bus(tenant,seq,kind,envelope_hash) SELECT o.tenant,o.seq,o.action,o.envelope_hash FROM fd244.outbox o WHERE o.tenant=NEW.tenant AND o.seq=NEW.seq AND o.envelope_hash=NEW.envelope_hash;
 IF NOT FOUND THEN RAISE EXCEPTION 'Source integrity mismatch'; END IF;
 RETURN NEW;
END $$;
-- unit
LOCK TABLE fd244.inbox IN SHARE ROW EXCLUSIVE MODE;
-- unit
INSERT INTO fd245.bus(tenant,seq,kind,envelope_hash) SELECT o.tenant,o.seq,o.action,o.envelope_hash FROM fd244.outbox o JOIN fd244.inbox i USING(tenant,seq) WHERE i.envelope_hash=o.envelope_hash ORDER BY o.tenant,o.seq;
-- unit
CREATE TRIGGER fd245_publish_bus AFTER INSERT ON fd244.inbox FOR EACH ROW EXECUTE FUNCTION fd245.publish();
-- unit
CREATE FUNCTION fd245.worker() RETURNS fd245.workers LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path=pg_catalog,fd245 AS $$
DECLARE w fd245.workers;r name;
BEGIN
 r:=CASE WHEN current_setting('role')='none' THEN session_user::name ELSE current_setting('role')::name END;
 SELECT * INTO w FROM fd245.workers WHERE db_role=r;
 IF NOT FOUND THEN RAISE EXCEPTION 'Worker denied' USING ERRCODE='42501';END IF;RETURN w;
END $$;
-- unit
CREATE FUNCTION fd245.claim() RETURNS TABLE(token uuid,first_seq bigint,last_seq bigint,batch_hash text,event_count integer) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE w fd245.workers;p fd245.partitions;l fd245.leases; f bigint; z bigint;h text;n int;new_token uuid;now_at timestamptz;
BEGIN
 w:=fd245.worker();
 SELECT * INTO p FROM fd245.partitions q WHERE q.tenant=w.tenant AND q.subscriber=w.subscriber FOR UPDATE;
 UPDATE fd245.workers SET heartbeat_at=clock_timestamp(),last_outcome='idle' WHERE db_role=w.db_role;
 IF p.mode<>'running' THEN UPDATE fd245.workers SET last_outcome='blocked' WHERE db_role=w.db_role;RETURN;END IF;
 SELECT * INTO l FROM fd245.leases q WHERE q.tenant=w.tenant AND q.subscriber=w.subscriber AND status='active' FOR UPDATE;
 now_at:=clock_timestamp();
 IF FOUND THEN
  IF l.expires_at>now_at THEN RETURN;END IF;
  UPDATE fd245.leases q SET status='expired',finished_at=now_at WHERE q.token=l.token;
  UPDATE fd245.workers SET last_outcome='expired' WHERE db_role=l.worker;
  p.failures:=p.failures+1;
  UPDATE fd245.partitions SET failures=p.failures,mode=CASE WHEN p.failures=3 THEN 'quarantined' ELSE 'running' END WHERE tenant=w.tenant AND subscriber=w.subscriber;
  IF p.failures=3 THEN RETURN;END IF;
 END IF;
 SELECT min(seq),max(seq),count(*)::int,encode(sha256(convert_to(string_agg(envelope_hash,':' ORDER BY seq),'UTF8')),'hex')
 INTO f,z,n,h FROM (SELECT b.seq,b.envelope_hash FROM fd245.bus b WHERE b.tenant=w.tenant AND b.seq>p.cursor_seq ORDER BY b.seq LIMIT p.batch_size) batch;
 IF n=0 THEN RETURN;END IF;
 IF f<>p.cursor_seq+1 OR z-f+1<>n THEN RAISE EXCEPTION 'Event gap';END IF;
 new_token:=gen_random_uuid();
 INSERT INTO fd245.leases VALUES(w.tenant,w.subscriber,new_token,w.db_role,f,z,h,now_at,now_at+make_interval(secs=>p.lease_seconds),NULL,'active');
 UPDATE fd245.workers SET last_outcome='claimed',heartbeat_at=now_at WHERE db_role=w.db_role;
 RETURN QUERY SELECT new_token,f,z,h,n;
END $$;
-- unit
CREATE FUNCTION fd245.ack(lease_id uuid,proof text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE w fd245.workers;p fd245.partitions;l fd245.leases;h text;n bigint; now_at timestamptz;
BEGIN
 w:=fd245.worker();
 SELECT * INTO p FROM fd245.partitions WHERE tenant=w.tenant AND subscriber=w.subscriber FOR UPDATE;
 SELECT * INTO l FROM fd245.leases WHERE token=lease_id AND tenant=w.tenant AND subscriber=w.subscriber AND worker=w.db_role FOR UPDATE;
 IF NOT FOUND OR l.batch_hash IS DISTINCT FROM proof THEN RAISE EXCEPTION 'Lease or proof denied' USING ERRCODE='42501';END IF;
 IF l.status='applied' THEN RETURN 'replay';END IF;
 now_at:=clock_timestamp();
 IF p.mode<>'running' OR l.status<>'active' OR l.expires_at<=now_at OR l.first_seq<>p.cursor_seq+1 THEN RAISE EXCEPTION 'Fenced lease' USING ERRCODE='42501';END IF;
 SELECT count(*),encode(sha256(convert_to(string_agg(envelope_hash,':' ORDER BY seq),'UTF8')),'hex') INTO n,h FROM fd245.bus WHERE tenant=w.tenant AND seq BETWEEN l.first_seq AND l.last_seq;
 IF h IS DISTINCT FROM proof OR n<>l.last_seq-l.first_seq+1 THEN RAISE EXCEPTION 'Batch integrity mismatch';END IF;
 INSERT INTO fd245.receipts(tenant,subscriber,seq,envelope_hash,lease_token) SELECT w.tenant,w.subscriber,seq,envelope_hash,l.token FROM fd245.bus WHERE tenant=w.tenant AND seq BETWEEN l.first_seq AND l.last_seq;
 UPDATE fd245.leases SET status='applied',finished_at=clock_timestamp() WHERE token=l.token;
 UPDATE fd245.partitions SET cursor_seq=l.last_seq,failures=0 WHERE tenant=w.tenant AND subscriber=w.subscriber;
 UPDATE fd245.workers SET heartbeat_at=clock_timestamp(),last_outcome='applied' WHERE db_role=w.db_role;
 RETURN 'committed';
END $$;
-- unit
CREATE FUNCTION fd245.fail(lease_id uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE w fd245.workers;p fd245.partitions;l fd245.leases;s text;
BEGIN
 w:=fd245.worker();
 SELECT * INTO p FROM fd245.partitions WHERE tenant=w.tenant AND subscriber=w.subscriber FOR UPDATE;
 SELECT * INTO l FROM fd245.leases WHERE token=lease_id AND tenant=w.tenant AND subscriber=w.subscriber AND worker=w.db_role FOR UPDATE;
 IF NOT FOUND OR l.status<>'active' OR l.expires_at<=clock_timestamp() OR p.mode<>'running' THEN RAISE EXCEPTION 'Lease denied' USING ERRCODE='42501';END IF;
 UPDATE fd245.leases SET status='failed',finished_at=clock_timestamp() WHERE token=l.token;
 s:=CASE WHEN p.failures+1>=3 THEN 'quarantined' ELSE 'running' END;
 UPDATE fd245.partitions SET failures=p.failures+1,mode=s WHERE tenant=w.tenant AND subscriber=w.subscriber;
 UPDATE fd245.workers SET heartbeat_at=clock_timestamp(),last_outcome='failed' WHERE db_role=w.db_role;
 RETURN s;
END $$;
-- unit
CREATE FUNCTION fd245.propose_config(sub text,proposal_id text,version int,batch int,seconds int) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE a fd243.actors;p fd245.partitions;
BEGIN
 a:=fd243.actor();
 IF a.persona NOT IN ('ai','institution') THEN RAISE EXCEPTION 'Proposer denied' USING ERRCODE='42501';END IF;
 IF proposal_id IS NULL OR proposal_id!~'^synthetic-[a-z0-9-]{1,64}$' THEN RAISE EXCEPTION 'Invalid proposal';END IF;
 SELECT * INTO p FROM fd245.partitions WHERE tenant=a.tenant AND subscriber=sub FOR UPDATE;
 IF NOT FOUND OR p.config_version IS DISTINCT FROM version THEN RAISE EXCEPTION 'Stale configuration';END IF;
 INSERT INTO fd245.config_proposals(tenant,subscriber,id,proposer,expected_version,batch_size,lease_seconds) VALUES(a.tenant,sub,proposal_id,a.db_role,version,batch,seconds);
 RETURN 'proposed';
END $$;
-- unit
CREATE FUNCTION fd245.review_config(sub text,proposal_id text,decision text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE a fd243.actors;p fd245.partitions;c fd245.config_proposals;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Independent approval required' USING ERRCODE='42501';END IF;
 IF decision IS NULL OR decision NOT IN ('approved','denied') THEN RAISE EXCEPTION 'Invalid decision';END IF;
 SELECT * INTO p FROM fd245.partitions WHERE tenant=a.tenant AND subscriber=sub FOR UPDATE;
 SELECT * INTO c FROM fd245.config_proposals WHERE tenant=a.tenant AND subscriber=sub AND id=proposal_id FOR UPDATE;
 IF NOT FOUND OR c.status<>'pending' OR c.proposer=a.db_role OR c.expected_version<>p.config_version THEN RAISE EXCEPTION 'Stale proposal';END IF;
 IF decision='approved' THEN
 IF EXISTS(SELECT 1 FROM fd245.leases WHERE tenant=a.tenant AND subscriber=sub AND status='active') THEN RAISE EXCEPTION 'Active lease blocks config';END IF;
 UPDATE fd245.partitions SET config_version=config_version+1,batch_size=c.batch_size,lease_seconds=c.lease_seconds WHERE tenant=a.tenant AND subscriber=sub;
 END IF;
 UPDATE fd245.config_proposals SET status=decision,reviewer=a.db_role WHERE tenant=a.tenant AND subscriber=sub AND id=proposal_id;
 INSERT INTO fd245.control_log(tenant,subscriber,actor,action,reason) VALUES(a.tenant,sub,a.db_role,CASE decision WHEN 'approved' THEN 'approve_config' ELSE 'deny_config' END,'configuration_review');
 RETURN decision;
END $$;
-- unit
CREATE FUNCTION fd245.contain(sub text,operation text,reason_code text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE a fd243.actors;p fd245.partitions;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Human authorization required' USING ERRCODE='42501';END IF;
 SELECT * INTO p FROM fd245.partitions WHERE tenant=a.tenant AND subscriber=sub FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Partition denied';END IF;
 IF operation='pause' AND reason_code='incident_containment' AND p.mode='running' THEN
  UPDATE fd245.leases SET status='cancelled',finished_at=clock_timestamp() WHERE tenant=a.tenant AND subscriber=sub AND status='active';
  UPDATE fd245.partitions SET mode='paused' WHERE tenant=a.tenant AND subscriber=sub;
 ELSIF operation='resume' AND reason_code='human_review' AND p.mode IN ('paused','quarantined') THEN
  UPDATE fd245.partitions SET mode='running',failures=0 WHERE tenant=a.tenant AND subscriber=sub;
 ELSE RAISE EXCEPTION 'Invalid containment transition';END IF;
 INSERT INTO fd245.control_log(tenant,subscriber,actor,action,reason) VALUES(a.tenant,sub,a.db_role,operation,reason_code);
 RETURN operation;
END $$;
-- unit
CREATE FUNCTION fd245.metrics() RETURNS TABLE(subscriber text,mode text,config_version int,delivered bigint,backlog bigint,active_leases bigint,expired_leases bigint,failed_leases bigint,healthy_workers bigint,stale_workers bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd245 AS $$
DECLARE a fd243.actors;
BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Metrics denied' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT p.subscriber,p.mode,p.config_version,p.cursor_seq,
 (SELECT count(*) FROM fd245.bus b WHERE b.tenant=p.tenant AND b.seq>p.cursor_seq),
 (SELECT count(*) FROM fd245.leases l WHERE l.tenant=p.tenant AND l.subscriber=p.subscriber AND l.status='active' AND l.expires_at>clock_timestamp()),
 (SELECT count(*) FROM fd245.leases l WHERE l.tenant=p.tenant AND l.subscriber=p.subscriber AND l.status='expired'),
 (SELECT count(*) FROM fd245.leases l WHERE l.tenant=p.tenant AND l.subscriber=p.subscriber AND l.status='failed'),
 (SELECT count(*) FROM fd245.workers w WHERE w.tenant=p.tenant AND w.subscriber=p.subscriber AND w.heartbeat_at>clock_timestamp()-interval '120 seconds'),
 (SELECT count(*) FROM fd245.workers w WHERE w.tenant=p.tenant AND w.subscriber=p.subscriber AND (w.heartbeat_at IS NULL OR w.heartbeat_at<=clock_timestamp()-interval '120 seconds'))
 FROM fd245.partitions p WHERE p.tenant=a.tenant ORDER BY p.subscriber;
END $$;
-- unit
DO $$ DECLARE t text;r text; BEGIN
 FOREACH t IN ARRAY ARRAY['bus','partitions','workers','leases','receipts','config_proposals','control_log'] LOOP
 EXECUTE format('ALTER TABLE fd245.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd245.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd245.%I TO foodify_migrator USING(true) WITH CHECK(true)',t);END LOOP;
 FOREACH r IN ARRAY ARRAY['fd245_a_ops1','fd245_a_ops2','fd245_a_assure','fd245_b_ops','fd245_b_assure'] LOOP
 EXECUTE format('GRANT USAGE ON SCHEMA fd245 TO %I',r);
 END LOOP;
END $$;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd245 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd245 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd245 TO fd243_admin,fd243_ai,fd243_institution;
-- unit
GRANT EXECUTE ON FUNCTION fd245.claim(),fd245.ack(uuid,text),fd245.fail(uuid) TO fd245_a_ops1,fd245_a_ops2,fd245_a_assure,fd245_b_ops,fd245_b_assure;
-- unit
GRANT EXECUTE ON FUNCTION fd245.propose_config(text,text,int,int,int) TO fd243_ai,fd243_institution;
-- unit
GRANT EXECUTE ON FUNCTION fd245.review_config(text,text,text),fd245.contain(text,text,text),fd245.metrics() TO fd243_admin;
