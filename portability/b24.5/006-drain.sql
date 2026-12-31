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
