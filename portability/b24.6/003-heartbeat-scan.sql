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
SET LOCAL ROLE fd246_monitor_a;
-- unit
SELECT fd246.scan();
-- unit
SET LOCAL ROLE fd246_monitor_b;
-- unit
SELECT fd246.scan();
-- unit
RESET ROLE;
