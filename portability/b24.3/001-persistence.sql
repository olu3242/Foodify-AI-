-- B24.3 branch-only synthetic migration. Run as the dedicated migrator.
-- Each unit separated for the migration transaction runner.
DO $guard$ BEGIN
 IF current_database() <> 'foodify_synthetic' OR current_user <> 'foodify_migrator'
 OR NOT EXISTS (SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS (SELECT 1 FROM foodify_synthetic.fd_workspaces)
 OR EXISTS (SELECT 1 FROM foodify_synthetic.fd_sessions)
 OR EXISTS (SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 THEN RAISE EXCEPTION 'Not an empty synthetic staging database'; END IF;
END $guard$;
-- unit
CREATE SCHEMA fd243 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd243 FROM PUBLIC;
-- unit
DO $roles$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['fd243_consumer','fd243_sponsor','fd243_foodco','fd243_merchant','fd243_institution','fd243_ai','fd243_admin','fd243_other'] LOOP
  EXECUTE format('CREATE ROLE %I NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',r);
  EXECUTE format('GRANT %I TO foodify_migrator',r);
  EXECUTE format('GRANT USAGE ON SCHEMA fd243 TO %I',r);
 END LOOP;
END $roles$;
-- unit
CREATE TABLE fd243.tenants(id text PRIMARY KEY CHECK(id LIKE 'synthetic-%'),gate text NOT NULL DEFAULT 'HOLD' CHECK(gate='HOLD'));
-- unit
CREATE TABLE fd243.actors(db_role name PRIMARY KEY,tenant text NOT NULL REFERENCES fd243.tenants(id),
 persona text NOT NULL CHECK(persona IN ('consumer','sponsor','foodco','merchant','institution','ai','admin')),
 UNIQUE(tenant,db_role));
-- unit
CREATE TABLE fd243.cases(tenant text NOT NULL, id text NOT NULL, consumer name NOT NULL, status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','denied')), reviewer name,
 PRIMARY KEY(tenant,id), FOREIGN KEY(tenant,consumer) REFERENCES fd243.actors(tenant,db_role),
 FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),
 CHECK((status='pending')=(reviewer IS NULL)),CHECK(reviewer IS DISTINCT FROM consumer));
-- unit
CREATE TABLE fd243.funding(tenant text NOT NULL,id text NOT NULL,proposer name NOT NULL, amount bigint NOT NULL CHECK(amount BETWEEN 1 AND 10000000), remaining bigint NOT NULL CHECK(remaining BETWEEN 0 AND amount), approved_by name,
 PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,approved_by) REFERENCES fd243.actors(tenant,db_role),CHECK(approved_by IS DISTINCT FROM proposer));
-- unit
CREATE TABLE fd243.cards(tenant text NOT NULL,id text NOT NULL,holder name NOT NULL, balance bigint NOT NULL DEFAULT 0 CHECK(balance>=0),
 PRIMARY KEY(tenant,id),UNIQUE(tenant,holder),FOREIGN KEY(tenant,holder) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd243.redemptions(tenant text NOT NULL,id text NOT NULL,card text NOT NULL,merchant name NOT NULL,amount bigint NOT NULL CHECK(amount BETWEEN 1 AND 10000000),status text NOT NULL DEFAULT 'authorized' CHECK(status IN ('authorized','completed')), PRIMARY KEY(tenant,id),
 FOREIGN KEY(tenant,card) REFERENCES fd243.cards(tenant,id), FOREIGN KEY(tenant,merchant) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd243.ledger(tenant text NOT NULL,id text NOT NULL,card text NOT NULL,kind text NOT NULL CHECK(kind IN ('credit','redemption')), amount bigint NOT NULL CHECK(amount BETWEEN -10000000 AND 10000000 AND amount<>0),
 case_id text, funding_id text, redemption_id text, actor name NOT NULL, PRIMARY KEY(tenant,id),UNIQUE(tenant,case_id),UNIQUE(tenant,redemption_id),
 FOREIGN KEY(tenant,card) REFERENCES fd243.cards(tenant,id),FOREIGN KEY(tenant,case_id) REFERENCES fd243.cases(tenant,id),FOREIGN KEY(tenant,funding_id) REFERENCES fd243.funding(tenant,id),FOREIGN KEY(tenant,redemption_id) REFERENCES fd243.redemptions(tenant,id),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role),
 CHECK((kind='credit' AND amount>0 AND case_id IS NOT NULL AND funding_id IS NOT NULL AND redemption_id IS NULL) OR (kind='redemption' AND amount<0 AND case_id IS NULL AND funding_id IS NULL AND redemption_id IS NOT NULL)));
-- unit
CREATE TABLE fd243.workflow(tenant text NOT NULL,id text NOT NULL, proposer name NOT NULL, revision integer NOT NULL DEFAULT 0 CHECK(revision>=0), state text NOT NULL DEFAULT 'proposed' CHECK(state IN ('proposed','checkpointed','approved','handed_off')), reviewer name,
 PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),CHECK(reviewer IS DISTINCT FROM proposer),CHECK((state IN ('approved','handed_off'))=(reviewer IS NOT NULL)));
