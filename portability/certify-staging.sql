-- B24.1 read-only catalog certification. All values must be true.
SELECT
 current_database()='foodify_synthetic' AS dedicated_database,
 (SELECT count(*)=1 FROM foodify_synthetic.fd_environment WHERE singleton=1 AND purpose='synthetic-preview' AND version=1) AS marker_valid,
 (SELECT count(*)=3 FROM information_schema.tables WHERE table_schema='foodify_synthetic' AND table_name IN ('fd_workspaces','fd_sessions','fd_iam_tenants')) AS application_tables,
 (SELECT NOT rolcanlogin AND NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole AND NOT rolreplication AND NOT rolbypassrls FROM pg_roles WHERE rolname='foodify_runtime') AS runtime_no_login_or_elevation,
 has_schema_privilege('foodify_runtime','foodify_synthetic','USAGE') AND NOT has_schema_privilege('foodify_runtime','foodify_synthetic','CREATE') AS schema_least_privilege,
 has_table_privilege('foodify_runtime','foodify_synthetic.fd_environment','SELECT') AND NOT has_table_privilege('foodify_runtime','foodify_synthetic.fd_environment','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') AS marker_read_only,
 (SELECT bool_and(has_table_privilege('foodify_runtime','foodify_synthetic.'||t,'SELECT') AND has_table_privilege('foodify_runtime','foodify_synthetic.'||t,'INSERT') AND has_table_privilege('foodify_runtime','foodify_synthetic.'||t,'UPDATE') AND has_table_privilege('foodify_runtime','foodify_synthetic.'||t,'DELETE') AND NOT has_table_privilege('foodify_runtime','foodify_synthetic.'||t,'TRUNCATE,REFERENCES,TRIGGER')) FROM unnest(ARRAY['fd_workspaces','fd_sessions','fd_iam_tenants']) t) AS application_least_privilege,
 (SELECT count(*)=0 FROM foodify_synthetic.fd_workspaces) AND (SELECT count(*)=0 FROM foodify_synthetic.fd_sessions) AND (SELECT count(*)=0 FROM foodify_synthetic.fd_iam_tenants) AS empty_synthetic_database;
