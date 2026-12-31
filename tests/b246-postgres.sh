#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database';exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd245.bus")" == 91 ]]
"${psql[@]}" -1 -f portability/b24.6/001-assurance.sql
"${psql[@]}" -1 -f portability/b24.6/003-heartbeat-scan.sql
"${psql[@]}" -1 -f portability/b24.6/002-incident-drill.sql
for wave in 1 2 3; do
 "${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd243_consumer; DO \$\$ BEGIN FOR i IN 1..16 LOOP PERFORM fd243.command('apply','b246-w${wave}-a-'||i);END LOOP;END \$\$; SET LOCAL ROLE fd243_other; DO \$\$ BEGIN FOR i IN 1..16 LOOP PERFORM fd243.command('apply','b246-w${wave}-b-'||i);END LOOP;END \$\$; COMMIT;"
 "${psql[@]}" -1 -f portability/b24.4/004-drain.sql
 "${psql[@]}" -1 -c "SET LOCAL ROLE fd246_monitor_a; SELECT fd246.scan(); SET LOCAL ROLE fd246_monitor_b; SELECT fd246.scan(); RESET ROLE;"
 "${psql[@]}" -1 -f portability/b24.5/006-drain.sql
 "${psql[@]}" -1 -f portability/b24.6/003-heartbeat-scan.sql
done
"${psql[@]}" -1 -f portability/b24.6/004-review.sql
q="$(sed '$s/;[[:space:]]*$//' portability/b24.6/005-reconcile.sql)"
[[ "$("${psql[@]}" -c "SELECT events=187 AND receipts=374 AND resolved_incidents>=3 AND open_incidents=0 AND review_actions=resolved_incidents*2 AND pilot_reviews=2 AND running_partitions=4 AND worker_principals=5 AND active_leases=0 AND ledger_entries=3 AND card_total=1000 AND forced_rls_tables=5 AND gate_hold AND integrity_ok FROM ($q) r")" == t ]]
"${psql[@]}" -f portability/b24.6/005-reconcile.sql
echo 'PASS: scoped observability, human-reviewed incident remediation, pilot HOLD and reconciled workload.'
