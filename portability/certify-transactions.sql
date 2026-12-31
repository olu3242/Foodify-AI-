-- B24.1 real-PostgreSQL synthetic-only transaction check.
-- A nested subtransaction deliberately rolls back all inserted fixtures.
DO $cert$
DECLARE affected integer;
BEGIN
 IF current_database()<>'foodify_synthetic' OR NOT EXISTS(SELECT 1 FROM foodify_synthetic.fd_environment WHERE purpose='synthetic-preview' AND version=1) THEN
  RAISE EXCEPTION 'Wrong database';
 END IF;
 BEGIN
  INSERT INTO foodify_synthetic.fd_workspaces VALUES('b241-cert-owner',0,'{}','synthetic');
  INSERT INTO foodify_synthetic.fd_iam_tenants VALUES('b241-cert-tenant-a',0,'{}','synthetic'),('b241-cert-tenant-b',0,'{}','synthetic');
  INSERT INTO foodify_synthetic.fd_sessions VALUES('b241-cert-session','b241-cert-owner','Consumer','synthetic',4000000000);
  UPDATE foodify_synthetic.fd_iam_tenants SET revision=revision+1,state_json='{"synthetic":true}' WHERE tenant_id='b241-cert-tenant-a' AND revision=0;
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'CAS did not accept expected revision'; END IF;
  UPDATE foodify_synthetic.fd_iam_tenants SET revision=revision+1 WHERE tenant_id='b241-cert-tenant-a' AND revision=0;
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>0 THEN RAISE EXCEPTION 'CAS permitted stale revision'; END IF;
  IF (SELECT revision FROM foodify_synthetic.fd_iam_tenants WHERE tenant_id='b241-cert-tenant-b')<>0 THEN RAISE EXCEPTION 'Unexpected other-tenant modification'; END IF;
  BEGIN
   INSERT INTO foodify_synthetic.fd_sessions VALUES('b241-invalid','b241-cert-owner','Invalid persona','synthetic',4000000000);
   RAISE EXCEPTION 'Invalid persona accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
   INSERT INTO foodify_synthetic.fd_sessions VALUES('b241-orphan','b241-no-owner','Consumer','synthetic',4000000000);
   RAISE EXCEPTION 'Orphan session accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
  RAISE SQLSTATE 'FD241' USING MESSAGE='Synthetic certification rollback';
 EXCEPTION WHEN SQLSTATE 'FD241' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM foodify_synthetic.fd_workspaces WHERE owner_id='b241-cert-owner') OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_sessions WHERE token_hash='b241-cert-session') OR EXISTS(SELECT 1 FROM foodify_synthetic.fd_iam_tenants WHERE tenant_id IN('b241-cert-tenant-a','b241-cert-tenant-b')) THEN
  RAISE EXCEPTION 'Synthetic rollback failed';
 END IF;
END
$cert$;
