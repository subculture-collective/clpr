#!/usr/bin/env bash
# Test the latest private pg_dump archive on the recovery host. No external DB.
set -euo pipefail
umask 077
export LC_ALL=C
readonly image=pgvector/pgvector@sha256:7d0a41464797aeb9862dfdc0bbf1526b82cfd324cdd8036df19e3545f4a9ccb8
readonly gib=$((1024 * 1024 * 1024))
die() { echo "Restore drill failed: $*" >&2; exit 1; }

[[ $# == 2 && $1 == /* && $2 == /* ]] || die "expected absolute backup and scratch directories"
root=$1
scratch=$2
[[ -d $root && -d $scratch ]] || die "missing backup or scratch directory"
exec 9>"$scratch/.clpr-restore.lock"
flock -n 9 || die "another drill holds the lock"
start=$(date +%s)
# Select the newest snapshot even if incomplete. Never silently test an older one.
latest=$(find "$root" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' |
    grep -E '^[0-9]{8}T[0-9]{6}Z$' | sort | tail -1) || die "no dated snapshot"
backup="$root/$latest"
dump="$backup/clpr_db.dump"
[[ -f $dump && ! -L $dump && -f $backup/SHA256SUMS && ! -L $backup/SHA256SUMS ]] || die "missing dump or checksum"
stamp=$(date -u -d "${latest:0:8} ${latest:9:2}:${latest:11:2}:${latest:13:2}" +%s)
age=$((start - stamp))
size=$(stat -c %s "$dump")
echo "snapshot=$latest age_seconds=$age bytes=$size limit_bytes=$((10 * gib))"
(( age >= 0 && age < 36 * 3600 )) || die "future or stale nightly snapshot"
if (( size >= 8 * gib )); then
    echo "WARNING: compressed archive reached 80% of the 10 GiB backup limit" >&2
fi
(( size > 0 && size < 10 * gib )) || die "archive empty or at the size limit"
free=$(df -B1 --output=avail "$scratch" | tail -1)
(( free >= 100 * gib )) || die "less than 100 GiB available on recovery disk"
digest=$(awk '$2 == "./clpr_db.dump" || $2 == "clpr_db.dump" {print $1}' "$backup/SHA256SUMS")
[[ $digest =~ ^[0-9a-f]{64}$ ]] || die "missing or ambiguous archive checksum"
[[ $(sha256sum < "$dump") == "$digest  -" ]] || die "checksum mismatch"

work=$(mktemp -d "$scratch/clpr-check-XXXXXXXX")
cid=
cleanup() {
    if [[ -n $cid ]]; then
        docker rm -fv "$cid" >/dev/null || { echo "Manual cleanup required in $work" >&2; exit 1; }
    fi
    rm -rf --one-file-system -- "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$work/data"
# Only the new data directory is mounted. The archive enters through stdin.
# Parallel pgvector builds allocate maintenance_work_mem in shared memory.
# Leave room for PostgreSQL overhead within the existing container limit.
cid=$(docker run -d --pull never --network none --log-driver none --cpus 1.75 \
    --memory 3500m --shm-size 768m -e POSTGRES_USER=clpr -e POSTGRES_DB=clpr_db \
    -e POSTGRES_HOST_AUTH_METHOD=trust -v "$work/data:/var/lib/postgresql/data" \
    "$image" -c listen_addresses='' -c maintenance_work_mem=384MB \
    -c max_parallel_maintenance_workers=1 -c jit=off)
for _ in {1..60}; do
    if docker exec "$cid" sh -c 'test "$(cat /proc/1/comm)" = postgres && pg_isready -U clpr -d clpr_db' >/dev/null 2>&1; then
        break
    fi
    sleep 1
done
restore_start=$(date +%s)
docker exec -i "$cid" pg_restore --no-owner --no-privileges --exit-on-error -U clpr -d clpr_db \
    < "$dump" >"$work/restore.log" 2>&1 || {
    # pg_restore can include row contents in errors. Never print the raw log.
    if grep -q 'could not resize shared memory segment' "$work/restore.log"; then
        die "insufficient shared memory for restore"
    fi
    die "PostgreSQL rejected the archive"
}
echo "restore_seconds=$(($(date +%s) - restore_start))"

# COPY text escapes embedded newlines. Count archive records without exporting
# any row or comparing against a production database that has since changed.
docker exec -i "$cid" pg_restore --no-owner --no-privileges --data-only \
    -t users -t clips -t clip_submissions -t playlists -t votes -t schema_migrations \
    -f - < "$dump" 2>"$work/count.log" | awk '
    /^COPY public\.(users|clips|clip_submissions|playlists|votes|schema_migrations) / {
        table=$2; sub(/^public\./, "", table); n=0; next
    }
    /^\\\.$/ && table!="" { print table, n; table=""; next }
    table=="schema_migrations" && $1 ~ /^[0-9]+$/ && $2=="f" { print "migration", $1, $2 }
    table!="" { n++ }
' | sort > "$work/source"
docker exec -i "$cid" psql -X -U clpr -d clpr_db -At -F ' ' -v ON_ERROR_STOP=1 <<'SQL' 2>"$work/query.log" | sort > "$work/target"
SELECT 'users', count(*) FROM users UNION ALL SELECT 'clips', count(*) FROM clips
UNION ALL SELECT 'clip_submissions', count(*) FROM clip_submissions
UNION ALL SELECT 'playlists', count(*) FROM playlists UNION ALL SELECT 'votes', count(*) FROM votes
UNION ALL SELECT 'schema_migrations', count(*) FROM schema_migrations;
SELECT 'migration', version, dirty FROM schema_migrations;
SQL
[[ $(wc -l < "$work/target") -eq 7 ]] || die "expected one migration record"
grep -Eq '^migration [0-9]+ f$' "$work/target" || die "dirty or missing migration"
cmp -s "$work/source" "$work/target" || die "row count or migration mismatch"
invalid=$(docker exec "$cid" psql -X -U clpr -d clpr_db -At -c 'SELECT count(*) FROM pg_index WHERE NOT indisvalid')
[[ "$invalid" == 0 ]] || die "invalid indexes"
cat "$work/target"
echo "Archive and restored counts match. invalid_indexes=0 elapsed_seconds=$(($(date +%s) - start))"
