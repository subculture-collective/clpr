#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$repo_root/scripts/run-native-paired-release.sh"
candidate="$(git -C "$repo_root" rev-parse HEAD)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

fail() { printf 'native paired release test: %s\n' "$*" >&2; exit 1; }

bash -n "$script"
if command -v shellcheck >/dev/null; then shellcheck "$script"; fi

dry_run="$(bash "$script" --dry-run "$candidate")"
grep -Fq 'No host command was run' <<<"$dry_run" || fail 'dry run was not inert'

if ALLOW_NATIVE_PAIRED_RELEASE=false bash "$script" --execute "$candidate" >/dev/null 2>&1; then
    fail 'execute ran without acknowledgement'
fi

driver="$tmp_dir/driver"
phases="$tmp_dir/phases"
cat > "$driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$1" >> "$NATIVE_TEST_PHASES"
if [[ "${NATIVE_TEST_INTERRUPT:-}" == "$1" ]]; then kill -TERM "$PPID"; fi
if [[ "${NATIVE_TEST_FAIL_PHASE:-}" == "$1" ]]; then exit 19; fi
EOF
chmod 0700 "$driver"

: > "$phases"
NATIVE_RELEASE_DRIVER="$driver" NATIVE_TEST_PHASES="$phases" \
    "$script" --host-dry-run "$candidate" >/dev/null
[[ "$(tr '\n' ' ' < "$phases")" == 'dry-run ' ]] || fail 'host dry run did not use read-only phase'

run_release() {
    ALLOW_NATIVE_PAIRED_RELEASE=true NATIVE_RELEASE_ENV=production \
        NATIVE_RELEASE_DRIVER="$driver" NATIVE_RELEASE_RECEIPT_DIR="$tmp_dir/receipts" \
        NATIVE_TEST_PHASES="$phases" "$script" --execute "$candidate"
}

: > "$phases"
run_release >/dev/null
[[ "$(tr '\n' ' ' < "$phases")" == 'preflight backup migrate stage canary promote admit verify ' ]] \
    || fail 'success sequence is incomplete'
python3 - "$tmp_dir/receipts/"*.json <<'PYTEST'
import json, sys
with open(sys.argv[1]) as stream:
    receipt = json.load(stream)
assert receipt["status"] == "passed"
assert [step["phase"] for step in receipt["steps"]] == "preflight backup migrate stage canary promote admit verify".split()
assert all(step["status"] == "passed" for step in receipt["steps"])
PYTEST

: > "$phases"
rm -rf "$tmp_dir/receipts"
if NATIVE_TEST_FAIL_PHASE=migrate run_release >/dev/null 2>&1; then
    fail 'failed migration was accepted'
fi
[[ "$(tr '\n' ' ' < "$phases")" == 'preflight backup migrate ' ]] || fail 'release continued after migration failure'
grep -Fq '"status":"failed"' "$tmp_dir/receipts/"*.json || fail 'failed migration receipt missing'

: > "$phases"
rm -rf "$tmp_dir/receipts"
if NATIVE_TEST_FAIL_PHASE=promote run_release >/dev/null 2>&1; then
    fail 'partially failed promotion was accepted'
fi
[[ "$(tr '\n' ' ' < "$phases")" == 'preflight backup migrate stage canary promote rollback verify-rollback ' ]] \
    || fail 'partially failed promotion did not rollback'
grep -Fq '"status":"rolled_back"' "$tmp_dir/receipts/"*.json || fail 'promotion rollback receipt missing'

: > "$phases"
rm -rf "$tmp_dir/receipts"
if NATIVE_TEST_FAIL_PHASE=verify run_release >/dev/null 2>&1; then
    fail 'failed verification was accepted'
fi
[[ "$(tr '\n' ' ' < "$phases")" == 'preflight backup migrate stage canary promote admit verify rollback verify-rollback ' ]] \
    || fail 'post-promotion failure did not rollback'
grep -Fq '"status":"rolled_back"' "$tmp_dir/receipts/"*.json || fail 'rollback receipt missing'

: > "$phases"
if NATIVE_TEST_INTERRUPT=promote run_release >/dev/null 2>&1; then
    fail 'interrupted promotion was accepted'
fi
[[ "$(tail -2 "$phases" | tr '\n' ' ')" == 'rollback verify-rollback ' ]] || fail 'interruption did not rollback'
[[ "$(find "$tmp_dir/receipts" -name '*.json' | wc -l)" -eq 2 ]] || fail 'receipt was overwritten'

: > "$phases"
if NATIVE_TEST_FAIL_PHASE=admit run_release >/dev/null 2>&1; then
    fail 'failed admission was accepted'
fi
[[ "$(tail -3 "$phases" | tr '\n' ' ')" == 'admit rollback verify-rollback ' ]] || fail 'failed admission did not rollback'

printf 'native paired release contract passed\n'
