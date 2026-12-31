#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database';exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd245.bus")" == 187 ]]
"${psql[@]}" -1 -f portability/b24.7/001-continuity.sql
"${psql[@]}" -1 -f portability/b24.7/002-schedule-drill.sql
"${psql[@]}" -1 -f portability/b24.7/003-recovery-drill.sql
[[ "$("${psql[@]}" -c "SELECT (SELECT count(*) FROM fd247.runs)=7 AND (SELECT count(*) FROM fd247.policy_history)=2 AND (SELECT count(*) FROM fd247.tickets WHERE state='committed')=2 AND (SELECT count(*) FROM fd247.tickets WHERE state='blocked')=2 AND NOT EXISTS(SELECT 1 FROM fd247.tickets WHERE state='pending') AND (SELECT count(*) FROM fd245.bus)=189 AND (SELECT count(*) FROM fd245.receipts)=378 AND (SELECT count(*) FROM fd243.ledger)=3 AND (SELECT sum(balance) FROM fd243.cards)=1000 AND NOT EXISTS(SELECT 1 FROM fd246.incidents WHERE state<>'resolved') AND EXISTS(SELECT 1 FROM fd247.runs r JOIN fd246.scans s ON s.tenant=r.tenant AND s.id=r.scan_id WHERE r.disposition='retry_requested' AND 'expired_lease'=ANY(s.findings) AND 'stale_workers'=ANY(s.findings)) AND EXISTS(SELECT 1 FROM fd247.runs WHERE disposition='human_review' AND upstream_gap=1) AND NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')")" == t ]]
[[ "$("${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd243_admin; SELECT review_state='synthetic_review_ready' AND production_gate='HOLD' FROM fd247.pilot_gate(); COMMIT;")" == t ]]
[[ "$("${psql[@]}" -c "BEGIN; SET LOCAL ROLE fd246_admin_b; SELECT review_state='synthetic_review_ready' AND production_gate='HOLD' FROM fd247.pilot_gate(); COMMIT;")" == t ]]
echo 'PASS: scheduled due-time, safe retry, policy fencing, upstream hold, continuity, independent scoped review and reconciled pilot controls.'
