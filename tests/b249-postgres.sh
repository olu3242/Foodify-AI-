#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database';exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd245.bus")" == 190 ]]
"${psql[@]}" -1 -f portability/b24.9/001-release-assurance.sql
"${psql[@]}" -c "SELECT fd249.rehearse_relational_restore()"
"${psql[@]}" -1 -f portability/b24.9/002-certify.sql
[[ "$("${psql[@]}" -c "SELECT (SELECT count(*) FROM fd249.restores WHERE tables_checked=41 AND foreign_keys_checked=70 AND invalid_fk_denied AND production_gate='HOLD')=1 AND (SELECT count(*) FROM fd249.packages WHERE state='synthetic_certified' AND production_gate='HOLD')=1 AND (SELECT count(*) FROM fd249.acceptance)=7 AND (SELECT count(*) FROM fd249.decision_audit)=9 AND (SELECT count(*) FROM fd245.bus)=190 AND (SELECT count(*) FROM fd245.receipts)=380 AND (SELECT count(*) FROM fd243.ledger)=3 AND (SELECT sum(balance) FROM fd243.cards)=1000 AND NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')")" == t ]]
echo 'PASS: relational fixture restoration, foreign-key enforcement, seven distinct role attestations, human review, production override denial.'
