#!/usr/bin/env bash
# Start a private, disposable CLPR staging stack from an exact local Git commit.
# It never publishes a port, calls a provider, or reads a production .env file.
set -euo pipefail

mode="${1:---dry-run}"
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
source_ref="${STAGING_SOURCE_REF:-origin/main}"
[[ "$source_ref" == "origin/main" || "$source_ref" == "HEAD" || "$source_ref" =~ ^[0-9a-f]{40}$ ]] || { echo "STAGING_SOURCE_REF must be origin/main, HEAD or a full local commit SHA" >&2; exit 2; }
commit=$(git -C "$repo_root" rev-parse --verify "$source_ref^{commit}")
run_id="${STAGING_RUN_ID:-${commit:0:12}}"
work_root="$repo_root/.tmp/staging"
[[ "$run_id" =~ ^[a-z0-9-]{8,40}$ ]] || { echo "STAGING_RUN_ID must be 8-40 lowercase letters, digits, or hyphens" >&2; exit 2; }

prefix="clpr-staging-$run_id"
network="$prefix-net"
backend="$prefix-api"
frontend="$prefix-web"
gateway="$prefix-gateway"
postgres="$prefix-pg"
redis="$prefix-redis"
opensearch="$prefix-os"
provider="$prefix-provider"
state="$work_root/$run_id"
api_image="$prefix-api:$commit"
web_image="$prefix-web:$commit"

