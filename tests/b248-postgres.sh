#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == foodify_migrator && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes ]] || { echo 'Refusing non-CI database';exit 1; }
psql=(psql -X -qAt -v ON_ERROR_STOP=1)
[[ "$("${psql[@]}" -c "SELECT count(*) FROM fd245.bus")" == 189 ]]
"${psql[@]}" -1 -f portability/b24.8/001-service-continuity.sql
"${psql[@]}" -1 -f portability/b24.8/002-containment-drill.sql
"${psql[@]}" -1 -f portability/b24.8/003-recovery-drill.sql
[[ "$("${psql[@]}" -c "SELECT (SELECT count(*) FROM fd248.runbooks WHERE status='verified')=2 AND (SELECT count(*) FROM fd248.runbook_audit)=6 AND (SELECT count(*) FROM fd248.observations WHERE objective='breach')=2 AND (SELECT count(*) FROM fd248.observations WHERE objective='within_fixture_objective')=4 AND (SELECT count(*) FROM fd245.bus)=190 AND (SELECT count(*) FROM fd245.receipts)=380 AND (SELECT count(*) FROM fd243.ledger)=3 AND (SELECT sum(balance) FROM fd243.cards)=1000 AND NOT EXISTS(SELECT 1 FROM fd246.incidents WHERE state<>'resolved') AND NOT EXISTS(SELECT 1 FROM fd247.tickets WHERE state='pending') AND NOT EXISTS(SELECT 1 FROM fd247.policy WHERE retry_enabled) AND NOT EXISTS(SELECT 1 FROM fd243.tenants WHERE gate<>'HOLD')")" == t ]]
"${psql[@]}" -1 -c "DO \$\$ DECLARE m jsonb; b jsonb; BEGIN SELECT jsonb_agg(to_jsonb(v)-'payload' ORDER BY table_name),jsonb_agg(to_jsonb(v) ORDER BY table_name) INTO m,b FROM fd248.export_snapshot() v; BEGIN PERFORM fd248.verify_restore(m,jsonb_set(b,'{0,payload}','[]'::jsonb));RAISE EXCEPTION 'Tampered snapshot accepted' USING ERRCODE='XX000'; EXCEPTION WHEN raise_exception THEN NULL;END;PERFORM fd248.verify_restore(m,b);END \$\$;"
[[ "$("${psql[@]}" -c "SELECT count(*)=1 AND min(tables_checked)=37 AND min(rows_checked)>0 FROM fd248.restore_evidence")" == t ]]
echo 'PASS: failure isolation, distinct-worker failover, two human-reviewed runbooks, scoped health objectives, verified logical data restore and HOLD.'
