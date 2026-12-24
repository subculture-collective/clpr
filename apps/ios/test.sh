#!/usr/bin/env bash
# Usage: test.sh unit|ui [test class, or class/test]...
# CLPR_IOS_DESTINATION overrides the simulator, e.g. "platform=iOS Simulator,name=iPhone 17".
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

kind="${1:-}"
case "$kind" in
  unit) target=CLPRTests runs=1 ;;
  # On slow CI hosts a UI test can fail by timing alone, so the ones that fail run once
  # more. xcodebuild's own -retry-tests-on-failure reran none of them. Unit tests get one try.
  ui) target=CLPRUITests runs=2 ;;
  *) echo "usage: $0 unit|ui [test class, or class/test]..." >&2; exit 2 ;;
esac
shift
only=()
for name in "$@"; do only+=("-only-testing:$target/$name"); done
[[ $# -gt 0 ]] || only=("-only-testing:$target")

for tool in xcodegen xcodebuild xcrun python3; do
  command -v "$tool" >/dev/null || { echo "missing $tool" >&2; exit 1; }
done

destination="${CLPR_IOS_DESTINATION:-}"
if [[ -z "$destination" ]]; then
  udid="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
print(next((d["udid"] for d in devices if d["name"].startswith("iPhone")), ""))')"
  [[ -n "$udid" ]] || { echo "no iPhone simulator is available" >&2; exit 1; }
  destination="platform=iOS Simulator,id=$udid"
fi
echo "destination: $destination"

xcodegen generate --quiet
rm -rf .build/"$kind"*.xcresult
for ((run = 1; run <= runs; run++)); do
  result=".build/$kind-$run.xcresult"
  status=0
  xcodebuild test -quiet -project CLPR.xcodeproj -scheme CLPR "${only[@]}" \
    -destination "$destination" -derivedDataPath ".build/$kind" \
    -resultBundlePath "$result" CODE_SIGNING_ALLOWED=NO || status=$?

  # xcodebuild -quiet doesn't say which UI test failed, and succeeds when none ran.
  xcrun xcresulttool get test-results summary --path "$result" | python3 -c '
import json, sys
summary = json.load(sys.stdin)
passed, skipped = summary["passedTests"], summary["skippedTests"]
failures = summary.get("testFailures", [])
print(f"passed: {passed}, skipped: {skipped}")
for failure in failures:
    print("failed:", failure["testName"], "-", failure["failureText"])
with open(sys.argv[1], "w") as file:
    for name in sorted({failure["testIdentifierString"] for failure in failures}):
        print(name, file=file)
sys.exit(0 if passed or failures else "no tests ran")' ".build/$kind-failed"

  [[ $status -ne 0 && -s ".build/$kind-failed" ]] || break
  only=()
  while IFS= read -r name; do only+=("-only-testing:$target/${name%()}"); done <".build/$kind-failed"
done
exit "$status"
