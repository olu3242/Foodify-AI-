-- 64 invented, free food-access case submissions, 32 per synthetic tenant.
SET LOCAL ROLE fd243_consumer;
-- unit
DO $$ DECLARE i int;BEGIN FOR i IN 1..32 LOOP PERFORM fd243.command('apply','perf-a-'||i);END LOOP;END $$;
-- unit
SET LOCAL ROLE fd243_other;
-- unit
DO $$ DECLARE i int;BEGIN FOR i IN 1..32 LOOP PERFORM fd243.command('apply','perf-b-'||i);END LOOP;END $$;
-- unit
RESET ROLE;
