#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
results=${RELEASE_CRITICAL_RESULTS:-"$repo_root/.tmp/release-critical-tests.json"}
mkdir -p "$(dirname "$results")"

cd "$repo_root/backend"
set -a
# shellcheck disable=SC1091
source .env.test
set +a

set +e
go test -count=1 -coverprofile="$(dirname "$results")/engagement-unit.cover" -json ./internal/handlers ./internal/middleware ./pkg/jwt ./internal/scheduler | tee "$results" >/dev/null
test_status=${PIPESTATUS[0]}
set -e
(( test_status == 0 )) || exit "$test_status"

go test -count=1 -coverprofile="$(dirname "$results")/engagement-repository.cover" -tags=integration ./internal/repository -run TestEngagementContract
go test -count=1 -tags=integration ./cmd/account-request -run TestAccountRequest
go test -count=1 -tags=integration ./cmd/api -run TestNativeSignInProtocol
go test -count=1 -tags=integration ./internal/repository -run RefreshToken
go test -count=1 ./cmd/api -run TestBillingRetirement
(cd "$repo_root" && python3 scripts/verify-engagement-coverage.py "$(dirname "$results")/engagement-unit.cover" "$(dirname "$results")/engagement-repository.cover")
bash "$repo_root/scripts/test-backup-restore-formats.sh"

if grep -q '"Action":"skip"' "$results"; then
    echo "Release-critical backend suite skipped tests:" >&2
    grep '"Action":"skip"' "$results" >&2
    exit 1
fi

echo "Release-critical backend suites passed without skips"
