#!/usr/bin/env bash
# Runs ONLY against a disposable loopback PostgreSQL 17 CI service.
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator ]] || { echo 'Refusing non-CI database'; exit 1; }
[[ "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Explicit disposable fixture required'; exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM pg_namespace WHERE nspname IN ('fd243','foodify_synthetic')")" == 0 ]] || { echo 'Refusing non-empty fixture'; exit 1; }
"${psql[@]}" -f portability/schema.sql
"${psql[@]}" -1 -f portability/b24.3/001-persistence.sql
"${psql[@]}" -1 -f portability/b24.3/002-food-only-hardening.sql
"${psql[@]}" -1 -f portability/b24.3/003-certify.sql
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
redeem() { "${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd243_merchant; SELECT fd243.command('redeem','$1'); COMMIT;"; }
set +e
redeem redemption-a >"$tmp/a" 2>&1 & a=$!
redeem redemption-b >"$tmp/b" 2>&1 & b=$!
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
[[ "$sa" == 0 && "$sb" != 0 || "$sa" != 0 && "$sb" == 0 ]]
grep -qx committed "$tmp/a" "$tmp/b" || grep -q '^committed$' "$tmp/a" "$tmp/b"
grep -q 'Insufficient balance' "$tmp/a" "$tmp/b"
"${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd243_consumer; SELECT fd243.command('authorize_redemption','redemption-c','fd243_merchant','food',2000); COMMIT;"
redeem redemption-c >"$tmp/c1" 2>&1 & c1=$!
redeem redemption-c >"$tmp/c2" 2>&1 & c2=$!
wait "$c1"; wait "$c2"
[[ "$(cat "$tmp/c1" "$tmp/c2" | sort | tr '\n' ' ')" == 'committed replay ' ]]
# The same reconcile query runs in hosted certification. Validate core balances, hashes and policies.
"${psql[@]}" -f portability/b24.3/004-reconcile.sql
"${psql[@]}" -c "DO \$\$ BEGIN
 IF (SELECT balance FROM fd243.cards)<>1000 OR (SELECT sum(amount) FROM fd243.ledger)<>1000
 OR (SELECT count(*) FROM fd243.ledger)<>3 OR (SELECT count(*) FROM fd243.redemptions WHERE status='completed')<>2
 OR (SELECT count(*) FROM fd243.audit)<>22 OR (SELECT count(*) FROM fd243.tenants WHERE gate='HOLD')<>2
 OR has_schema_privilege('foodify_runtime','fd243','USAGE') OR has_schema_privilege('foodify_connectivity_probe','fd243','USAGE')
 THEN RAISE EXCEPTION 'Persistence integrity failure'; END IF;
 IF EXISTS(SELECT 1 FROM (SELECT *,lag(hash,1,'GENESIS') OVER(PARTITION BY tenant ORDER BY seq) prev,row_number() OVER(PARTITION BY tenant ORDER BY seq) rn FROM fd243.audit) a WHERE previous_hash<>prev OR seq<>rn OR hash<>encode(sha256(convert_to(jsonb_build_array(tenant,seq,actor,action,object_id,previous_hash)::text,'UTF8')),'hex')) THEN RAISE EXCEPTION 'Audit integrity failure'; END IF;
 END \$\$;"
echo 'PASS: real PostgreSQL roles, approval, RLS, ledger rollback, concurrent spending, replay, audit, gate.'
