#!/usr/bin/env bash
# Applies privacy-safe composer telemetry columns and verifies the additive schema change.
set -euo pipefail
ref=eqfrxrsstatryaetgerw
api="https://api.supabase.com/v1/projects/${ref}"
[ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || { echo 'SUPABASE_ACCESS_TOKEN is required' >&2; exit 1; }
sql=$(cat supabase/migrations/20261211180000_composer_grounding_telemetry.sql)
printf '%s' "$sql" | jq -Rs '{query: .}' > /tmp/composer-telemetry-migration.json
code=$(curl -sS -o /tmp/composer-telemetry-migration.out -w '%{http_code}' -X POST "${api}/database/query" \
  -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
  --data-binary @/tmp/composer-telemetry-migration.json)
echo "migration HTTP ${code}"
cat /tmp/composer-telemetry-migration.out
[ "$code" = '200' ] || exit 1
printf '%s' "select column_name, data_type, is_nullable from information_schema.columns where table_schema='public' and table_name='ai_performance_logs' and column_name in ('transcript_chars','transcript_sha256','candidates_in','kept','dropped_grounding','dropped_dedup') order by column_name;" | jq -Rs '{query: .}' > /tmp/composer-telemetry-verify.json
code=$(curl -sS -o /tmp/composer-telemetry-verify.out -w '%{http_code}' -X POST "${api}/database/query" \
  -H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN}" -H 'Content-Type: application/json' \
  --data-binary @/tmp/composer-telemetry-verify.json)
echo "verify HTTP ${code}"
cat /tmp/composer-telemetry-verify.out
[ "$code" = '200' ] || exit 1
