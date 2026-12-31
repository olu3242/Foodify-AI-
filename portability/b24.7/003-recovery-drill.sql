SET LOCAL ROLE fd245_b_ops;
-- unit
DO $$ BEGIN BEGIN PERFORM fd247.retry(4);RAISE EXCEPTION 'cross tenant recovery' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd245_a_ops2;
-- unit
SELECT fd247.retry(4);
-- unit
SELECT fd247.retry(4);
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
SELECT fd247.retry(4);
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
SELECT fd243.command('apply','b247-continuity-free-2');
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
UPDATE fd247.policy SET next_due=clock_timestamp()-interval '1 millisecond' WHERE tenant='synthetic-a';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT * FROM fd247.tick();
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd247.authorize_retry(2,false);
-- unit
SET LOCAL ROLE fd245_a_ops2;
-- unit
SELECT fd247.retry(5);
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
SELECT fd247.retry(5);
-- unit
RESET ROLE;
-- unit
-- Partition workers are bound by database role. This fixture drains them sequentially;
-- the hosted drill and CI race use independent connections for contention.
SET LOCAL ROLE fd245_a_ops1;
-- unit
DO $$ DECLARE e record;i int:=0;BEGIN LOOP SELECT * INTO e FROM fd245.claim();EXIT WHEN NOT FOUND;IF fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Drain failed';END IF;i:=i+1;IF i>128 THEN RAISE EXCEPTION 'Bound exceeded';END IF;END LOOP;END $$;
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
DO $$ DECLARE e record;i int:=0;BEGIN LOOP SELECT * INTO e FROM fd245.claim();EXIT WHEN NOT FOUND;IF fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Drain failed';END IF;i:=i+1;IF i>128 THEN RAISE EXCEPTION 'Bound exceeded';END IF;END LOOP;END $$;
-- unit
SET LOCAL ROLE fd245_b_ops;
-- unit
DO $$ DECLARE e record;i int:=0;BEGIN LOOP SELECT * INTO e FROM fd245.claim();EXIT WHEN NOT FOUND;IF fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Drain failed';END IF;i:=i+1;IF i>128 THEN RAISE EXCEPTION 'Bound exceeded';END IF;END LOOP;END $$;
-- unit
SET LOCAL ROLE fd245_b_assure;
-- unit
DO $$ DECLARE e record;i int:=0;BEGIN LOOP SELECT * INTO e FROM fd245.claim();EXIT WHEN NOT FOUND;IF fd245.ack(e.token,e.batch_hash)<>'committed' THEN RAISE EXCEPTION 'Drain failed';END IF;i:=i+1;IF i>128 THEN RAISE EXCEPTION 'Bound exceeded';END IF;END LOOP;END $$;
-- unit
RESET ROLE;
-- unit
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
UPDATE fd247.policy SET next_due=clock_timestamp()-interval '1 millisecond';
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT * FROM fd247.tick();
-- unit
SET LOCAL ROLE fd246_monitor_b;
-- unit
SELECT * FROM fd247.tick();
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ DECLARE i record;s bigint; BEGIN FOR i IN SELECT * FROM fd246.incident_list() WHERE state<>'resolved' LOOP IF i.state='open' THEN PERFORM fd246.review_incident(i.id,'acknowledge','triage_review');END IF;PERFORM fd246.review_incident(i.id,'resolve','verification_complete');END LOOP; SELECT scan_id INTO s FROM fd246.readiness();PERFORM fd246.record_pilot_review(s,'synthetic_review_ready');END $$;
-- unit
SELECT * FROM fd246.readiness();
-- unit
SET LOCAL ROLE fd246_admin_b;
-- unit
DO $$ DECLARE i record;s bigint; BEGIN FOR i IN SELECT * FROM fd246.incident_list() WHERE state<>'resolved' LOOP IF i.state='open' THEN PERFORM fd246.review_incident(i.id,'acknowledge','triage_review');END IF;PERFORM fd246.review_incident(i.id,'resolve','verification_complete');END LOOP; SELECT scan_id INTO s FROM fd246.readiness();PERFORM fd246.record_pilot_review(s,'synthetic_review_ready');END $$;
-- unit
SELECT * FROM fd246.readiness();
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT * FROM fd247.pilot_gate();
-- unit
SET LOCAL ROLE fd246_admin_b;
-- unit
SELECT * FROM fd247.pilot_gate();
-- unit
RESET ROLE;
-- unit
SELECT (SELECT count(*) FROM fd247.runs) scheduled_runs,(SELECT count(*) FROM fd247.policy_history) policy_reviews,(SELECT count(*) FROM fd247.tickets WHERE state='committed') recovery_commits,(SELECT count(*) FROM fd247.tickets WHERE state='blocked') blocked_tickets,(SELECT count(*) FROM fd247.tickets WHERE state='pending') pending_tickets,(SELECT count(*) FROM fd245.bus) events,(SELECT count(*) FROM fd245.receipts) receipts,(SELECT count(*) FROM fd243.ledger) ledger_entries,(SELECT sum(balance) FROM fd243.cards) card_balance,(SELECT count(*) FROM fd246.incidents WHERE state<>'resolved') open_incidents,(SELECT count(*) FROM fd246.incidents WHERE state='resolved') resolved_incidents,(SELECT count(*) FROM fd245.leases WHERE status='active') active_leases,NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') gate_hold;
