-- Atomic extension: materialized aggregate projection, rebuilt from applied event receipts only.
CREATE TABLE fd244.action_totals(tenant text NOT NULL REFERENCES fd243.tenants(id),action text NOT NULL,event_count bigint NOT NULL CHECK(event_count>0),last_seq bigint NOT NULL CHECK(last_seq>0),PRIMARY KEY(tenant,action));
-- unit
-- Pause claim/complete transactions while rebuilding and replacing the projection function.
LOCK TABLE fd244.cursor_state IN ACCESS EXCLUSIVE MODE;
-- unit
INSERT INTO fd244.action_totals SELECT o.tenant,o.action,count(*),max(o.seq) FROM fd244.outbox o JOIN fd244.inbox i USING(tenant,seq) GROUP BY o.tenant,o.action;
-- unit
ALTER TABLE fd244.action_totals ENABLE ROW LEVEL SECURITY;
-- unit
ALTER TABLE fd244.action_totals FORCE ROW LEVEL SECURITY;
-- unit
CREATE POLICY migrator_only ON fd244.action_totals TO foodify_migrator USING(true) WITH CHECK(true);
-- unit
REVOKE ALL ON fd244.action_totals FROM PUBLIC;
-- unit
CREATE OR REPLACE FUNCTION fd244.complete(n bigint,token uuid,proof text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd244 AS $$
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
 INSERT INTO fd244.action_totals(tenant,action,event_count,last_seq) VALUES(t,e.action,1,n)
 ON CONFLICT(tenant,action) DO UPDATE SET event_count=fd244.action_totals.event_count+1,last_seq=excluded.last_seq;
 UPDATE fd244.delivery SET status='applied',lease_until=NULL,last_error=NULL WHERE tenant=t AND seq=n;
 UPDATE fd244.cursor_state SET delivered_seq=n WHERE tenant=t;
 RETURN 'committed';
END $$;
