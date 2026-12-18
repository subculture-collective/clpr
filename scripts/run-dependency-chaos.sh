#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_service_host=${TEST_SERVICE_HOST:-localhost}
compose=(docker compose -f "$repo_root/docker-compose.test.yml")
api_port=${CHAOS_API_PORT:-18089}
api_origin="http://127.0.0.1:${api_port}"
log_file="$repo_root/.tmp/backend-chaos.log"
api_binary="$repo_root/.tmp/backend-chaos-api"
backend_pid=""

cleanup() {
    "${compose[@]}" start postgres-test redis-test opensearch-test >/dev/null 2>&1 || true
    if [[ -n "$backend_pid" ]]; then
        kill "$backend_pid" 2>/dev/null || true
        wait "$backend_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

mkdir -p "$repo_root/.tmp"
if curl -fsS "$api_origin/health/live" >/dev/null 2>&1; then
    echo "Chaos port $api_port is already occupied by an unowned API" >&2
    exit 1
fi
(cd "$repo_root/backend" && go build -o "$api_binary" ./cmd/api)
(
    cd "$repo_root/backend"
    set -a
    # shellcheck disable=SC1091
    source .env.test
    set +a
    exec env PORT="$api_port" GIN_MODE=debug BASE_URL=http://127.0.0.1:5173 \
        DB_HOST="${TEST_DATABASE_HOST:-$test_service_host}" DB_PORT="${TEST_DATABASE_PORT:-5437}" DB_USER=clpr DB_PASSWORD=clpr_password DB_NAME=clpr_test \
        REDIS_HOST="${TEST_REDIS_HOST:-$test_service_host}" REDIS_PORT="${TEST_REDIS_PORT:-6380}" OPENSEARCH_URL="${TEST_OPENSEARCH_URL:-http://$test_service_host:9201}" \
        CORS_ALLOWED_ORIGINS=http://127.0.0.1:5173 RATE_LIMIT_WHITELIST_IPS=127.0.0.1 \
        FEATURE_ANALYTICS=false "$api_binary"
) >"$log_file" 2>&1 &
backend_pid=$!

# Both a healthy API and a degraded API can serve public reads. Wait for
# the dependency list as well as the status before changing the next service.
wait_for_readiness() {
    local expected=$1 dependency=${2:-} response status body
    for _ in {1..45}; do
        response=$(curl -sS --max-time 6 -w '%{http_code}' "$api_origin/health/ready" || true)
        status=${response: -3}
        body=${response%???}
        if [[ "$status" == "$expected" ]] && python3 - "$status" "$dependency" "$body" <<'PYTHON'
import json
import sys

status, dependency, body = sys.argv[1:]
data = json.loads(body)
if status == "503":
    sys.exit(data.get("status") != "not ready")
expected = [dependency] if dependency else []
sys.exit(data.get("status") != "ready" or data.get("degraded_dependencies") != expected)
PYTHON
        then
            echo "Readiness returned $expected (degraded: ${dependency:-none})"
            return 0
        fi
        sleep 1
    done
    echo "Expected HTTP $expected (degraded: ${dependency:-none}), last response: $status $body" >&2
    return 1
}

wait_for_readiness 200

"${compose[@]}" stop opensearch-test >/dev/null
wait_for_readiness 200 opensearch
"${compose[@]}" start opensearch-test >/dev/null
wait_for_readiness 200

"${compose[@]}" stop redis-test >/dev/null
wait_for_readiness 200 redis
"${compose[@]}" start redis-test >/dev/null
wait_for_readiness 200

"${compose[@]}" stop postgres-test >/dev/null
wait_for_readiness 503
"${compose[@]}" start postgres-test >/dev/null
wait_for_readiness 200

# The disposable PostgreSQL service uses tmpfs, so a restart intentionally
# simulates total node loss. Reapply migrations before the following CI suites.
for _ in {1..30}; do
    if "${compose[@]}" exec -T postgres-test pg_isready -U clpr -d clpr_test >/dev/null 2>&1; then
        migrate -path "$repo_root/backend/migrations" \
            -database "postgresql://clpr:clpr_password@${TEST_DATABASE_HOST:-$test_service_host}:${TEST_DATABASE_PORT:-5437}/clpr_test?sslmode=disable" up
        break
    fi
    sleep 1
done

echo "Dependency chaos contract passed: OpenSearch and Redis degrade, PostgreSQL fails readiness, all recover"
