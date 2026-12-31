# Foodify AI B24.1 — synthetic sandbox
Sanitized public source snapshot, explicitly authorized. No actual account or tenant data. The original governed Sites deployment remains authoritative. Production activation HOLD; no operational backend is enabled on Vercel.
- Run `node --experimental-sqlite tests/iam-e2e.mjs` and `node --experimental-sqlite tests/portability-e2e.mjs`; see .github/workflows/synthetic-certification.yml for the full test suite.
- Run `node scripts/build-portable.mjs` to regenerate the static Vercel review; set root directory to vercel-preview, build/install commands empty, output directory ".". Use staging only with Vercel Authentication.
- See portability/README.md for the fail-closed future API, isolated schema and migration runbook. No live IdP, database, credentials, tenant records, MFA seeds or production integration included.
- Sites packaging requires authorized local hosting manifest and host-managed secrets; do not commit them.
- B24.1 dedicated PostgreSQL migration and rollback-safe certification scripts live in portability/. The runtime group is NOLOGIN. Hosted API activation and independent seven-persona certification remain blocked; never promote this synthetic review.
