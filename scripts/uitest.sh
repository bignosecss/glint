#!/usr/bin/env bash
# Build, install, and let the app test itself against the configured gateway.
# No human clicks: the app drives its own UI through Accessibility and reports
# pass/fail, including main-thread stalls.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Glint.app"
REPORT=/tmp/glint-uitest.json
TIMEOUT_REPORT=/tmp/glint-uitest-timeout.json

"$ROOT/scripts/bundle-app.sh" >/dev/null
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Glint.app"
cp -R "$APP" "$HOME/Applications/Glint.app"
APP="$HOME/Applications/Glint.app"

pkill -f "Glint.app/Contents/MacOS/Glint" 2>/dev/null || true
sleep 1
rm -f "$REPORT" "$TIMEOUT_REPORT"

echo "running UI test against $(defaults read app.glint glint.baseURL 2>/dev/null || echo 'default gateway')"
open -a "$APP" --args --uitest

for _ in $(seq 1 200); do
    [[ -f "$REPORT" || -f "$TIMEOUT_REPORT" ]] && break
    sleep 1
done

if [[ -f "$TIMEOUT_REPORT" ]]; then
    echo "UITEST TIMEOUT — the main thread stopped responding:" >&2
    cat "$TIMEOUT_REPORT" >&2
    exit 2
fi
if [[ ! -f "$REPORT" ]]; then
    echo "UITEST never produced a report (app failed to launch?)" >&2
    exit 2
fi

python3 - "$REPORT" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for check in data["checks"]:
    print(("ok   " if check["ok"] else "FAIL ") + check["name"] +
          (f"  [{check['detail']}]" if check["detail"] else ""))
print(f"\nmax main-thread gap: {data['maxGapMs']} ms")
print("UITEST PASSED" if data["passed"] else "UITEST FAILED")
sys.exit(0 if data["passed"] else 1)
PY
