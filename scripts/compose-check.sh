#!/usr/bin/env bash
# Tries the self-hosted install end to end, outside the test suite: compiles the image,
# starts the database, the migrations and Vigie with Docker Compose in a throwaway
# project, waits for /health, checks that the first account can register, then removes
# everything, volumes included. Needs Docker with Compose v2.
#   scripts/compose-check.sh
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/vigie-compose.XXXXXX")"
project="vigie-check-$$"
port="${VIGIE_CHECK_PORT:-18080}"

cat > "$work/.env" <<ENV
ROOST_URL=http://localhost:$port
ROOST_SECRET_KEY_BASE=$(openssl rand -base64 48 | tr -d '\n')
DB_PASSWORD=$(openssl rand -hex 24)
VIGIE_MAIL_FROM=check@vigie.test
VIGIE_PORT=$port
ENV

compose() {
  VIGIE_ENV_FILE="$work/.env" docker compose --project-name "$project" --project-directory "$repo" \
    --env-file "$work/.env" -f "$repo/compose.yaml" -f "$repo/compose.build.yaml" "$@"
}
cleanup() {
  compose down --volumes --remove-orphans >/dev/null 2>&1 || true
}
trap cleanup EXIT

compose up -d --build
for _ in $(seq 1 60); do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$port/health")" = "200" ]; then break; fi
  sleep 2
done
curl -fsS "http://localhost:$port/health" >/dev/null
echo "Vigie answers on /health"

page="$(curl -fsS "http://localhost:$port/auth/register")"
grep -q 'name="organization"' <<<"$page" || { echo "The first account can't register"; exit 1; }
echo "The first account can register"
curl -s -o /dev/null -w '/health/checks: %{http_code}\n' "http://localhost:$port/health/checks"
