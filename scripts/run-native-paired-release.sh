#!/usr/bin/env bash
# Coordinate a native application release through a host-owned driver.
# The driver, its paths, credentials and service names stay outside this repo.

set -euo pipefail
umask 077

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly repo_root
readonly mode="${1:---dry-run}"
readonly candidate_input="${2:-}"
readonly receipt_root="${NATIVE_RELEASE_RECEIPT_DIR:-$repo_root/.tmp/native-paired-release}"

die() { printf 'native paired release: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage:
  run-native-paired-release.sh --dry-run <candidate-commit>
  run-native-paired-release.sh --host-dry-run <candidate-commit>
  run-native-paired-release.sh --execute <candidate-commit>

--dry-run validates that the requested commit is present in this checkout. It
never contacts a host or starts a release. --host-dry-run calls the host driver
with its read-only `dry-run` phase. --execute needs an absolute,
operator-owned NATIVE_RELEASE_DRIVER and explicit production acknowledgement.
The driver receives only a phase and candidate SHA. It owns all paths,
credentials, service names and host-local release state.
EOF
}

[[ "$mode" == --dry-run || "$mode" == --host-dry-run || "$mode" == --execute ]] || { usage >&2; exit 2; }
[[ -n "$candidate_input" && $# -eq 2 ]] || { usage >&2; exit 2; }

candidate_sha="$(git -C "$repo_root" rev-parse --verify --end-of-options "${candidate_input}^{commit}" 2>/dev/null)" \
    || die 'candidate must resolve to a local Git commit'
git -C "$repo_root" merge-base --is-ancestor "$candidate_sha" HEAD \
    || die 'candidate is not contained in this checkout'

phases=(preflight backup migrate stage canary promote admit verify)
if [[ "$mode" == --dry-run ]]; then
    printf 'Would run %s\n' "${phases[@]}"
    printf 'On failure from promotion onward, run rollback and verify-rollback.\n'
    printf 'Dry run accepted candidate %s. No host command was run.\n' "$candidate_sha"
    exit 0
fi

if [[ "$mode" == --host-dry-run ]]; then
    [[ "${NATIVE_RELEASE_DRIVER:-}" == /* && -x "${NATIVE_RELEASE_DRIVER:-}" ]] \
        || die 'NATIVE_RELEASE_DRIVER must be an executable absolute path'
    "${NATIVE_RELEASE_DRIVER}" dry-run "$candidate_sha"
    printf 'Host dry run accepted candidate %s.\n' "$candidate_sha"
    exit 0
fi

[[ "${ALLOW_NATIVE_PAIRED_RELEASE:-}" == true ]] \
    || die 'set ALLOW_NATIVE_PAIRED_RELEASE=true for a production operation'
[[ "${NATIVE_RELEASE_ENV:-}" == production ]] \
    || die 'NATIVE_RELEASE_ENV must be production'
[[ "${NATIVE_RELEASE_DRIVER:-}" == /* && -x "${NATIVE_RELEASE_DRIVER:-}" ]] \
    || die 'NATIVE_RELEASE_DRIVER must be an executable absolute path'
[[ "$receipt_root" == /* ]] || die 'NATIVE_RELEASE_RECEIPT_DIR must be absolute'

mkdir -p "$receipt_root"
[[ -d "$receipt_root" && ! -L "$receipt_root" ]] || die 'receipt directory must be a real directory'
run_id="${candidate_sha:0:12}-$(date -u +%Y%m%dT%H%M%SZ)"
receipt_tmp="$(mktemp "$receipt_root/.${run_id}.XXXXXX")"
receipt="$receipt_root/${run_id}-${receipt_tmp##*.}.json"
# Lock the same receipt root for all releases on this host.
exec 9>"$receipt_root/.paired-release.lock"
flock -n 9 || { rm -f "$receipt_tmp"; die 'another release holds the lock'; }
rollback_armed=false
current_phase=preflight
steps=""

write_receipt() {
    local status="$1"
    local phase="$2"
    printf '{"candidate_sha":"%s","executed_at":"%s","phase":"%s","status":"%s","steps":[%s]}\n' \
        "$candidate_sha" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$phase" "$status" "$steps" > "$receipt_tmp"
    mv -f "$receipt_tmp" "$receipt"
    printf 'Receipt: %s\n' "$receipt"
}

run_phase() {
    local phase="$1"
    local outcome=passed
    "${NATIVE_RELEASE_DRIVER}" "$phase" "$candidate_sha" || outcome=failed
    steps+="${steps:+,}{\"phase\":\"$phase\",\"status\":\"$outcome\",\"at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
    [[ "$outcome" == passed ]]
}

run_required_phase() {
    local phase="$1"
    current_phase="$phase"
    if ! run_phase "$phase"; then
        exit 1
    fi
    write_receipt running "$phase"
}

on_exit() {
    local status=$?
    trap - EXIT
    trap '' TERM HUP INT
    if (( status != 0 )) && [[ "$rollback_armed" == true ]]; then
        if run_phase rollback && run_phase verify-rollback; then
            write_receipt rolled_back "$current_phase"
        else
            write_receipt rollback_failed "$current_phase"
            printf 'native paired release: rollback failed; operator intervention is required\n' >&2
        fi
    elif (( status != 0 )); then
        write_receipt failed "$current_phase"
    fi
    exit "$status"
}
trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Each phase must succeed before the next one begins. The driver must retain
# immutable manifests and validate the exact candidate before doing any work.
for phase in "${phases[@]}"; do
    # A partially failed traffic swap still needs a rollback.
    if [[ "$phase" == promote ]]; then rollback_armed=true; fi
    run_required_phase "$phase"
done
write_receipt passed complete
rollback_armed=false
