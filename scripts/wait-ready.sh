#!/usr/bin/env bash
# Block until the gateway reports ready, or fail with its own diagnosis.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$ROOT/.env" ]] && { set -a; source "$ROOT/.env"; set +a; }

# shellcheck source=scripts/probe-url.sh
source "$ROOT/scripts/probe-url.sh"
TIMEOUT="${1:-120}"
URL="$(glint_probe_url)/readyz"

for elapsed in $(seq 1 "$TIMEOUT"); do
    # Not `_`: bash overwrites $_ with the last argument of every command.
    if curl -fsS --max-time 2 "$URL" >/dev/null 2>&1; then
        echo "gateway ready after ${elapsed}s"
        exit 0
    fi
    sleep 1
done

echo "gateway not ready after ${TIMEOUT}s; last response:" >&2
curl -sS --max-time 2 "$URL" >&2 || echo "  (no response)" >&2
exit 1