die() { echo "staging: $*" >&2; exit 1; }
cleanup() {
    for name in "$gateway" "$frontend" "$backend" "$provider" "$opensearch" "$redis" "$postgres"; do
        if [[ "$(docker inspect -f '{{index .Config.Labels "com.subcult.clpr.staging-run"}}' "$name" 2>/dev/null || true)" == "$run_id" ]]; then
            docker rm -fv "$name" >/dev/null 2>&1 || true
        fi
    done
    if [[ "$(docker network inspect -f '{{index .Labels "com.subcult.clpr.staging-run"}}' "$network" 2>/dev/null || true)" == "$run_id" ]]; then
        docker network rm "$network" >/dev/null 2>&1 || true
    fi
    for image in "$api_image" "$web_image"; do
        if [[ "$(docker image inspect -f '{{index .Config.Labels "com.subcult.clpr.staging-run"}}' "$image" 2>/dev/null || true)" == "$run_id" ]]; then
            docker image rm "$image" >/dev/null 2>&1 || true
        fi
    done
    if [[ -f "$state/.clpr-staging-owned" ]] && [[ "$(<"$state/.clpr-staging-owned")" == "$run_id $commit" ]]; then
        rm -rf --one-file-system -- "$state"
    fi
}
require_empty_targets() {
    for name in "$gateway" "$frontend" "$backend" "$provider" "$opensearch" "$redis" "$postgres"; do
        if docker inspect "$name" >/dev/null 2>&1; then
            die "refusing to replace existing container $name"
        fi
    done
    if docker network inspect "$network" >/dev/null 2>&1; then
        die "refusing to replace existing network $network"
    fi
}
wait_for() {
    local description=$1
    shift
    for _ in {1..90}; do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 1
    done
    die "$description did not become ready"
}
postgres_ready() { docker exec "$postgres" pg_isready -U clpr -d clpr_staging; }
redis_ready() { docker exec "$redis" redis-cli ping | grep -qx PONG; }
opensearch_ready() { docker exec "$opensearch" curl -fsS http://127.0.0.1:9200/_cluster/health; }
provider_ready() { docker exec "$provider" python3 -c 'from urllib.request import urlopen; urlopen("http://127.0.0.1:19988/helix/clips", timeout=5)'; }
api_ready() { docker exec "$provider" python3 -c 'from urllib.request import urlopen; assert b"\"status\":\"ready\"" in urlopen("http://127.0.0.1:8080/health/ready", timeout=5).read()'; }
frontend_ready() { docker exec "$frontend" wget -qO- http://127.0.0.1:8080/health.html; }

if [[ "$mode" == "--dry-run" ]]; then
    cat <<EOF
Would build commit $commit using the repository Dockerfiles and start $prefix.
The stack is an internal Docker network containing PostgreSQL 17 with pgvector,
Redis 7, OpenSearch 2.11, the API and nginx. It exposes no host ports, creates
fresh synthetic data and local-only random credentials, and removes all owned
containers, network, images and files after its smoke test.

Execute only with TARGET_ENVIRONMENT=staging ALLOW_PRIVATE_STAGING=true $0 --execute
EOF
    exit 0
fi
[[ "$mode" == "--execute" ]] || die "usage: $0 [--dry-run|--execute]"
[[ "${TARGET_ENVIRONMENT:-}" == "staging" ]] || die "TARGET_ENVIRONMENT must equal staging"
[[ "${ALLOW_PRIVATE_STAGING:-}" == "true" ]] || die "ALLOW_PRIVATE_STAGING=true is required"
[[ "$(df -Pk "$repo_root" | awk 'NR==2 {print $4}')" -ge 8388608 ]] || die "at least 8 GiB free is required under the checkout"
command -v docker >/dev/null || die "docker is required"
command -v migrate >/dev/null || die "golang-migrate is required"
command -v openssl >/dev/null || die "openssl is required"
require_empty_targets
docker image inspect "$api_image" >/dev/null 2>&1 && die "refusing to replace existing image $api_image"
docker image inspect "$web_image" >/dev/null 2>&1 && die "refusing to replace existing image $web_image"
[[ ! -L "$repo_root/.tmp" && ! -L "$work_root" ]] || die "refusing symlinked staging scratch directory"
mkdir -p "$work_root"
[[ ! -L "$work_root" ]] || die "refusing symlinked staging scratch directory"
[[ ! -e "$state" ]] || die "refusing existing staging scratch directory $state"
mkdir -m 700 "$state"
umask 077
printf '%s %s\n' "$run_id" "$commit" > "$state/.clpr-staging-owned"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Build an archived commit, so unrelated work in a shared checkout cannot
# enter the local staging candidate.
mkdir "$state/source"
git -C "$repo_root" archive "$commit" | tar -xf - -C "$state/source"

# Build exactly the checked-out candidate. Tags are unique and only used locally.
docker build --label "org.opencontainers.image.revision=$commit" --label "com.subcult.clpr.staging-run=$run_id" --build-arg "OCI_REVISION=$commit" -t "$api_image" "$state/source/backend"
docker build --label "org.opencontainers.image.revision=$commit" --label "com.subcult.clpr.staging-run=$run_id" --build-arg "OCI_REVISION=$commit" \
    --build-arg VITE_PUBLIC_SITE_URL='https://clpr-staging.invalid' -t "$web_image" -f "$state/source/frontend/Dockerfile" "$state/source"

docker network create --internal --label "com.subcult.clpr.staging-run=$run_id" "$network" >/dev/null
db_password=$(openssl rand -hex 24)
printf 'POSTGRES_USER=clpr\nPOSTGRES_PASSWORD=%s\nPOSTGRES_DB=clpr_staging\n' "$db_password" > "$state/postgres.env"
docker run -d --name "$postgres" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias postgres --read-only \
    --tmpfs /var/lib/postgresql/data:rw,noexec,nosuid,size=2g,uid=999,gid=999 --tmpfs /var/run/postgresql:rw,noexec,nosuid,size=16m,uid=999,gid=999 --tmpfs /tmp:rw,noexec,nosuid,size=64m \
    --env-file "$state/postgres.env" \
    pgvector/pgvector:pg17 >/dev/null
docker run -d --name "$redis" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias redis --read-only \
    --tmpfs /data:rw,noexec,nosuid,size=128m,uid=999,gid=999 redis:7-alpine redis-server --appendonly no >/dev/null
docker run -d --name "$opensearch" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias opensearch --read-only \
    -v /usr/share/opensearch/config --tmpfs /usr/share/opensearch/data:rw,noexec,nosuid,size=1g,uid=1000,gid=1000 --tmpfs /usr/share/opensearch/logs:rw,noexec,nosuid,size=128m,uid=1000,gid=1000 --tmpfs /tmp:rw,noexec,nosuid,size=128m,uid=1000,gid=1000 \
    -e discovery.type=single-node -e DISABLE_SECURITY_PLUGIN=true -e DISABLE_INSTALL_DEMO_CONFIG=true \
    -e 'OPENSEARCH_JAVA_OPTS=-Xms256m -Xmx256m' opensearchproject/opensearch:2.11.1 >/dev/null
docker run -d --name "$provider" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias provider --network-alias api --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=16m -v "$state/source/scripts/twitch-test-provider.py:/fixture.py:ro" \
    python:3.13-alpine python3 /fixture.py 19988 >/dev/null
wait_for PostgreSQL postgres_ready
wait_for Redis redis_ready
wait_for OpenSearch opensearch_ready
wait_for Twitch_fixture provider_ready

db_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$postgres")
[[ "$db_ip" =~ ^172\.|^192\.168\.|^10\. ]] || die "staging database is not on a private Docker address"
PGPASSWORD="$db_password" migrate -path "$state/source/backend/migrations" -database "postgres://clpr@$db_ip:5432/clpr_staging?sslmode=disable" up

openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 > "$state/jwt.key" 2>/dev/null
chmod 0444 "$state/jwt.key"
mfa_key=$(openssl rand -base64 32 | tr -d '\n')
operational_token=$(openssl rand -hex 32)
printf '%s\n' \
    'ENVIRONMENT=test' \
    'GIN_MODE=test' \
    'BASE_URL=http://site:8080' \
    'DB_HOST=postgres' \
    'DB_PORT=5432' \
    'DB_USER=clpr' \
    "DB_PASSWORD=$db_password" \
    'DB_NAME=clpr_staging' \
    'DB_SSLMODE=disable' \
    'REDIS_HOST=redis' \
    'REDIS_PORT=6379' \
    'OPENSEARCH_URL=http://opensearch:9200' \
    'CORS_ALLOWED_ORIGINS=http://site:8080' \
    "MFA_ENCRYPTION_KEY=$mfa_key" \
    "OPERATIONAL_AUTH_TOKEN=$operational_token" \
    'FEATURE_ANALYTICS=false' \
    'TWITCH_TEST_FIXTURE_URL=http://127.0.0.1:19988' \
    'TWITCH_CLIENT_ID=test_client_id' \
    'TWITCH_CLIENT_SECRET=test_client_secret' > "$state/api.env"
docker run -d --name "$backend" --label "com.subcult.clpr.staging-run=$run_id" --network "container:$provider" --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=128m --tmpfs /app/exports:rw,noexec,nosuid,size=64m,uid=10001,gid=10001 \
    -v "$state/jwt.key:/run/staging-jwt:ro" --env-file "$state/api.env" --entrypoint /bin/sh "$api_image" \
    -c 'export JWT_PRIVATE_KEY="$(cat /run/staging-jwt)"; exec ./api' >/dev/null
wait_for API api_ready

docker exec -i "$postgres" psql -X -U clpr -d clpr_staging -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO users(twitch_id,username,display_name,role,account_type,account_status)
SELECT 'staging-'||n, 'staging_user_'||n, 'Staging User '||n, CASE WHEN n=1 THEN 'admin' ELSE 'user' END, 'member', 'active'
FROM generate_series(1,480) n;
INSERT INTO clips(twitch_clip_id,twitch_clip_url,embed_url,title,creator_name,broadcaster_name,created_at,view_count)
SELECT 'staging-'||n, 'https://clips.twitch.tv/staging-'||n, 'https://clips.twitch.tv/embed?clip=staging-'||n,
       'Synthetic staging clip '||n, 'Staging Creator', 'Staging Broadcaster', now()-n*interval '1 minute', n
FROM generate_series(1,120000) n;
SQL

docker run -d --name "$frontend" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias web --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=64m,uid=101,gid=101 -e BACKEND_URL=http://api:8080 "$web_image" >/dev/null
wait_for frontend frontend_ready
# The production edge sends /api to the backend on the site's origin.
docker run -d --name "$gateway" --label "com.subcult.clpr.staging-run=$run_id" --network "$network" --network-alias site --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=16m,uid=101,gid=101 \
    -v "$repo_root/scripts/staging/gateway.conf:/etc/nginx/nginx.conf:ro" \
    --entrypoint nginx "$web_image" -g 'daemon off;' >/dev/null
wait_for gateway docker exec "$gateway" wget -qO- http://127.0.0.1:8080/health/ready
docker run --rm -i --network "$network" python:3.13-alpine python3 - "$commit" < "$repo_root/scripts/staging/smoke.py"
echo "Private staging smoke passed for $commit with 480 synthetic accounts and 120000 synthetic clips."
