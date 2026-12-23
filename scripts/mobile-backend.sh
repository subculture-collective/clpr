#!/usr/bin/env bash
# Runs a disposable CLPR API for working on the mobile apps: its own database,
# Redis and OpenSearch, a stand-in for Twitch, test sign-in, and seeded accounts.
# Usage: mobile-backend.sh up|restart|down
#
# The API listens on http://127.0.0.1:18188 and nothing here touches production,
# except that `up` reads public clips from clpr.tv so the lists look real.
# Sign in with POST /api/v1/auth/test-login {"username": "mobile-viewer"}; the
# other accounts are mobile-friend, mobile-streamer, mobile-mod and mobile-admin.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work="$root/.tmp/mobile-backend"
port=${MOBILE_API_PORT:-18188}
db="postgresql://clpr:clpr_password@127.0.0.1:35538/clpr_test?sslmode=disable"

container() { # name port:port image args…
  local name=clpr-mobile-$1 ports=$2 image=$3
  shift 3
  docker inspect "$name" >/dev/null 2>&1 || docker run -d --name "$name" -p "127.0.0.1:$ports" "${options[@]}" "$image" "$@" >/dev/null
  docker start "$name" >/dev/null
}

wait_for() {
  for _ in {1..90}; do "$@" >/dev/null 2>&1 && return; sleep 1; done
  echo "gave up waiting for: $*" >&2
  return 1
}

stop_processes() {
  local file pid
  for file in "$work"/api.pid "$work"/twitch.pid; do
    [[ -f "$file" ]] || continue
    pid=$(cat "$file")
    # The API finishes its requests first and keeps the port until then.
    if kill "$pid" 2>/dev/null; then
      for _ in {1..100}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    fi
    rm -f "$file"
  done
}

start_services() {
  local options=(-e POSTGRES_USER=clpr -e POSTGRES_PASSWORD=clpr_password -e POSTGRES_DB=clpr_test)
  container postgres 35538:5432 pgvector/pgvector:pg17
  options=()
  container redis 36381:6379 redis:7-alpine
  options=(-e discovery.type=single-node -e 'OPENSEARCH_JAVA_OPTS=-Xms256m -Xmx256m' -e DISABLE_SECURITY_PLUGIN=true
    -e DISABLE_INSTALL_DEMO_CONFIG=true -e bootstrap.system_call_filter=false
    -e cluster.routing.allocation.disk.threshold_enabled=false)
  container opensearch 39202:9200 opensearchproject/opensearch:2.11.1
  wait_for psql "$db" -c 'select 1'
  wait_for curl -fs http://127.0.0.1:39202/_cluster/health
}

start_api() {
  [[ -f "$work/env" ]] || {
    umask 077
    # A saved signing key keeps test sessions valid when the API restarts.
    printf 'MFA_ENCRYPTION_KEY=%s\nSESSION_SECRET=%s\nJWT_PRIVATE_KEY="%s"\n' \
      "$(openssl rand -base64 32)" "$(openssl rand -base64 32)" "$(openssl genrsa 2048 2>/dev/null)" >"$work/env"
  }
  stop_processes
  (cd "$root/backend" && go build -o "$work/api" ./cmd/api && go build -o "$work/backfill-search" ./cmd/backfill-search)
  nohup python3 "$root/scripts/twitch-test-provider.py" 18189 >"$work/twitch.log" 2>&1 &
  echo $! >"$work/twitch.pid"
  wait_for curl -fs http://127.0.0.1:18189/health
  set -a
  # shellcheck disable=SC1091
  source "$work/env"
  set +a
  export TWITCH_TEST_FIXTURE_URL=http://127.0.0.1:18189 TWITCH_CLIENT_ID=test_client_id TWITCH_CLIENT_SECRET=test_client_secret \
    ENVIRONMENT=development PORT="$port" GIN_MODE=debug BASE_URL="${MOBILE_BASE_URL:-http://127.0.0.1:$port}" \
    DB_HOST=127.0.0.1 DB_PORT=35538 DB_USER=clpr DB_PASSWORD=clpr_password DB_NAME=clpr_test \
    REDIS_HOST=127.0.0.1 REDIS_PORT=36381 OPENSEARCH_URL=http://127.0.0.1:39202 \
    CORS_ALLOWED_ORIGINS=http://127.0.0.1:5173 RATE_LIMIT_WHITELIST_IPS=127.0.0.1 \
    FEATURE_ANALYTICS=false FEATURE_RECENT_ENGAGEMENT=false
  (cd "$root/backend" && exec nohup "$work/api") >"$work/api.log" 2>&1 &
  echo $! >"$work/api.pid"
  wait_for curl -fs "http://127.0.0.1:$port/health/live"
}

case "${1:-}" in
  up)
    mkdir -p "$work"
    start_services
    migrate -path "$root/backend/migrations" -database "$db" up
    python3 "$root/scripts/mobile-seed.py" | psql "$db" --quiet --set=ON_ERROR_STOP=1 >/dev/null
    start_api
    (cd "$root/backend" && "$work/backfill-search" >"$work/backfill.log" 2>&1)
    echo "ready: http://127.0.0.1:$port"
    ;;
  restart) start_services; start_api; echo "ready: http://127.0.0.1:$port" ;;
  down)
    stop_processes
    docker rm -fv clpr-mobile-postgres clpr-mobile-redis clpr-mobile-opensearch
    ;;
  *) echo "usage: $0 up|restart|down" >&2; exit 2 ;;
esac
