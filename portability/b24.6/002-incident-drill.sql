SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.contain('operations','pause','incident_containment');
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd246.scan();
-- unit
SELECT fd246.scan();
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT * FROM fd246.incident_list();
-- unit
DO $$ DECLARE i bigint; s bigint; BEGIN SELECT id INTO i FROM fd246.incident_list() WHERE code='partition_stopped'; SELECT scan_id INTO s FROM fd246.readiness(); IF i IS NULL OR (SELECT count(*) FROM fd246.incident_list() WHERE code='partition_stopped')<>1 THEN RAISE EXCEPTION 'Dedup failed'; END IF; PERFORM fd246.review_incident(i,'acknowledge','triage_review'); BEGIN PERFORM fd246.review_incident(i,'resolve','verification_complete'); RAISE EXCEPTION 'Premature resolve' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END; BEGIN PERFORM fd246.record_pilot_review(s,'synthetic_review_ready'); RAISE EXCEPTION 'Premature pilot' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END; END $$;
-- unit
SET LOCAL ROLE fd246_admin_b;
-- unit
DO $$ BEGIN IF EXISTS(SELECT 1 FROM fd246.incident_list()) THEN RAISE EXCEPTION 'Tenant leak'; END IF; BEGIN PERFORM fd246.review_incident(1,'acknowledge','triage_review'); RAISE EXCEPTION 'Cross tenant' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
-- unit
SET LOCAL ROLE fd246_monitor_a;
-- unit
DO $$ BEGIN BEGIN PERFORM fd246.review_incident(1,'resolve','verification_complete'); RAISE EXCEPTION 'Monitor approval' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd245.contain('operations','resume','human_review');
-- unit
RESET ROLE;
