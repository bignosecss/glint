#!/usr/bin/env bash
# Block until the gateway reports ready, or fail with its own diagnosis.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${GLINT_PORT:-8787}"
TIMEOUT="${1:-120}"
URL="http://127.0.0.1:${PORT}/readyz"

for _ in $(seq 1 "$TIMEOUT"); do
    if curl -fsS --max-time 2 "$URL" >/dev/null 2>&1; then
        echo "gateway ready after ${_:-0}s"
        exit 0
    fi
    sleep 1
done

echo "gateway not ready after ${TIMEOUT}s; last response:" >&2
curl -sS --max-time 2 "$URL" >&2 || echo "  (no response)" >&2
exit 1
