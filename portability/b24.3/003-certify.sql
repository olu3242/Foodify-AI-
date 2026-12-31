-- On an empty B24.3 fixture branch after migration; single transaction.
-- SQLSTATE XX000 denotes assertion failure, not an expected domain rejection.
SET LOCAL ROLE fd243_consumer;
-- unit
SELECT fd243.command('apply','case-a');
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('approve_case','case-a'); RAISE EXCEPTION 'consumer approved case' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM fd243.command('credit','bad','case-a','sponsor-funds',10000); RAISE EXCEPTION 'consumer credited card' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
-- unit
SET LOCAL ROLE fd243_other;
-- unit
SELECT fd243.command('apply','case-b');
-- unit
DO $$ BEGIN IF (SELECT count(*) FROM fd243.cases WHERE id='case-a')<>0 OR (SELECT count(*) FROM fd243.cases WHERE id='case-b')<>1 THEN RAISE EXCEPTION 'cross tenant case exposure' USING ERRCODE='XX000'; END IF; END $$;
-- unit
SET LOCAL ROLE fd243_sponsor;
-- unit
SELECT fd243.command('propose_funding','sponsor-funds',NULL,NULL,20000);
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('approve_funding','sponsor-funds'); RAISE EXCEPTION 'sponsor self approved' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
-- unit
SET LOCAL ROLE fd243_foodco;
-- unit
SELECT fd243.command('propose_funding','foodco-funds',NULL,NULL,10000),fd243.command('propose_workflow','foodco-handoff');
-- unit
DO $$ BEGIN IF (SELECT count(*) FROM fd243.funding)<>1 THEN RAISE EXCEPTION 'food company sees sponsor funding' USING ERRCODE='XX000'; END IF; END $$;
-- unit
SET LOCAL ROLE fd243_institution;
-- unit
SELECT fd243.command('propose_workflow','institution-plan');
-- unit
SELECT fd243.command('checkpoint','institution-plan',NULL,NULL,NULL,0);
-- unit
SET LOCAL ROLE fd243_ai;
-- unit
SELECT fd243.command('propose_workflow','agent-plan');
-- unit
SELECT fd243.command('checkpoint','agent-plan',NULL,NULL,NULL,0);
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('approve_workflow','agent-plan',NULL,NULL,NULL,1); RAISE EXCEPTION 'AI self approved' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM fd243.command('checkpoint','agent-plan',NULL,NULL,NULL,0); RAISE EXCEPTION 'stale checkpoint accepted' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
 IF (SELECT revision FROM fd243.workflow WHERE id='agent-plan')<>1 OR (SELECT count(*) FROM fd243.workflow)<>1 THEN RAISE EXCEPTION 'workflow scope or revision' USING ERRCODE='XX000'; END IF;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
DO $$ BEGIN
 IF (SELECT count(*) FROM fd243.cases)<>1 THEN RAISE EXCEPTION 'admin cross tenant visibility' USING ERRCODE='XX000'; END IF;
 BEGIN PERFORM fd243.command('credit','before-approval','case-a','sponsor-funds',10000); RAISE EXCEPTION 'unapproved case credited' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
 BEGIN PERFORM fd243.command('approve_case','case-b'); RAISE EXCEPTION 'cross tenant approval' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
-- unit
SELECT fd243.command('approve_case','case-a');
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('credit','before-funding','case-a','sponsor-funds',10000); RAISE EXCEPTION 'unapproved funding credited' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
-- unit
SELECT fd243.command('approve_funding','sponsor-funds');
-- unit
SELECT fd243.command('credit','credit-a','case-a','sponsor-funds',10000);
-- unit
DO $$ BEGIN
 IF fd243.command('credit','credit-a','case-a','sponsor-funds',10000)<>'replay' THEN RAISE EXCEPTION 'credit replay failed' USING ERRCODE='XX000'; END IF;
 BEGIN PERFORM fd243.command('credit','credit-a','case-a','sponsor-funds',9000); RAISE EXCEPTION 'changed payload replay accepted' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
 BEGIN PERFORM fd243.command('credit','credit-duplicate','case-a','sponsor-funds',1000); RAISE EXCEPTION 'duplicate case credit accepted' USING ERRCODE='XX000'; EXCEPTION WHEN unique_violation THEN NULL; END;
 IF (SELECT balance FROM fd243.cards WHERE id='fd243_consumer')<>10000 OR (SELECT remaining FROM fd243.funding WHERE id='sponsor-funds')<>10000 THEN RAISE EXCEPTION 'partial duplicate credit mutation' USING ERRCODE='XX000'; END IF;
 BEGIN UPDATE fd243.ledger SET amount=1 WHERE id='credit-a'; RAISE EXCEPTION 'ledger edit allowed' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM fd243.audit WHERE seq=1; RAISE EXCEPTION 'audit delete allowed' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
-- unit
SELECT fd243.command('approve_workflow','agent-plan',NULL,NULL,NULL,1);
-- unit
SELECT fd243.command('handoff','agent-plan',NULL,NULL,NULL,2);
-- unit
SELECT fd243.command('open_draw','draw-a');
-- unit
SET LOCAL ROLE fd243_consumer;
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('free_entry','draw-a',NULL,NULL,1); RAISE EXCEPTION 'paid entry accepted' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
 IF (SELECT count(*) FROM fd243.audit)<>0 THEN RAISE EXCEPTION 'consumer access to audit' USING ERRCODE='XX000'; END IF;
END $$;
-- unit
SELECT fd243.command('free_entry','draw-a',NULL,NULL,0);
-- unit
DO $$ BEGIN IF fd243.command('free_entry','draw-a',NULL,NULL,0)<>'replay' THEN RAISE EXCEPTION 'entry duplicate' USING ERRCODE='XX000'; END IF; END $$;
-- unit
DO $$ BEGIN
 BEGIN PERFORM fd243.command('authorize_redemption','nonfood','fd243_merchant','cash',100); RAISE EXCEPTION 'cash redemption allowed' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
-- unit
SELECT fd243.command('authorize_redemption','redemption-a','fd243_merchant','food',7000);
-- unit
SELECT fd243.command('authorize_redemption','redemption-b','fd243_merchant','food',7000);
-- unit
SET LOCAL ROLE fd243_merchant;
-- unit
DO $$ BEGIN
 IF (SELECT count(*) FROM fd243.cards)<>0 OR (SELECT count(*) FROM fd243.redemptions)<>2 THEN RAISE EXCEPTION 'merchant scope failure' USING ERRCODE='XX000'; END IF;
 BEGIN PERFORM fd243.command('redeem','nonexistent'); RAISE EXCEPTION 'unapproved redemption accepted' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd243.command('simulate_selection','draw-a');
-- unit
DO $$ BEGIN
 IF (SELECT selected FROM fd243.draws WHERE id='draw-a')<>'fd243_consumer' OR (SELECT count(*) FROM fd243.ledger)<>1 THEN RAISE EXCEPTION 'draw selected non-entrant or issued credit' USING ERRCODE='XX000'; END IF;
 IF (SELECT state FROM fd243.workflow WHERE id='agent-plan')<>'handed_off' OR (SELECT revision FROM fd243.workflow WHERE id='agent-plan')<>3 THEN RAISE EXCEPTION 'workflow handoff not durable' USING ERRCODE='XX000'; END IF;
END $$;
-- unit
RESET ROLE;
