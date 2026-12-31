-- B24.1: run only after independently confirming a new isolated synthetic database.
-- Migration role only; no password, LOGIN, or production connection is provisioned here.
DO $guard$
BEGIN
 IF current_database() <> 'foodify_synthetic' THEN
  RAISE EXCEPTION 'Not the isolated Foodify staging database';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM foodify_synthetic.fd_environment WHERE singleton=1 AND purpose='synthetic-preview' AND version=1) THEN
  RAISE EXCEPTION 'Missing synthetic marker';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='foodify_runtime') THEN
  RAISE EXCEPTION 'Runtime role already exists; review manually';
 END IF;
END
$guard$;
CREATE ROLE foodify_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA foodify_synthetic TO foodify_runtime;
GRANT SELECT ON foodify_synthetic.fd_environment TO foodify_runtime;
GRANT SELECT, INSERT, UPDATE, DELETE ON foodify_synthetic.fd_workspaces, foodify_synthetic.fd_sessions, foodify_synthetic.fd_iam_tenants TO foodify_runtime;
-- Database login must be provisioned separately after IdP approval.
