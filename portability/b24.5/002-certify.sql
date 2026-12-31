SET LOCAL ROLE fd243_ai;
-- unit
DO $$ BEGIN
 IF fd245.propose_config('operations','synthetic-batch-config',1,4,2)<>'proposed' THEN RAISE EXCEPTION 'Proposal failed' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd245.review_config('operations','synthetic-batch-config','approved'); RAISE EXCEPTION 'AI self approval' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM fd245.contain('operations','pause','incident_containment');RAISE EXCEPTION 'AI containment action' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN
 IF fd245.review_config('operations','synthetic-batch-config','approved')<>'approved' THEN RAISE EXCEPTION 'Approval failed' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd245.review_config('operations','synthetic-batch-config','approved');RAISE EXCEPTION 'Repeat approval' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;
 IF (SELECT count(*) FROM fd245.metrics())<>2 THEN RAISE EXCEPTION 'Admin metrics scope failure' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd245.claim();RAISE EXCEPTION 'Admin can claim' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $$;
-- unit
SET LOCAL ROLE fd245_a_ops1;
-- unit
DO $$ DECLARE e record;BEGIN
 SELECT * INTO e FROM fd245.claim();
 IF e.first_seq<>1 OR e.last_seq<>4 OR e.event_count<>4 THEN RAISE EXCEPTION 'Config not applied' USING ERRCODE='XX000';END IF;
 IF EXISTS(SELECT 1 FROM fd245.claim()) THEN RAISE EXCEPTION 'Double lease' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd245.ack(e.token,'tampered');RAISE EXCEPTION 'Invalid hash accepted' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM fd245.contain('operations','resume','human_review');RAISE EXCEPTION 'Worker changed governance' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM fd243.command('apply','unauthorized');RAISE EXCEPTION 'Worker executed business command' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM fd245.bus;RAISE EXCEPTION 'Direct bus read permitted' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $$;
-- unit
SELECT pg_sleep(2.1);
-- unit
SET LOCAL ROLE fd245_a_ops2;
-- unit
DO $$ DECLARE e record;BEGIN
 SELECT * INTO e FROM fd245.claim();
 IF e.first_seq<>1 OR e.last_seq<>4 THEN RAISE EXCEPTION 'Expired batch not recovered' USING ERRCODE='XX000';END IF;
 IF fd245.ack(e.token,e.batch_hash)<>'committed' OR fd245.ack(e.token,e.batch_hash)<>'replay' THEN RAISE EXCEPTION 'Batch replay failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN
 IF fd245.contain('operations','pause','incident_containment')<>'pause' THEN RAISE EXCEPTION 'Pause failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd245_a_ops1;
-- unit
DO $$ BEGIN IF EXISTS(SELECT 1 FROM fd245.claim()) THEN RAISE EXCEPTION 'Containment bypass' USING ERRCODE='XX000';END IF;END $$;
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
DO $$ DECLARE e record;BEGIN
 SELECT * INTO e FROM fd245.claim();
 IF e.first_seq<>1 OR fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Independent subscription blocked' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.contain('operations','resume','human_review');
-- unit
SET LOCAL ROLE fd245_a_ops2;
-- unit
DO $$ DECLARE e record; i int;s text;BEGIN
 FOR i IN 1..3 LOOP
 SELECT * INTO e FROM fd245.claim();
 IF e.first_seq<>5 THEN RAISE EXCEPTION 'Unexpected cursor advance' USING ERRCODE='XX000';END IF;
 s:=fd245.fail(e.token);
 IF s<>(CASE WHEN i=3 THEN 'quarantined' ELSE 'running' END) THEN RAISE EXCEPTION 'Fault policy failed' USING ERRCODE='XX000';END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM fd245.claim()) THEN RAISE EXCEPTION 'Quarantine bypass' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.contain('operations','resume','human_review');
-- unit
SET LOCAL ROLE fd243_ai;
-- unit
SELECT fd245.propose_config('operations','synthetic-performance-config',2,16,30);
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.review_config('operations','synthetic-performance-config','approved');
-- unit
RESET ROLE;
-- unit
DO $$ BEGIN
 IF (SELECT count(*) FROM fd245.leases WHERE status='expired')<>1 OR (SELECT count(*) FROM fd245.leases WHERE status='failed')<>3 OR (SELECT count(*) FROM fd245.control_log)<>5 THEN RAISE EXCEPTION 'Recovery control history mismatch' USING ERRCODE='XX000';END IF;
END $$;
