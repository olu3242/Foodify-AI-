-- Additional events after a drained checkpoint: resume the worker with the persisted cursor.
SET LOCAL ROLE fd243_institution;
-- unit
SELECT fd243.command('propose_workflow','b244-resume-plan');
-- unit
SELECT fd243.command('checkpoint','b244-resume-plan',NULL,NULL,NULL,0);
-- unit
SET LOCAL ROLE fd243_admin;
-- unit
SELECT fd243.command('approve_workflow','b244-resume-plan',NULL,NULL,NULL,1);
-- unit
SELECT fd243.command('handoff','b244-resume-plan',NULL,NULL,NULL,2);
-- unit
RESET ROLE;
