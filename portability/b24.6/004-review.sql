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
