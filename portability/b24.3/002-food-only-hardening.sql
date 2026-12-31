-- Add explicit food-category constraint before testing; synthetic branch only.
ALTER TABLE fd243.redemptions ADD COLUMN item_category text NOT NULL DEFAULT 'food' CHECK(item_category='food');
-- unit
-- Single command boundary: transactions serialize per tenant; audit and state commit atomically.
CREATE OR REPLACE FUNCTION fd243.command(action text, obj text, x text DEFAULT NULL, y text DEFAULT NULL, cents bigint DEFAULT NULL, expected integer DEFAULT NULL) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$
DECLARE a fd243.actors; c fd243.cases; f fd243.funding; card fd243.cards; redemption fd243.redemptions; w fd243.workflow; l fd243.ledger; winner name; oldstate text; affected int;
BEGIN
 IF obj IS NULL OR length(obj) NOT BETWEEN 1 AND 80 OR obj !~ '^[a-zA-Z0-9_-]+$' THEN RAISE EXCEPTION 'Invalid object ID'; END IF;
 CASE action
 WHEN 'apply' THEN
  a:=fd243.lock_actor(ARRAY['consumer']);
  INSERT INTO fd243.cases(tenant,id,consumer) VALUES(a.tenant,obj,a.db_role);
 WHEN 'approve_case','deny_case' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  UPDATE fd243.cases SET status=CASE action WHEN 'approve_case' THEN 'approved' ELSE 'denied' END,reviewer=a.db_role WHERE tenant=a.tenant AND id=obj AND status='pending' AND consumer<>a.db_role;
  IF NOT FOUND THEN RAISE EXCEPTION 'Case not pending'; END IF;
 WHEN 'propose_funding' THEN
  a:=fd243.lock_actor(ARRAY['sponsor','foodco']);
  INSERT INTO fd243.funding(tenant,id,proposer,amount,remaining) VALUES(a.tenant,obj,a.db_role,cents,cents);
 WHEN 'approve_funding' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  UPDATE fd243.funding SET approved_by=a.db_role WHERE tenant=a.tenant AND id=obj AND approved_by IS NULL AND proposer<>a.db_role;
  IF NOT FOUND THEN RAISE EXCEPTION 'Funding not pending'; END IF;
 WHEN 'credit' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  SELECT * INTO l FROM fd243.ledger WHERE tenant=a.tenant AND id=obj;
  IF FOUND THEN
   IF l.kind='credit' AND l.case_id=x AND l.funding_id=y AND l.amount=cents THEN RETURN 'replay'; END IF;
   RAISE EXCEPTION 'Idempotency conflict';
  END IF;
  SELECT * INTO c FROM fd243.cases WHERE tenant=a.tenant AND id=x AND status='approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved case required'; END IF;
  SELECT * INTO f FROM fd243.funding WHERE tenant=a.tenant AND id=y AND approved_by IS NOT NULL;
  IF NOT FOUND OR cents IS NULL OR cents<=0 OR cents>f.remaining THEN RAISE EXCEPTION 'Approved funding insufficient'; END IF;
  UPDATE fd243.funding SET remaining=remaining-cents WHERE tenant=a.tenant AND id=y;
  INSERT INTO fd243.cards(tenant,id,holder) VALUES(a.tenant,c.consumer::text,c.consumer) ON CONFLICT(tenant,id) DO NOTHING;
  UPDATE fd243.cards SET balance=balance+cents WHERE tenant=a.tenant AND id=c.consumer::text;
  INSERT INTO fd243.ledger(tenant,id,card,kind,amount,case_id,funding_id,actor) VALUES(a.tenant,obj,c.consumer::text,'credit',cents,x,y,a.db_role);
 WHEN 'authorize_redemption' THEN
  a:=fd243.lock_actor(ARRAY['consumer']);
  IF y IS DISTINCT FROM 'food' THEN RAISE EXCEPTION 'Only food-category redemption is allowed'; END IF;
  SELECT * INTO card FROM fd243.cards WHERE tenant=a.tenant AND holder=a.db_role;
  IF NOT FOUND OR cents IS NULL OR cents<=0 OR cents>card.balance THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
  IF NOT EXISTS(SELECT 1 FROM fd243.actors WHERE tenant=a.tenant AND db_role::text=x AND persona='merchant') THEN RAISE EXCEPTION 'Merchant not eligible'; END IF;
  INSERT INTO fd243.redemptions(tenant,id,card,merchant,amount,item_category) VALUES(a.tenant,obj,card.id,x::name,cents,y);
 WHEN 'redeem' THEN
  a:=fd243.lock_actor(ARRAY['merchant']);
  SELECT * INTO redemption FROM fd243.redemptions WHERE tenant=a.tenant AND id=obj AND merchant=a.db_role;
  IF NOT FOUND THEN RAISE EXCEPTION 'Redemption unavailable'; END IF;
  IF redemption.status='completed' THEN RETURN 'replay'; END IF;
  UPDATE fd243.cards SET balance=balance-redemption.amount WHERE tenant=a.tenant AND id=redemption.card AND balance>=redemption.amount;
  IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
  INSERT INTO fd243.ledger(tenant,id,card,kind,amount,redemption_id,actor) VALUES(a.tenant,'redeem-'||obj,redemption.card,'redemption',-redemption.amount,obj,a.db_role);
  UPDATE fd243.redemptions SET status='completed' WHERE tenant=a.tenant AND id=obj;
 WHEN 'propose_workflow' THEN
  a:=fd243.lock_actor(ARRAY['ai','institution','foodco']);
  INSERT INTO fd243.workflow(tenant,id,proposer) VALUES(a.tenant,obj,a.db_role);
 WHEN 'checkpoint' THEN
  a:=fd243.lock_actor(ARRAY['ai','institution','foodco']);
  UPDATE fd243.workflow SET state='checkpointed',revision=revision+1 WHERE tenant=a.tenant AND id=obj AND proposer=a.db_role AND state='proposed' AND revision=expected;
  IF NOT FOUND THEN RAISE EXCEPTION 'Stale or invalid checkpoint'; END IF;
 WHEN 'approve_workflow' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  UPDATE fd243.workflow SET state='approved',revision=revision+1,reviewer=a.db_role WHERE tenant=a.tenant AND id=obj AND state='checkpointed' AND revision=expected AND proposer<>a.db_role;
  IF NOT FOUND THEN RAISE EXCEPTION 'Independent approval required'; END IF;
 WHEN 'handoff' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  UPDATE fd243.workflow SET state='handed_off',revision=revision+1 WHERE tenant=a.tenant AND id=obj AND state='approved' AND revision=expected;
  IF NOT FOUND THEN RAISE EXCEPTION 'Stale or unapproved handoff'; END IF;
 WHEN 'open_draw' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  INSERT INTO fd243.draws(tenant,id) VALUES(a.tenant,obj);
 WHEN 'free_entry' THEN
  a:=fd243.lock_actor(ARRAY['consumer']);
  IF cents IS DISTINCT FROM 0 OR NOT EXISTS(SELECT 1 FROM fd243.draws WHERE tenant=a.tenant AND id=obj AND state='open') THEN RAISE EXCEPTION 'Only free entries to open simulation'; END IF;
  INSERT INTO fd243.entries(tenant,draw,entrant) VALUES(a.tenant,obj,a.db_role) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS affected=ROW_COUNT; IF affected=0 THEN RETURN 'replay'; END IF;
 WHEN 'simulate_selection' THEN
  a:=fd243.lock_actor(ARRAY['admin']);
  -- Deterministic, explicitly synthetic ranking; never a real draw or credit path.
  SELECT entrant INTO winner FROM fd243.entries WHERE tenant=a.tenant AND draw=obj ORDER BY sha256(convert_to(obj||':'||entrant::text,'UTF8')),entrant LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'No entries'; END IF;
  UPDATE fd243.draws SET state='simulated_closed',selected=winner,approved_by=a.db_role WHERE tenant=a.tenant AND id=obj AND state='open';
  IF NOT FOUND THEN RAISE EXCEPTION 'Draw unavailable'; END IF;
 ELSE RAISE EXCEPTION 'Unknown command' USING ERRCODE='42501';
 END CASE;
 PERFORM fd243.log_event(a.tenant,a.db_role,action,obj);
 RETURN 'committed';
END $$;
