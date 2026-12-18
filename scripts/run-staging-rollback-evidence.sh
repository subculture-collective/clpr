#!/usr/bin/env bash

set -euo pipefail

mode="${1:---dry-run}"

if [[ "$mode" == "--dry-run" ]]; then
    cat <<'EOF'
Would execute a staging blue/green canary, graceful drain, forced rollback,
and post-rollback smoke using exact candidate digests. Execution requires
TARGET_ENVIRONMENT=staging, ALLOW_STAGING_ROLLBACK_DRILL=true,
STAGING_BASE_URL, STAGING_DEPLOY_DIR, CANARY_TOKEN, and protected digest inputs.
No production hostname is accepted.
EOF
    exit 0
fi
[[ "$mode" == "--execute" ]] || { echo "usage: $0 [--dry-run|--execute]" >&2; exit 2; }
[[ "${TARGET_ENVIRONMENT:-}" == "staging" ]] || { echo "TARGET_ENVIRONMENT must equal staging" >&2; exit 1; }
[[ "${ALLOW_STAGING_ROLLBACK_DRILL:-}" == "true" ]] || { echo "ALLOW_STAGING_ROLLBACK_DRILL=true is required" >&2; exit 1; }
: "${STAGING_BASE_URL:?STAGING_BASE_URL is required}"
: "${STAGING_DEPLOY_DIR:?STAGING_DEPLOY_DIR is required}"
: "${CANARY_TOKEN:?CANARY_TOKEN is required}"

python3 - "$STAGING_BASE_URL" <<'PY'
import sys
from urllib.parse import urlparse
url = urlparse(sys.argv[1])
if url.scheme != "https" or not url.hostname:
    raise SystemExit("STAGING_BASE_URL must be an absolute HTTPS URL")
if url.hostname.lower().rstrip(".") in {"clpr.tv", "www.clpr.tv"}:
    raise SystemExit("production clpr.tv is forbidden for rollback drills")
PY

DEPLOY_DIR="$STAGING_DEPLOY_DIR" CANARY_BASE_URL="$STAGING_BASE_URL" \
BAKE_SECONDS="${DRILL_BAKE_SECONDS:-60}" \
    bash scripts/blue-green-deploy.sh deploy
DEPLOY_DIR="$STAGING_DEPLOY_DIR" CANARY_BASE_URL="$STAGING_BASE_URL" \
    bash scripts/blue-green-deploy.sh rollback
# A 200 can still mean public reads only. Require a fully ready application.
curl --disable --fail --silent --show-error --max-time 15 --write-out '\n%{http_code}' \
    "${STAGING_BASE_URL%/}/health/ready" | python3 -c '
import json
import sys
body, _, status = sys.stdin.read().rpartition("\n")
if status != "200":
    raise SystemExit("Post-rollback readiness did not return HTTP 200")
try:
    result = json.loads(body)
except ValueError:
    raise SystemExit("Invalid post-rollback readiness response")
if not isinstance(result, dict) or result.get("status") != "ready" or result.get("degraded_dependencies") != []:
    raise SystemExit("Application is not fully ready after rollback")
'
echo "Staging canary, drain, forced rollback, and post-rollback smoke passed"
