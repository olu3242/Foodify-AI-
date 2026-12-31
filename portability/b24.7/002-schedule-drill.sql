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
SELECT * FROM fd247.tick();
-- unit
SELECT * FROM fd247.tick();
-- unit
DO $$ BEGIN BEGIN PERFORM fd247.authorize_retry(1,true);RAISE EXCEPTION 'monitor privilege' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd246_monitor_b;
-- unit
SELECT * FROM fd247.tick();
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd247.authorize_retry(1,true);
-- unit
SELECT fd245.contain('operations','pause','incident_containment');
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
SELECT fd243.command('apply','b247-continuity-free-1');
-- unit
RESET ROLE;
-- unit
UPDATE fd247.policy SET next_due=clock_timestamp()-interval '1 millisecond' WHERE tenant='synthetic-a';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT * FROM fd247.tick();
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT * FROM fd247.pilot_gate();
-- unit
SELECT fd245.contain('operations','resume','human_review');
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
SELECT * FROM fd245.claim();
-- unit
RESET ROLE;
-- unit
UPDATE fd245.leases SET claimed_at=clock_timestamp()-interval '3 minutes',expires_at=clock_timestamp()-interval '2 minutes' WHERE tenant='synthetic-a' AND subscriber='operations' AND status='active';
-- unit
UPDATE fd245.workers SET heartbeat_at=clock_timestamp()-interval '3 minutes' WHERE db_role='fd245_a_ops2';
-- unit
UPDATE fd247.policy SET next_due=clock_timestamp()-interval '1 millisecond' WHERE tenant='synthetic-a';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT * FROM fd247.tick();
-- unit
RESET ROLE;
-- unit
SELECT r.id,r.disposition,r.upstream_gap,s.findings FROM fd247.runs r JOIN fd246.scans s ON s.tenant=r.tenant AND s.id=r.scan_id ORDER BY r.id;
