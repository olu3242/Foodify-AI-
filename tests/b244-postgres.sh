#!/usr/bin/env bash
# Only the same disposable loopback database that passed B24.3.
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database'; exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd243.audit")" == 22 ]]
[[ "$("${psql[@]}" -c "SELECT to_regnamespace('fd244') IS NULL")" == t ]]
for path in 001-event-sync 002-operational-projection 003-certify; do "${psql[@]}" -1 -f "portability/b24.4/$path.sql"; done
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
claim() { "${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd244_worker_a; SELECT seq,lease_token,envelope_hash FROM fd244.claim(120); COMMIT;"; }
claim >"$tmp/a" & a=$!
claim >"$tmp/b" & b=$!
wait "$a";wait "$b"
[[ "$(cat "$tmp/a" "$tmp/b" | wc -l | tr -d ' ')" == 1 ]]
IFS='|' read -r seq token proof < <(cat "$tmp/a" "$tmp/b")
[[ "$seq" == 3 && "$token" =~ ^[a-f0-9-]{36}$ && "$proof" =~ ^[a-f0-9]{64}$ ]]
# Actual independent database transactions, with no credential or lease output.
"${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd244_worker_b; DO \$\$ BEGIN BEGIN PERFORM fd244.complete($seq,'$token'::uuid,'$proof'); RAISE EXCEPTION 'cross tenant ACK' USING ERRCODE='XX000'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END \$\$; COMMIT;"
[[ "$("${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd244_worker_a; SELECT fd244.complete($seq,'$token'::uuid,'$proof'); SELECT fd244.complete($seq,'$token'::uuid,'$proof'); COMMIT;")" == $'committed\nreplay' ]]
"${psql[@]}" -1 -f portability/b24.4/004-drain.sql
"${psql[@]}" -1 -f portability/b24.4/005-resume.sql
"${psql[@]}" -1 -f portability/b24.4/004-drain.sql
q="$(sed '$s/;[[:space:]]*$//' portability/b24.4/006-reconcile.sql)"
[[ "$("${psql[@]}" -c "SELECT source_events=27 AND outbox_events=27 AND projected_events=27 AND synthetic_notification_intents=7 AND applied_events=27 AND outstanding_events=0 AND human_retry_reviews=1 AND approved_imports=1 AND denied_imports=1 AND shadow_records=1 AND source_outbox_match AND inbox_matches AND checkpoints_match AND notification_intents_match AND imports_match AND projection_totals_match AND projection_total=27 AND forced_rls_tables=10 AND existing_runtime_denied AND gate_hold FROM ($q) cert")" == t ]]
[[ "$("${psql[@]}" -c "SELECT (SELECT sum(balance) FROM fd243.cards)=1000 AND (SELECT sum(amount) FROM fd243.ledger)=1000 AND (SELECT count(*) FROM fd243.ledger)=3 AND (SELECT state FROM fd243.workflow WHERE id='b244-resume-plan')='handed_off'")" == t ]]
echo 'PASS: 27 source/outbox/inbox/projected, no outstanding, cross-tenant denial, concurrent lease fencing, governed retry/import, ledger unchanged.'
