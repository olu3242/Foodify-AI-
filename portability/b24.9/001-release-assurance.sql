-- Additive synthetic sandbox only. Previous checkpoint, source data and production gate are preserved.
DO $$ BEGIN
 IF current_database()<>'foodify_synthetic' OR current_user<>'foodify_migrator'
 OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1)
 OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions) OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants)
 OR EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')
 OR EXISTS(SELECT 1 FROM fd247.policy WHERE retry_enabled)
 OR EXISTS(SELECT 1 FROM fd247.tickets WHERE state='pending')
 OR NOT EXISTS(SELECT 1 FROM fd248.restore_evidence WHERE production_gate='HOLD')
 THEN RAISE EXCEPTION 'Isolated B24.8 fixture required';END IF;
END $$;
-- unit
CREATE SCHEMA fd249 AUTHORIZATION foodify_migrator;
-- unit
REVOKE ALL ON SCHEMA fd249 FROM PUBLIC;
-- unit
CREATE TABLE fd249.restores(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),tables_checked int NOT NULL CHECK(tables_checked>0),rows_checked bigint NOT NULL CHECK(rows_checked>0),foreign_keys_checked int NOT NULL CHECK(foreign_keys_checked>0),elapsed_ms bigint NOT NULL CHECK(elapsed_ms>=0),manifest_digest text NOT NULL CHECK(manifest_digest~'^[a-f0-9]{64}$'),invalid_fk_denied boolean NOT NULL CHECK(invalid_fk_denied),production_gate text NOT NULL CHECK(production_gate='HOLD'));
-- unit
CREATE TABLE fd249.packages(tenant text NOT NULL,id text NOT NULL CHECK(id~'^synthetic-[a-z0-9-]{1,60}$'),proposer name NOT NULL,state text NOT NULL CHECK(state IN ('proposed','synthetic_certified','rejected')),reviewer name,restore_id bigint REFERENCES fd249.restores(id),created_at timestamptz NOT NULL DEFAULT clock_timestamp(),reviewed_at timestamptz,production_gate text NOT NULL CHECK(production_gate='HOLD'),PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,proposer) REFERENCES fd243.actors(tenant,db_role),FOREIGN KEY(tenant,reviewer) REFERENCES fd243.actors(tenant,db_role),CHECK(reviewer IS DISTINCT FROM proposer),CHECK((state='proposed')=(reviewer IS NULL)),CHECK((state='synthetic_certified')=(restore_id IS NOT NULL)));
-- unit
CREATE TABLE fd249.acceptance(tenant text NOT NULL,package_id text NOT NULL,persona text NOT NULL CHECK(persona IN ('consumer','sponsor','foodco','merchant','institution','ai','admin')),actor name NOT NULL,attested_at timestamptz NOT NULL DEFAULT clock_timestamp(),kind text NOT NULL CHECK(kind='synthetic_role_fixture'),PRIMARY KEY(tenant,package_id,persona),FOREIGN KEY(tenant,package_id) REFERENCES fd249.packages(tenant,id),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
CREATE TABLE fd249.decision_audit(tenant text NOT NULL,id bigint GENERATED ALWAYS AS IDENTITY,package_id text NOT NULL,actor name NOT NULL,action text NOT NULL CHECK(action IN ('propose','attest','certify_synthetic','reject')),at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant,id),FOREIGN KEY(tenant,package_id) REFERENCES fd249.packages(tenant,id),FOREIGN KEY(tenant,actor) REFERENCES fd243.actors(tenant,db_role));
-- unit
-- Genuine relational copy in transaction-scoped temporary tables. Source tables remain unchanged.
-- Copies all check/unique/index/identity definitions, then reconstructs every foreign key to the temporary targets.
CREATE FUNCTION fd249.rehearse_relational_restore() RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,fd249 AS $$
DECLARE t record;f record;start_at timestamptz:=clock_timestamp();src jsonb;dst jsonb;n bigint:=0;nt int:=0;nf int:=0;proof jsonb:='[]'::jsonb;def text;target text;ref text;tempname text;denied boolean:=false;result bigint;
BEGIN
 IF current_user<>'foodify_migrator' OR session_user<>'foodify_migrator' THEN RAISE EXCEPTION 'Migrator only' USING ERRCODE='42501';END IF;
 FOR t IN SELECT ns.nspname,c.relname FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace WHERE c.relkind='r' AND ns.nspname IN ('fd243','fd244','fd245','fd246','fd247','fd248') ORDER BY ns.nspname,c.relname LOOP
 EXECUTE format('LOCK TABLE %I.%I IN SHARE MODE',t.nspname,t.relname);
 END LOOP;
 FOR t IN SELECT ns.nspname,c.relname FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace WHERE c.relkind='r' AND ns.nspname IN ('fd243','fd244','fd245','fd246','fd247','fd248') ORDER BY ns.nspname,c.relname LOOP
 tempname:='fd249_r_'||t.nspname||'_'||t.relname;
 EXECUTE format('CREATE TEMP TABLE %I (LIKE %I.%I INCLUDING ALL) ON COMMIT DROP',tempname,t.nspname,t.relname);
 EXECUTE format('INSERT INTO pg_temp.%I OVERRIDING SYSTEM VALUE SELECT * FROM %I.%I',tempname,t.nspname,t.relname);
 EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text),''[]''::jsonb) FROM %I.%I x',t.nspname,t.relname) INTO src;
 EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text),''[]''::jsonb) FROM pg_temp.%I x',tempname) INTO dst;
 IF src IS DISTINCT FROM dst THEN RAISE EXCEPTION 'Restore digest mismatch';END IF;
 nt:=nt+1;n:=n+jsonb_array_length(src);proof:=proof||jsonb_build_array(jsonb_build_array(t.nspname||'.'||t.relname,jsonb_array_length(src),encode(sha256(convert_to(src::text,'UTF8')),'hex')));
 END LOOP;
 FOR f IN SELECT s.nspname sc,c.relname tab,rns.nspname rsc,rc.relname rtab,k.conname,pg_get_constraintdef(k.oid) definition FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace s ON s.oid=c.relnamespace JOIN pg_class rc ON rc.oid=k.confrelid JOIN pg_namespace rns ON rns.oid=rc.relnamespace WHERE k.contype='f' AND s.nspname IN ('fd243','fd244','fd245','fd246','fd247','fd248') ORDER BY s.nspname,c.relname,k.conname LOOP
 IF f.rsc NOT IN ('fd243','fd244','fd245','fd246','fd247','fd248') THEN RAISE EXCEPTION 'Unexpected external FK';END IF;
 target:=format('REFERENCES %I.%I',f.rsc,f.rtab);ref:=format('REFERENCES pg_temp.%I','fd249_r_'||f.rsc||'_'||f.rtab);
 IF position(target in f.definition)=0 THEN RAISE EXCEPTION 'Foreign key rewrite failed: %',f.definition;END IF;
 def:=replace(f.definition,target,ref);
 EXECUTE format('ALTER TABLE pg_temp.%I ADD CONSTRAINT %I %s','fd249_r_'||f.sc||'_'||f.tab,f.conname,def);nf:=nf+1;
 END LOOP;
 BEGIN
 UPDATE pg_temp.fd249_r_fd245_receipts SET seq=999999999 WHERE ctid=(SELECT ctid FROM pg_temp.fd249_r_fd245_receipts LIMIT 1);
 RAISE EXCEPTION 'Invalid restored FK accepted' USING ERRCODE='XX000';
 EXCEPTION WHEN foreign_key_violation THEN denied:=true;END;
 INSERT INTO fd249.restores(tables_checked,rows_checked,foreign_keys_checked,elapsed_ms,manifest_digest,invalid_fk_denied,production_gate) VALUES(nt,n,nf,round(extract(epoch FROM clock_timestamp()-start_at)*1000)::bigint,encode(sha256(convert_to(proof::text,'UTF8')),'hex'),denied,'HOLD') RETURNING id INTO result;
 RETURN result;
