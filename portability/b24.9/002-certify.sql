SET LOCAL ROLE fd243_ai;
-- unit
SELECT fd249.propose('synthetic-b249-pilot');
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.review('synthetic-b249-pilot','certify_synthetic');RAISE EXCEPTION 'Self approval' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.review('synthetic-b249-pilot','certify_synthetic');RAISE EXCEPTION 'Premature review' USING ERRCODE='XX000';EXCEPTION WHEN raise_exception THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd246_admin_b;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.review('synthetic-b249-pilot','certify_synthetic');RAISE EXCEPTION 'Tenant leak' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd243_other;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.attest('synthetic-b249-pilot');RAISE EXCEPTION 'Cross tenant attest' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_sponsor;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_foodco;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_merchant;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_institution;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_ai;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd249.attest('synthetic-b249-pilot');
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.attest('synthetic-b249-pilot');RAISE EXCEPTION 'Duplicate acceptance' USING ERRCODE='XX000';EXCEPTION WHEN unique_violation THEN NULL;END;END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.review('synthetic-b249-pilot','GO');RAISE EXCEPTION 'Production override' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
SELECT fd249.review('synthetic-b249-pilot','certify_synthetic');
-- unit
RESET ROLE;
-- unit
SET LOCAL ROLE fd248_health_reader;
-- unit
DO $$ BEGIN BEGIN PERFORM fd249.rehearse_relational_restore();RAISE EXCEPTION 'Reader restore access' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $$;
-- unit
RESET ROLE;
-- unit
SELECT (SELECT count(*) FROM fd249.packages WHERE state='synthetic_certified' AND production_gate='HOLD') certified_packages,(SELECT count(*) FROM fd249.acceptance) persona_attestations,(SELECT count(*) FROM fd249.decision_audit) decision_records,(SELECT count(*) FROM fd245.bus) events,(SELECT count(*) FROM fd245.receipts) receipts,(SELECT count(*) FROM fd243.ledger) ledger_entries,(SELECT sum(balance) FROM fd243.cards) card_total,NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD') gate_hold;