-- unit
CREATE TABLE fd243.draws(tenant text NOT NULL,id text NOT NULL, state text NOT NULL DEFAULT 'open' CHECK(state IN ('open','simulated_closed')), selected name, approved_by name,
 PRIMARY KEY(tenant,id), FOREIGN KEY(tenant,selected) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,approved_by) REFERENCES fd243.actors(tenant,db_role),
 CHECK((state='simulated_closed')=(selected IS NOT NULL AND approved_by IS NOT NULL)));
-- unit
CREATE TABLE fd243.entries(tenant text NOT NULL,draw text NOT NULL,entrant name NOT NULL,fee_cents integer NOT NULL DEFAULT 0 CHECK(fee_cents=0),PRIMARY KEY(tenant,draw,entrant),
 FOREIGN KEY(tenant,draw) REFERENCES fd243.draws(tenant,id),FOREIGN KEY(tenant,entrant) REFERENCES fd243.actors(tenant,db_role));
-- unit
ALTER TABLE fd243.draws ADD CONSTRAINT selected_must_be_entrant FOREIGN KEY(tenant,id,selected) REFERENCES fd243.entries(tenant,draw,entrant);
-- unit
CREATE TABLE fd243.audit(tenant text NOT NULL REFERENCES fd243.tenants(id),seq bigint NOT NULL CHECK(seq>0),actor name NOT NULL,action text NOT NULL, object_id text NOT NULL, previous_hash text NOT NULL, hash text NOT NULL, PRIMARY KEY(tenant,seq),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
-- Runtime principals are database roles, not caller-supplied tenant IDs or mutable app GUCs.
CREATE FUNCTION fd243.actor() RETURNS fd243.actors LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$
DECLARE a fd243.actors; r name;
BEGIN
 r:=CASE WHEN current_setting('role')='none' THEN session_user::name ELSE current_setting('role')::name END;
 SELECT * INTO a FROM fd243.actors WHERE db_role=r;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown actor' USING ERRCODE='42501'; END IF;
 RETURN a;
END $$;
-- unit
CREATE FUNCTION fd243.lock_actor(allowed text[]) RETURNS fd243.actors LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$
DECLARE a fd243.actors;
BEGIN
 a:=fd243.actor();
 IF NOT a.persona=ANY(allowed) THEN RAISE EXCEPTION 'Persona denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic gate missing'; END IF;
 RETURN a;
END $$;
-- unit
CREATE FUNCTION fd243.log_event(t text,r name,act text,obj text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$
DECLARE n bigint; prev text; h text;
BEGIN
 SELECT seq,hash INTO n,prev FROM fd243.audit WHERE tenant=t ORDER BY seq DESC LIMIT 1;
 n:=coalesce(n,0)+1;prev:=coalesce(prev,'GENESIS');
 h:=encode(sha256(convert_to(jsonb_build_array(t,n,r,act,obj,prev)::text,'UTF8')),'hex');
 INSERT INTO fd243.audit VALUES(t,n,r,act,obj,prev,h);
END $$;
-- unit
-- Single command boundary: transactions serialize per tenant; audit and state commit atomically.
CREATE FUNCTION fd243.command(action text, obj text, x text DEFAULT NULL, y text DEFAULT NULL, cents bigint DEFAULT NULL, expected integer DEFAULT NULL) RETURNS text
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
  SELECT * INTO card FROM fd243.cards WHERE tenant=a.tenant AND holder=a.db_role;
  IF NOT FOUND OR cents IS NULL OR cents<=0 OR cents>card.balance THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
  IF NOT EXISTS(SELECT 1 FROM fd243.actors WHERE tenant=a.tenant AND db_role=x::name AND persona='merchant') THEN RAISE EXCEPTION 'Merchant not eligible'; END IF;
  INSERT INTO fd243.redemptions(tenant,id,card,merchant,amount) VALUES(a.tenant,obj,card.id,x::name,cents);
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
-- unit
-- Narrow read permissions via RLS, no direct writes; privileged migration owner remains trusted.
CREATE FUNCTION fd243.tenant_scope() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$ SELECT (fd243.actor()).tenant $$;
-- unit
CREATE FUNCTION fd243.role_scope() RETURNS name LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$ SELECT (fd243.actor()).db_role $$;
-- unit
CREATE FUNCTION fd243.persona_scope() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fd243 AS $$ SELECT (fd243.actor()).persona $$;
-- unit
DO $rls$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['tenants','actors','cases','funding','cards','redemptions','ledger','workflow','draws','entries','audit'] LOOP
 EXECUTE format('ALTER TABLE fd243.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd243.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd243.%I TO foodify_migrator USING (true) WITH CHECK (true)',t);
 END LOOP;
END $rls$;
-- unit
CREATE POLICY case_read ON fd243.cases FOR SELECT USING(tenant=fd243.tenant_scope() AND (consumer=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY funding_read ON fd243.funding FOR SELECT USING(tenant=fd243.tenant_scope() AND (proposer=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY card_read ON fd243.cards FOR SELECT USING(tenant=fd243.tenant_scope() AND (holder=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY redemption_read ON fd243.redemptions FOR SELECT USING(tenant=fd243.tenant_scope() AND (merchant=fd243.role_scope() OR card=fd243.role_scope()::text OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY ledger_read ON fd243.ledger FOR SELECT USING(tenant=fd243.tenant_scope() AND (card=fd243.role_scope()::text OR actor=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY workflow_read ON fd243.workflow FOR SELECT USING(tenant=fd243.tenant_scope() AND (proposer=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY draw_read ON fd243.draws FOR SELECT USING(tenant=fd243.tenant_scope() AND fd243.persona_scope()='admin');
-- unit
CREATE POLICY entry_read ON fd243.entries FOR SELECT USING(tenant=fd243.tenant_scope() AND (entrant=fd243.role_scope() OR fd243.persona_scope()='admin'));
-- unit
CREATE POLICY audit_read ON fd243.audit FOR SELECT USING(tenant=fd243.tenant_scope() AND fd243.persona_scope()='admin');
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd243 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd243 FROM PUBLIC;
-- unit
DO $grants$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['fd243_consumer','fd243_sponsor','fd243_foodco','fd243_merchant','fd243_institution','fd243_ai','fd243_admin','fd243_other'] LOOP
 EXECUTE format('GRANT SELECT ON fd243.cases,fd243.funding,fd243.cards,fd243.redemptions,fd243.ledger,fd243.workflow,fd243.draws,fd243.entries,fd243.audit TO %I',r);
 EXECUTE format('GRANT EXECUTE ON FUNCTION fd243.command(text,text,text,text,bigint,integer),fd243.tenant_scope(),fd243.role_scope(),fd243.persona_scope() TO %I',r);
 END LOOP;
END $grants$;
-- unit
INSERT INTO fd243.tenants(id) VALUES('synthetic-a'),('synthetic-b');
-- unit
INSERT INTO fd243.actors VALUES ('fd243_consumer','synthetic-a','consumer'),('fd243_sponsor','synthetic-a','sponsor'),('fd243_foodco','synthetic-a','foodco'),('fd243_merchant','synthetic-a','merchant'),('fd243_institution','synthetic-a','institution'),('fd243_ai','synthetic-a','ai'),('fd243_admin','synthetic-a','admin'),('fd243_other','synthetic-b','consumer');