END $$;
-- unit
CREATE FUNCTION fd249.propose(package text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd249 AS $$
DECLARE a fd243.actors;BEGIN
 a:=fd243.actor();IF a.persona<>'ai' THEN RAISE EXCEPTION 'AI proposer required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 IF (SELECT count(*) FROM fd249.packages WHERE tenant=a.tenant AND state='proposed')>=5 THEN RAISE EXCEPTION 'Bounded proposal queue';END IF;
 INSERT INTO fd249.packages(tenant,id,proposer,state,production_gate) VALUES(a.tenant,package,a.db_role,'proposed','HOLD');
 INSERT INTO fd249.decision_audit(tenant,package_id,actor,action) VALUES(a.tenant,package,a.db_role,'propose');RETURN 'proposed';
END $$;
-- unit
CREATE FUNCTION fd249.attest(package text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd249 AS $$
DECLARE a fd243.actors;p fd249.packages;BEGIN
 a:=fd243.actor();PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO p FROM fd249.packages WHERE tenant=a.tenant AND id=package FOR UPDATE;
 IF NOT FOUND OR p.state<>'proposed' THEN RAISE EXCEPTION 'Package unavailable' USING ERRCODE='42501';END IF;
 INSERT INTO fd249.acceptance VALUES(a.tenant,package,a.persona,a.db_role,clock_timestamp(),'synthetic_role_fixture');
 INSERT INTO fd249.decision_audit(tenant,package_id,actor,action) VALUES(a.tenant,package,a.db_role,'attest');RETURN a.persona;
END $$;
-- unit
CREATE FUNCTION fd249.review(package text,decision text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fd249 AS $$
DECLARE a fd243.actors;p fd249.packages;r fd249.restores;BEGIN
 a:=fd243.actor();IF a.persona<>'admin' THEN RAISE EXCEPTION 'Human administrator required' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM fd243.tenants WHERE id=a.tenant AND gate='HOLD' FOR UPDATE;
 SELECT * INTO p FROM fd249.packages WHERE tenant=a.tenant AND id=package FOR UPDATE;
 IF NOT FOUND OR p.proposer=a.db_role OR p.state<>'proposed' THEN RAISE EXCEPTION 'Package review denied' USING ERRCODE='42501';END IF;
 IF decision='certify_synthetic' THEN
 SELECT * INTO r FROM fd249.restores ORDER BY id DESC LIMIT 1;
 IF (SELECT count(*) FROM fd249.acceptance WHERE tenant=a.tenant AND package_id=package)<>7 OR r.id IS NULL OR NOT r.invalid_fk_denied
 OR NOT EXISTS(SELECT 1 FROM fd248.runbooks WHERE tenant=a.tenant AND scenario='worker_failover' AND status='verified')
 OR NOT EXISTS(SELECT 1 FROM fd248.runbooks WHERE tenant=a.tenant AND scenario='upstream_outage' AND status='verified')
 OR EXISTS(SELECT 1 FROM fd246.incidents WHERE tenant=a.tenant AND state<>'resolved')
 OR EXISTS(SELECT 1 FROM fd247.policy WHERE tenant=a.tenant AND retry_enabled)
 OR EXISTS(SELECT 1 FROM fd247.tickets WHERE tenant=a.tenant AND state='pending')
 OR EXISTS(SELECT 1 FROM fd244.outbox x LEFT JOIN fd244.inbox y USING(tenant,seq) WHERE x.tenant=a.tenant AND y.seq IS NULL)
 OR EXISTS(SELECT 1 FROM fd245.partitions x WHERE x.tenant=a.tenant AND (x.mode<>'running' OR x.cursor_seq<>(SELECT count(*) FROM fd245.bus WHERE tenant=a.tenant)))
 OR EXISTS(SELECT 1 FROM fd245.leases WHERE tenant=a.tenant AND status='active') THEN RAISE EXCEPTION 'Synthetic evidence incomplete';END IF;
 UPDATE fd249.packages SET state='synthetic_certified',reviewer=a.db_role,restore_id=r.id,reviewed_at=clock_timestamp() WHERE tenant=a.tenant AND id=package;
 ELSIF decision='reject' THEN UPDATE fd249.packages SET state='rejected',reviewer=a.db_role,reviewed_at=clock_timestamp() WHERE tenant=a.tenant AND id=package;
 ELSE RAISE EXCEPTION 'Production release override prohibited' USING ERRCODE='42501';END IF;
 INSERT INTO fd249.decision_audit(tenant,package_id,actor,action) VALUES(a.tenant,package,a.db_role,decision);RETURN decision;
END $$;
-- unit
DO $$ DECLARE t text;BEGIN
 FOREACH t IN ARRAY ARRAY['restores','packages','acceptance','decision_audit'] LOOP
 EXECUTE format('ALTER TABLE fd249.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('ALTER TABLE fd249.%I FORCE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE POLICY migrator_only ON fd249.%I TO foodify_migrator USING(true) WITH CHECK(true)',t);
 END LOOP;
END $$;
-- unit
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fd249 FROM PUBLIC;
-- unit
REVOKE ALL ON ALL TABLES IN SCHEMA fd249 FROM PUBLIC;
-- unit
GRANT USAGE ON SCHEMA fd249 TO fd243_consumer,fd243_sponsor,fd243_foodco,fd243_merchant,fd243_institution,fd243_ai,fd243_admin,fd243_other,fd246_admin_b;
-- unit
GRANT EXECUTE ON FUNCTION fd249.propose(text) TO fd243_ai;
-- unit
GRANT EXECUTE ON FUNCTION fd249.attest(text) TO fd243_consumer,fd243_sponsor,fd243_foodco,fd243_merchant,fd243_institution,fd243_ai,fd243_admin,fd243_other,fd246_admin_b;
-- unit
GRANT EXECUTE ON FUNCTION fd249.review(text,text) TO fd243_admin,fd246_admin_b;
