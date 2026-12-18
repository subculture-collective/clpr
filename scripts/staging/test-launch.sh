#!/usr/bin/env bash
# Exercise guard failures in a disposable checkout. Never reach a real daemon.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
mkdir -p "$sandbox/bin" "$sandbox/repo/scripts/staging" "$sandbox/outside"
script="$sandbox/repo/scripts/staging/launch.sh"
cp "$root/scripts/staging/launch.sh" "$script"
bash -n "$script"
git -C "$sandbox/repo" init -q
git -C "$sandbox/repo" add scripts/staging/launch.sh
git -C "$sandbox/repo" -c user.name=test -c user.email=test@example.invalid commit -qm fixture

export PATH="$sandbox/bin:$PATH" LOG="$sandbox/operations" STAGING_RUN_ID=guardtest
export STAGING_SOURCE_REF=HEAD TARGET_ENVIRONMENT=staging ALLOW_PRIVATE_STAGING=true
cat > "$sandbox/bin/docker" <<'STUB'
#!/usr/bin/env bash
printf '%s %s\n' "$1" "${2:-}" >> "$LOG"
case "$1" in
    inspect) [[ "${OCCUPIED:-}" == container ]] ;;
    network|image) [[ "$2" == inspect && "${OCCUPIED:-}" == "$1" ]] ;;
    build) echo 'injected build failure' >&2; exit 42 ;;
    *) exit 99 ;;
esac
STUB
printf '#!/bin/sh\nexit 99\n' > "$sandbox/bin/migrate"
printf '#!/bin/sh\necho Filesystem; echo "test 0 0 99999999"\n' > "$sandbox/bin/df"
chmod +x "$sandbox/bin/"*
: > "$LOG"
expect_failure() {
    local reason=$1
    shift
    if "$@" >"$sandbox/output" 2>&1 || ! grep -Fq "$reason" "$sandbox/output"; then
        echo "Expected staging rejection for $reason" >&2
        exit 1
    fi
}
"$script" --dry-run >"$sandbox/output"
grep -Fq "$(git -C "$sandbox/repo" rev-parse HEAD)" "$sandbox/output"
expect_failure 'TARGET_ENVIRONMENT' env TARGET_ENVIRONMENT=production "$script" --execute
expect_failure 'ALLOW_PRIVATE_STAGING' env ALLOW_PRIVATE_STAGING=false "$script" --execute
expect_failure 'STAGING_RUN_ID' env STAGING_RUN_ID=../outside "$script" --execute
[[ ! -s "$LOG" ]]

for resource in container network image; do
    expect_failure "existing $resource" env OCCUPIED="$resource" "$script" --execute
done
scratch="$sandbox/repo/.tmp"
ln -s "$sandbox/outside" "$scratch"
expect_failure 'symlink' "$script" --execute
[[ ! -e "$sandbox/outside/staging" ]]
unlink "$scratch"
mkdir -p "$scratch/staging/$STAGING_RUN_ID"
touch "$scratch/staging/$STAGING_RUN_ID/sentinel"
expect_failure 'existing staging scratch' "$script" --execute
[[ -f "$scratch/staging/$STAGING_RUN_ID/sentinel" ]]
expect_failure 'injected build failure' env STAGING_RUN_ID=failedbuild "$script" --execute
[[ ! -e "$scratch/staging/failedbuild" ]]
if grep -Eq '^rm |^(network|image) rm' "$LOG"; then
    echo "Attempted to remove a resource without an ownership label" >&2
    exit 1
fi
echo 'private staging guards and failure cleanup passed'
