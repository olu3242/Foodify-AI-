#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database';exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd244.inbox")" == 27 ]]
[[ "$("${psql[@]}" -c "SELECT to_regnamespace('fd245') IS NULL")" == t ]]
"${psql[@]}" -1 -f portability/b24.5/001-bus-runtime.sql
"${psql[@]}" -1 -f portability/b24.5/002-certify.sql
tmp="$(mktemp -d)";trap 'rm -rf "$tmp"' EXIT
claim() { "${psql[@]}" -c "BEGIN; SET LOCAL ROLE $1; SELECT token,first_seq,last_seq,batch_hash FROM fd245.claim(); COMMIT;"; }
claim fd245_a_ops1 >"$tmp/ops1" & a=$!
claim fd245_a_ops2 >"$tmp/ops2" & b=$!
claim fd245_a_assure >"$tmp/assure" & c=$!
wait "$a";wait "$b";wait "$c"
[[ "$(cat "$tmp/ops1" "$tmp/ops2" | wc -l | tr -d ' ')" == 1 && "$(wc -l < "$tmp/assure" | tr -d ' ')" == 1 ]]
winner=fd245_a_ops2; [[ -s "$tmp/ops1" ]] && winner=fd245_a_ops1
IFS='|' read -r token first last proof < <(cat "$tmp/ops1" "$tmp/ops2")
IFS='|' read -r atoken afirst alast aproof < "$tmp/assure"
[[ "$first" == 5 && "$last" == 20 && "$afirst" == 9 && "$alast" == 16 ]]
[[ "$token" =~ ^[a-f0-9-]{36}$ && "$atoken" =~ ^[a-f0-9-]{36}$ && "$proof" =~ ^[a-f0-9]{64}$ && "$aproof" =~ ^[a-f0-9]{64}$ ]]
"${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd245_b_ops; DO \$\$ BEGIN BEGIN PERFORM fd245.ack('$token'::uuid,'$proof');RAISE EXCEPTION 'Cross tenant ACK' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END \$\$; SET LOCAL ROLE fd243_admin; SELECT fd245.contain('operations','pause','incident_containment'); SET LOCAL ROLE $winner; DO \$\$ BEGIN BEGIN PERFORM fd245.ack('$token'::uuid,'$proof');RAISE EXCEPTION 'Fenced ACK' USING ERRCODE='XX000';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END \$\$; SET LOCAL ROLE fd245_a_assure; SELECT fd245.ack('$atoken'::uuid,'$aproof'); SET LOCAL ROLE fd243_admin; SELECT fd245.contain('operations','resume','human_review'); COMMIT;"
start=$SECONDS
"${psql[@]}" -1 -f portability/b24.5/003-load.sql
"${psql[@]}" -1 -f portability/b24.4/004-drain.sql
"${psql[@]}" -1 -f portability/b24.5/006-drain.sql
[[ $((SECONDS-start)) -le 120 ]] # Disposable fixture bound, not production SLO.
q="$(sed '$s/;[[:space:]]*$//' portability/b24.5/004-reconcile.sql)"
[[ "$("${psql[@]}" -c "SELECT upstream_events=91 AND published_events=91 AND partitions=4 AND worker_principals=5 AND expected_receipts=182 AND actual_receipts=182 AND outstanding_leases=0 AND expired_leases=1 AND failed_leases=3 AND cancelled_leases=1 AND human_control_records=7 AND approved_configs=2 AND stopped_partitions=0 AND bus_matches AND receipts_match AND cursor_match AND lease_receipts_match AND forced_rls_tables=7 AND existing_runtime_denied AND gate_hold FROM ($q) cert")" == t ]]
[[ "$("${psql[@]}" -c "SELECT (SELECT sum(balance) FROM fd243.cards)=1000 AND (SELECT sum(amount) FROM fd243.ledger)=1000 AND (SELECT count(*) FROM fd243.ledger)=3 AND (SELECT count(*) FROM fd244.inbox)=91")" == t ]]
[[ "$("${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd243_admin; SELECT count(*) FROM fd245.metrics(); COMMIT;")" == 2 ]]
"${psql[@]}" -f portability/b24.5/004-reconcile.sql
echo 'PASS: 91 published, 182 fanout receipts, 4 partitions, 5 worker roles, fencing, governance, load and ledger integrity.'
