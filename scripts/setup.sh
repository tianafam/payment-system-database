#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose up -d
ready=0
for i in $(seq 1 30); do
  if docker compose exec -T db pg_isready -U demo -d payment_demo >/dev/null 2>&1; then
    ready=1; break
  fi
  sleep 1
done
if [ "$ready" -ne 1 ]; then echo 'PostgreSQL not ready' >&2; exit 1; fi
for f in sql/01_schema.sql sql/02_functions.sql sql/03_seed.sql sql/04_analytics.sql tests/05_smoke_tests.sql; do
  echo "Running $f ..."
  docker compose exec -T db psql -U demo -d payment_demo -v ON_ERROR_STOP=1 < "$f"
done
echo 'Done. Database seeded and tests completed.'
