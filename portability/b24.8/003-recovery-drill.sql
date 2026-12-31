SET LOCAL ROLE fd245_a_ops2;
-- unit
SELECT fd247.retry(8);
-- unit
SELECT fd247.retry(8);
-- unit
SET LOCAL ROLE fd245_a_assure;
-- unit
SELECT fd247.retry(8);
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd247.authorize_retry(4,false);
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
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd248.observe();
-- unit
SET LOCAL ROLE fd246_monitor_b;
-- unit
SELECT fd248.observe();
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
SELECT fd248.review('synthetic-worker-failover','verify');
-- unit
SELECT fd248.review('synthetic-upstream-outage','verify');
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd248_health_reader;
-- unit
SELECT * FROM fd248.health_snapshot();
-- unit
DO $$ BEGIN BEGIN PERFORM fd248.export_snapshot();RAISE EXCEPTION 'Reader exposed backup' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END; BEGIN PERFORM fd248.propose('synthetic-unauthorized','worker_failover');RAISE EXCEPTION 'Reader mutation' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
RESET ROLE;
-- unit
SELECT (SELECT count(*) FROM fd248.runbooks WHERE status='verified') verified_runbooks,(SELECT count(*) FROM fd248.runbook_audit) runbook_actions,(SELECT count(*) FROM fd248.observations) observations,(SELECT count(*) FROM fd248.observations WHERE objective='breach') breaches,(SELECT count(*) FROM fd248.observations WHERE objective='within_fixture_objective') healthy,(SELECT count(*) FROM fd245.bus) events,(SELECT count(*) FROM fd245.receipts) receipts,(SELECT count(*) FROM fd243.ledger) ledger_entries,(SELECT sum(balance) FROM fd243.cards) card_balance,(SELECT count(*) FROM fd246.incidents WHERE state<>'resolved') open_incidents,(SELECT count(*) FROM fd247.tickets WHERE state='pending') pending_tickets,NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') gate_hold;
