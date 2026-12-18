#!/usr/bin/env bash
set -euo pipefail
script=$(cd "$(dirname "$0")/.." && pwd)/check-nightly-restore.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/backups" "$work/scratch"
# Exercise admission without reading an operator backup or running a container.
docker() { touch "$work/docker-called"; return 1; }
export -f docker
export work
expect_failure() {
    if bash "$script" "$work/backups" "$work/scratch" >"$work/result" 2>&1; then
        echo "Unexpected success for $1" >&2
        exit 1
    fi
    grep -Fq "$1" "$work/result"
    [[ ! -e $work/docker-called ]]
}
expect_failure 'no dated snapshot'
create_snapshot() {
    snapshot="$work/backups/$(date -u -d "$1" +%Y%m%dT%H%M%SZ)"
    mkdir "$snapshot"
    printf 'fixture' >"$snapshot/clpr_db.dump"
    (cd "$snapshot" && sha256sum ./clpr_db.dump > SHA256SUMS)
}
create_snapshot '2 days ago'
expect_failure 'stale nightly snapshot'
create_snapshot now
printf 'mismatch' >>"$snapshot/clpr_db.dump"
# Simulate ample disk even on small CI workers.
df() { echo 150000000000; }
export -f df
expect_failure 'checksum mismatch'
stat() { echo "$fixture_bytes"; }
export -f stat
export fixture_bytes=$((8 * 1024**3))
expect_failure '80% of the 10 GiB backup limit'
fixture_bytes=$((10 * 1024**3))
expect_failure 'at the size limit'
mkdir "$work/backups/$(date -u -d '1 minute' +%Y%m%dT%H%M%SZ)"
expect_failure 'missing dump or checksum'
echo 'Nightly restore preflight checks passed'
