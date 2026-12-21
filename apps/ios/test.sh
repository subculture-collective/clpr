#!/usr/bin/env bash
# Usage: test.sh unit|ui
# CLPR_IOS_DESTINATION overrides the simulator, e.g. "platform=iOS Simulator,name=iPhone 17".
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

case "${1:-}" in
  unit) target=CLPRTests ;;
  ui) target=CLPRUITests ;;
  *) echo "usage: $0 unit|ui" >&2; exit 2 ;;
esac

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
result=".build/$1.xcresult"
rm -rf "$result"
xcodebuild test -quiet -project CLPR.xcodeproj -scheme CLPR -only-testing:"$target" \
  -destination "$destination" -derivedDataPath ".build/$1" \
  -resultBundlePath "$result" CODE_SIGNING_ALLOWED=NO

# xcodebuild succeeds when no test ran, so check the count.
xcrun xcresulttool get test-results summary --path "$result" | python3 -c '
import json, sys
summary = json.load(sys.stdin)
passed, skipped = summary["passedTests"], summary["skippedTests"]
print(f"passed: {passed}, skipped: {skipped}")
sys.exit(0 if passed else "no tests ran")'
