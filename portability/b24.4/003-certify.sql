-- Run once after 001 and B24.3 fixture certification. All successful test state is fictional.
SET LOCAL ROLE fd243_consumer;
-- unit
DO $$ BEGIN
 BEGIN
  PERFORM fd243.command('apply','rollback-b244');
  RAISE EXCEPTION 'Synthetic rollback' USING ERRCODE='FD244';
 EXCEPTION WHEN SQLSTATE 'FD244' THEN NULL; END;
 IF EXISTS(SELECT 1 FROM fd243.cases WHERE id='rollback-b244') THEN RAISE EXCEPTION 'Partial domain mutation' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SELECT fd243.command('apply','case-b244');
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN
 IF fd243.command('credit','credit-a','case-a','sponsor-funds',10000)<>'replay' THEN RAISE EXCEPTION 'Expected domain replay' USING ERRCODE='XX000'; END IF;
END $$;
-- unit
SET LOCAL ROLE fd244_worker_a;
-- unit
DO $$ DECLARE first_lease record;second_lease record; BEGIN
 IF (SELECT count(*) FROM fd244.cursor_state)<>1 OR EXISTS(SELECT 1 FROM fd244.delivery WHERE tenant='synthetic-b') THEN RAISE EXCEPTION 'Cross-tenant worker leak' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd243.command('approve_case','case-b244');RAISE EXCEPTION 'Worker can execute business command' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE fd244.delivery SET status='applied' WHERE seq=1;RAISE EXCEPTION 'Worker direct mutation allowed' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 SELECT * INTO first_lease FROM fd244.claim(2);
 IF first_lease.seq<>1 OR first_lease.attempt<>1 THEN RAISE EXCEPTION 'First leased event wrong' USING ERRCODE='XX000';END IF;
 IF EXISTS(SELECT 1 FROM fd244.claim(30)) THEN RAISE EXCEPTION 'Concurrent lease granted' USING ERRCODE='XX000';END IF;
 PERFORM pg_sleep(2.1);
 SELECT * INTO second_lease FROM fd244.claim(30);
 IF second_lease.seq<>1 OR second_lease.attempt<>2 OR second_lease.lease_token=first_lease.lease_token THEN RAISE EXCEPTION 'Lease was not fenced' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd244.complete(first_lease.seq,first_lease.lease_token,first_lease.envelope_hash);RAISE EXCEPTION 'Stale token accepted' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM fd244.complete(second_lease.seq,second_lease.lease_token,'tampered');RAISE EXCEPTION 'Bad envelope accepted' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;
 IF fd244.complete(second_lease.seq,second_lease.lease_token,second_lease.envelope_hash)<>'committed' OR fd244.complete(second_lease.seq,second_lease.lease_token,second_lease.envelope_hash)<>'replay' THEN RAISE EXCEPTION 'Projection/replay failure' USING ERRCODE='XX000';END IF;
END $$;
-- unit
DO $$ DECLARE e record; i int; expected text; BEGIN
 FOR i IN 1..3 LOOP
 SELECT * INTO e FROM fd244.claim(30);
 IF e.seq<>2 OR e.attempt<>i THEN RAISE EXCEPTION 'Retry order or attempts invalid' USING ERRCODE='XX000';END IF;
 expected:=CASE WHEN i=3 THEN 'dead' ELSE 'pending' END;
 IF fd244.fail(e.seq,e.lease_token,'transient')<>expected THEN RAISE EXCEPTION 'Failure transition invalid' USING ERRCODE='XX000';END IF;
 IF EXISTS(SELECT 1 FROM fd244.claim(30)) THEN RAISE EXCEPTION 'Backoff/dead letter bypassed' USING ERRCODE='XX000';END IF;
 IF i<3 THEN PERFORM pg_sleep(i+0.1);END IF;
 END LOOP;
 BEGIN PERFORM fd244.review(2,'transient_recovered');RAISE EXCEPTION 'Worker self retry approved' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd244.review(3,'transient_recovered');RAISE EXCEPTION 'Wrong review target' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;
 IF fd244.review(2,'transient_recovered')<>'approved_retry' THEN RAISE EXCEPTION 'Human review failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd244_worker_a;
-- unit
DO $$ DECLARE e record; BEGIN
 SELECT * INTO e FROM fd244.claim(30);
 IF e.seq<>2 OR e.attempt<>1 OR fd244.complete(e.seq,e.lease_token,e.envelope_hash)<>'committed' THEN RAISE EXCEPTION 'Approved retry failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_institution;
-- unit
DO $$ DECLARE j jsonb:='{"schema_version":1,"legacy_id":"synthetic-checkpoint-a","revision":2,"state":"checkpointed"}'; BEGIN
 IF fd244.stage_import('synthetic-import-a',j)<>'staged' OR fd244.stage_import('synthetic-import-a',j)<>'replay' THEN RAISE EXCEPTION 'Import replay failed' USING ERRCODE='XX000';END IF;
 BEGIN PERFORM fd244.stage_import('synthetic-import-a',jsonb_set(j,'{revision}','3'));RAISE EXCEPTION 'Import replay mismatch accepted' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;
 BEGIN PERFORM fd244.stage_import('synthetic-import-invalid',j||'{"email":"not-a-real-address"}');RAISE EXCEPTION 'Unexpected field accepted' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL; END;
 BEGIN PERFORM fd244.review_import('synthetic-import-a','approved','wrong');RAISE EXCEPTION 'Proposer self approved' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF fd244.stage_import('synthetic-import-b','{"schema_version":1,"legacy_id":"synthetic-checkpoint-b","revision":0,"state":"proposed"}')<>'staged' THEN RAISE EXCEPTION 'Import staging failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ DECLARE h text; BEGIN
 SELECT source_hash INTO h FROM fd244.imports WHERE id='synthetic-import-a';
 BEGIN PERFORM fd244.review_import('synthetic-import-a','approved','wrong');RAISE EXCEPTION 'Wrong hash accepted' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;
 IF fd244.review_import('synthetic-import-a','approved',h)<>'approved' THEN RAISE EXCEPTION 'Import approval failed' USING ERRCODE='XX000';END IF;
 SELECT source_hash INTO h FROM fd244.imports WHERE id='synthetic-import-b';
 IF fd244.review_import('synthetic-import-b','denied',h)<>'denied' THEN RAISE EXCEPTION 'Import denial failed' USING ERRCODE='XX000';END IF;
END $$;
-- unit
RESET ROLE;
-- unit
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM fd244.outbox WHERE object_id='rollback-b244') OR EXISTS(SELECT 1 FROM fd243.audit WHERE object_id='rollback-b244') THEN RAISE EXCEPTION 'Outbox atomic rollback failed' USING ERRCODE='XX000';END IF;
 IF (SELECT count(*) FROM fd244.outbox WHERE object_id='case-b244' AND action='apply')<>1 OR (SELECT count(*) FROM fd244.outbox WHERE object_id='credit-a' AND action='credit')<>1 THEN RAISE EXCEPTION 'Outbox capture or replay wrong' USING ERRCODE='XX000';END IF;
 IF (SELECT count(*) FROM fd244.legacy_shadow)<>1 OR EXISTS(SELECT 1 FROM fd243.workflow WHERE id LIKE 'synthetic-import-%') THEN RAISE EXCEPTION 'Shadow import changed operational workflow' USING ERRCODE='XX000';END IF;
END $$;
