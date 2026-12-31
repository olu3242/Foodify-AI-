# B24 portability boundary — not activated

The existing Sites backend and D1 data are authoritative. This adapter is intentionally not exposed on the Vercel staging deployment. It is locally tested using a signed-token fixture and a database contract harness, not a real PostgreSQL instance or hosted identity provider.

## Future deployment runbook

1. Confirm the private repository and a protected Preview project. Require the synthetic certification checks on pull requests. Do not promote the static preview or run production migrations.
2. Provision an isolated synthetic PostgreSQL database; apply schema.sql as a migration role after independently identifying the database. Ensure an application role has no DDL rights; allow only the schema and tables specified by the SQL contract. Configure TLS and server-only connection values via Vercel secrets. Do not copy existing tenant data or MFA seeds.
3. Enroll a separate identity provider application for the synthetic API. Use verified-email, short-lived RS256 access tokens with a single dedicated audience, signed by a pinned public JWK. Establish key rotation and revocation procedures; do not reuse Sites platform headers. Authenticate via actual independent identities; configure an approved owner email and a distinct MFA encryption key server-side.
4. Connect a PostgreSQL query function (parameterized query, rows and affected row count), verify marker, and bind createPortableHandler only to a protected preview. Runtime must supply environment=preview, mode=synthetic-preview and canonical origin. Production fails closed independently of the caller.
5. Integrate client token acquisition and step-up, verify invitation replay, role/tenant isolation, audit, ledger CAS, backup/restore, and hosted desktop/Android certification. Never declare B08.1 complete based on local fixtures.
6. Confirm no live funding, prizes, AI model calls, or actual food allocation. Stop and roll back on any failure.

The portable build script emits only static review assets; health.json is static deployment metadata, not database or API health.

## B24.1 cloud activation checkpoint
- Apply schema.sql only to a verified empty dedicated database, followed by activate-staging.sql as migration owner. The runtime group deliberately has NOLOGIN. Do not create a shared privileged login.
- Run certify-staging.sql to check marker, isolation-by-database, catalog privileges, and empty fixtures. A catalog pass is not a tenant-isolation or hosted persona certification.
- Real identity provider, separate server-only runtime credential, protected runtime binding, backup/restore drill and independent desktop/Android sign-ins are still required. B08.1 remains HOLD. No production release path is enabled.
- Run certify-transactions.sql on the dedicated staging database to exercise a successful and a stale compare-and-swap, independent tenant-row revisions, persona constraint, foreign-key constraint and rollback. This is a migration-role SQL check, not independent identity certification.

## B24.2 protected connectivity boundary
The existing governed Foodify identity host remains authoritative. No external IdP migration or runtime identity/tenant activation is authorized. B24.2 adds a dedicated marker-only database login (separate from foodify_runtime, which stays NOLOGIN), default read-only transactions, no access to the three application tables, no DDL, and no runtime-role membership. Configure only the Vercel Preview environment variables FD_NEON_PROBE_URL (sensitive, TLS verify-full) and FD_CONNECTIVITY_MODE=synthetic-readonly. Never use migration credentials. The protected runtime build serves public static assets from vercel-runtime/public and exposes GET /api/connectivity only; any non-preview environment, missing/incorrect configuration, database marker or privilege mismatch fails closed. The endpoint reports only generic status and booleans. It does not expose or transfer any business state, issue identity tokens or perform mutations. Test with node tests/connectivity-e2e.mjs. The existing application API remains disabled; B08.1 remains HOLD. CI checks out the event ref, then rejects any SHA mismatch before running tests.
