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
