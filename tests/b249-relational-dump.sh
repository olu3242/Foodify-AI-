#!/usr/bin/env bash
set -euo pipefail
[[ "${PGHOST:-}" == 127.0.0.1 && "${PGDATABASE:-}" == foodify_synthetic && "${PGUSER:-}" == postgres && "${FOODIFY_DISPOSABLE_POSTGRES:-}" == yes && "${POSTGRES_CONTAINER:-}" =~ ^[a-f0-9]{12,64}$ ]] || { echo 'Refusing non-CI database';exit 1; }
tmp="$(mktemp -d)";trap 'rm -rf "$tmp"' EXIT
umask 077
psql -X -v ON_ERROR_STOP=1 -d postgres -c "CREATE DATABASE foodify_recovery_ci OWNER foodify_migrator"
docker exec "$POSTGRES_CONTAINER" pg_dump -U postgres -Fc -d foodify_synthetic --schema=foodify_synthetic --schema=fd243 --schema=fd244 --schema=fd245 --schema=fd246 --schema=fd247 --schema=fd248 --schema=fd249 > "$tmp/original.dump"
node tests/b249-custody.mjs "$tmp/original.dump" "$tmp/restored.dump"
cmp "$tmp/original.dump" "$tmp/restored.dump"
start="$(date +%s%3N)"
docker exec -i "$POSTGRES_CONTAINER" pg_restore -U postgres --exit-on-error -d foodify_recovery_ci < "$tmp/restored.dump"
elapsed=$(( $(date +%s%3N)-start ))
cat > "$tmp/reconcile.sql" <<'SQL'
SELECT format('SELECT %L,count(*),encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb)::text,''UTF8'')),''hex'') FROM %I.%I t;',ns.nspname||'.'||c.relname,ns.nspname,c.relname) FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace WHERE c.relkind='r' AND ns.nspname IN ('foodify_synthetic','fd243','fd244','fd245','fd246','fd247','fd248','fd249') ORDER BY ns.nspname,c.relname
\gexec
SQL
psql -X -qAt -v ON_ERROR_STOP=1 -f "$tmp/reconcile.sql" >"$tmp/source.txt"
psql -X -qAt -v ON_ERROR_STOP=1 -d foodify_recovery_ci -f "$tmp/reconcile.sql" >"$tmp/restored.txt"
cmp "$tmp/source.txt" "$tmp/restored.txt"
test "$(psql -X -qAt -v ON_ERROR_STOP=1 -d foodify_recovery_ci -c "SELECT count(*)=1 AND bool_and(production_gate='HOLD') FROM fd249.packages WHERE state='synthetic_certified'")" = t
test "$(psql -X -qAt -v ON_ERROR_STOP=1 -d foodify_recovery_ci -c "SELECT count(*)=7 FROM fd249.acceptance")" = t
echo "PASS: separate disposable relational database restored; table digests match: $(wc -l < "$tmp/restored.txt"); restore elapsed ${elapsed}ms (CI fixture only)."
