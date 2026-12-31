SET LOCAL ROLE fd245_a_ops1;
-- unit
SELECT count(*) FROM fd245.claim();
-- unit
SET LOCAL ROLE fd245_a_ops2;
-- unit
SELECT count(*) FROM fd245.claim();
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
SELECT count(*) FROM fd245.claim();
-- unit
SET LOCAL ROLE fd245_b_ops;
-- unit
SELECT count(*) FROM fd245.claim();
-- unit
SET LOCAL ROLE fd245_b_assure;
-- unit
SELECT count(*) FROM fd245.claim();
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd248.observe();
-- unit
SET LOCAL ROLE fd246_monitor_b;
-- unit
SELECT fd248.observe();
-- unit
SET LOCAL ROLE fd243_ai;
-- unit
SELECT fd248.propose('synthetic-worker-failover','worker_failover');
-- unit
SELECT fd248.propose('synthetic-upstream-outage','upstream_outage');
-- unit
DO $$ BEGIN BEGIN PERFORM fd248.review('synthetic-worker-failover','approve');RAISE EXCEPTION 'Self approval' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd246_admin_b;
-- unit
DO $$ BEGIN BEGIN PERFORM fd248.review('synthetic-worker-failover','approve');RAISE EXCEPTION 'Tenant escape' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd248.review('synthetic-worker-failover','approve');
-- unit
SELECT fd248.review('synthetic-upstream-outage','approve');
-- unit
DO $$ BEGIN BEGIN PERFORM fd248.review('synthetic-worker-failover','verify');RAISE EXCEPTION 'Premature verification' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;END $$;
-- unit
SELECT fd245.contain('operations','pause','incident_containment');
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
SELECT fd243.command('apply','b248-continuity-free-1');
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd248.observe();
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.contain('operations','resume','human_review');
-- unit
SELECT fd247.authorize_retry(3,true);
-- unit
RESET ROLE;
-- unit
-- Deterministic worker drain via short, scoped database commands, no external delivery.
SET LOCAL ROLE fd244_worker_a;
-- unit
DO $$ DECLARE e record;i int:=0; BEGIN
 LOOP SELECT * INTO e FROM fd244.claim(30);EXIT WHEN NOT FOUND;
 IF fd244.complete(e.seq,e.lease_token,e.envelope_hash)<>'committed' THEN RAISE EXCEPTION 'Projection failed';END IF;
 i:=i+1;IF i>1000 THEN RAISE EXCEPTION 'Drain bound';END IF;
 END LOOP;
END $$;
-- unit
SET LOCAL ROLE fd244_worker_b;
-- unit
DO $$ DECLARE e record; BEGIN
 IF (SELECT count(*) FROM fd244.cursor_state)<>1 OR EXISTS(SELECT 1 FROM fd244.delivery WHERE tenant='synthetic-a') THEN RAISE EXCEPTION 'Tenant B worker scope failure';END IF;
 LOOP SELECT * INTO e FROM fd244.claim(30);EXIT WHEN NOT FOUND;
 IF fd244.complete(e.seq,e.lease_token,e.envelope_hash)<>'committed' THEN RAISE EXCEPTION 'Projection failed';END IF;
 END LOOP;
END $$;
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd245_a_ops1;
-- unit
SELECT event_count FROM fd245.claim();
-- unit
RESET ROLE;
-- unit
UPDATE fd245.leases SET claimed_at=clock_timestamp()-interval '3 minutes',expires_at=clock_timestamp()-interval '2 minutes' WHERE tenant='synthetic-a' AND subscriber='operations' AND status='active';
-- unit
UPDATE fd245.workers SET heartbeat_at=clock_timestamp()-interval '3 minutes' WHERE db_role='fd245_a_ops1';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd248.observe();
-- unit
RESET ROLE;
-- unit
UPDATE fd247.policy SET next_due=clock_timestamp()-interval '1 millisecond' WHERE tenant='synthetic-a';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT * FROM fd247.tick();
-- unit
RESET ROLE;
-- unit
SELECT id,upstream_gap,fanout_gap,expired_leases,stale_workers,stopped_partitions,objective FROM fd248.observations ORDER BY id;
